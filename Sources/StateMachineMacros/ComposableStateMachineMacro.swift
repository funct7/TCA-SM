import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftSyntaxMacros
import Foundation

/// Generates `body` with `NestedStateMachine` reducers for state machine composition.
///
/// Reads:
/// - `@NestedState` markers on State properties to discover child state paths
/// - `@NestedStateMachine` markers on parent properties that provide child instances
/// - `@Forward` markers on Input/IOResult enum cases to discover action mappings
public struct ComposableStateMachineMacro: MemberMacro {
    public static func expansion(
        of attribute: AttributeSyntax,
        providingMembersOf declaration: some DeclGroupSyntax,
        conformingTo protocols: [TypeSyntax],
        in context: some MacroExpansionContext
    ) throws -> [DeclSyntax] {
        let analyzer = try _StateMachineAnalyzer.analyze(declaration: declaration)
        return analyzer.makeGeneratedMembers()
    }
}

// MARK: - Analyzer

private struct _StateMachineAnalyzer {
    let parentName: String
    let parentDecl: DeclGroupSyntax
    let nestedStates: [NestedStateProperty]
    /// The `@NestedStateMachine` properties that provide children, by property name.
    let childProviders: [String: NestedStateMachineProperty]
    let inputForwards: [_ForwardInfo]
    let ioResultForwards: [_ForwardInfo]

    static func analyze(declaration: some DeclGroupSyntax) throws -> Self {
        let parentName: String
        let parentDecl: DeclGroupSyntax

        // A state machine is a TCA Reducer, which an actor cannot be.
        if let structDecl = declaration.as(StructDeclSyntax.self) {
            parentName = structDecl.name.text
            parentDecl = structDecl
        } else {
            throw MacroError.message("@ComposableStateMachine can only be attached to a struct")
        }

        // Find State struct and collect @NestedState properties
        let stateStruct = declaration.memberBlock.members
            .compactMap { $0.decl.as(StructDeclSyntax.self) }
            .first { $0.name.text == "State" }

        var nestedStates: [NestedStateProperty] = []
        var nestedStateNames: Set<String> = []
        if let stateStruct {
            for member in stateStruct.memberBlock.members {
                guard let varDecl = member.decl.as(VariableDeclSyntax.self),
                      varDecl._hasAttribute(named: "NestedState") else { continue }
                // A property that cannot be read is reported by @NestedState itself, on the property.
                nestedStates += (try? NestedStateProperty.read(varDecl)) ?? []
                nestedStateNames.formUnion(varDecl.bindings.compactMap { $0.pattern.as(IdentifierPatternSyntax.self)?.identifier.text })
            }
        }

        // Collect @NestedStateMachine properties, each paired with the @NestedState of the same name
        var childProviders: [String: NestedStateMachineProperty] = [:]
        for member in declaration.memberBlock.members {
            guard let varDecl = member.decl.as(VariableDeclSyntax.self),
                  varDecl._hasAttribute(named: "NestedStateMachine"),
                  // A property that cannot be read is reported by @NestedStateMachine itself, on the property.
                  let provider = try? NestedStateMachineProperty.read(varDecl) else { continue }
            guard nestedStateNames.contains(provider.propertyName) else {
                throw MacroError.message("@NestedStateMachine var \(provider.propertyName) has no matching @NestedState var \(provider.propertyName) in State")
            }
            childProviders[provider.propertyName] = provider
        }

        // Find Input enum and collect @Forward cases
        let inputEnum = declaration.memberBlock.members
            .compactMap { $0.decl.as(EnumDeclSyntax.self) }
            .first { $0.name.text == "Input" }

        var inputForwards: [_ForwardInfo] = []
        if let inputEnum {
            inputForwards = try _collectForwards(from: inputEnum, isIOResult: false)
        }

        // Find IOResult enum/typealias and collect @Forward cases
        var ioResultForwards: [_ForwardInfo] = []
        let ioResultEnum = declaration.memberBlock.members
            .compactMap { $0.decl.as(EnumDeclSyntax.self) }
            .first { $0.name.text == "IOResult" }

        if let ioResultEnum {
            ioResultForwards = try _collectForwards(from: ioResultEnum, isIOResult: true)
        }

        try _validateComposition(nestedStates: nestedStates, forwards: inputForwards + ioResultForwards)

        try _validateReducerChildren(
            nestedStates: nestedStates,
            childProviders: childProviders,
            forwards: inputForwards + ioResultForwards
        )

        return Self.init(
            parentName: parentName,
            parentDecl: parentDecl,
            nestedStates: nestedStates,
            childProviders: childProviders,
            inputForwards: inputForwards,
            ioResultForwards: ioResultForwards
        )
    }

    private static func _collectForwards(from enumDecl: EnumDeclSyntax, isIOResult: Bool) throws -> [_ForwardInfo] {
        var forwards: [_ForwardInfo] = []

        for member in enumDecl.memberBlock.members {
            guard let caseDecl = member.decl.as(EnumCaseDeclSyntax.self) else { continue }

            for element in caseDecl.elements {
                let forwardAttr = _findAttribute(named: "Forward", in: caseDecl)
                let forwardValueAttr = _findAttribute(named: "ForwardValue", in: caseDecl)

                guard !(forwardAttr != nil && forwardValueAttr != nil) else {
                    throw MacroError.message("Use either @Forward or @ForwardValue on \(enumDecl.name.text).\(element.name.text), not both")
                }

                guard let forwardingAttribute = forwardAttr ?? forwardValueAttr else { continue }

                for attributeName in ["Forward", "ForwardValue"] where _countAttributes(named: attributeName, in: caseDecl) > 1 {
                    throw MacroError.message("Use one @\(attributeName) on \(enumDecl.name.text).\(element.name.text)")
                }
                let isValueForward = forwardValueAttr != nil

                let caseName = element.name.text
                let associatedValues = element.parameterClause?.parameters.map { param -> _AssociatedValue in
                    let label = param.firstName?.text == "_" ? nil : param.firstName?.text
                    let type = param.type.trimmedDescription
                    return _AssociatedValue(label: label, type: type)
                } ?? []

                if isValueForward && associatedValues.count != 1 {
                    throw MacroError.message("@ForwardValue requires exactly one associated value on \(enumDecl.name.text).\(caseName)")
                }

                let targetInfo = try _parseForwardTarget(
                    from: forwardingAttribute,
                    attributeName: isValueForward ? "ForwardValue" : "Forward",
                    requiredWholeEnumType: isValueForward ? (isIOResult ? "IOResult" : "Input") : nil
                )

                // An Input case targets the child's Input. An IOResult case targets the child's IOResult (the child's
                // results come back through it) or the child's Input (the parent's own result goes into the child).
                let allowedEnumTypes = isIOResult ? ["IOResult", "Input", "Action"] : ["Input", "Action"]
                if !allowedEnumTypes.contains(targetInfo.enumType) {
                    let target = "\(targetInfo.featureName).\(targetInfo.enumType).\(targetInfo.caseName ?? "self")"
                    let required = isIOResult ? "IOResult or Input" : "Input"
                    throw MacroError.message("@Forward on \(enumDecl.name.text).\(caseName) must target the child's \(required) (got \(target))")
                }

                if targetInfo.enumType == "Action" && (!targetInfo.isWholeEnumForward || isValueForward) {
                    throw MacroError.message("@Forward on \(enumDecl.name.text).\(caseName) must forward a plain reducer's whole action: FeatureName.Action.self")
                }

                if targetInfo.isWholeEnumForward && !isValueForward {
                    try _validateWholeEnumForward(
                        enumName: enumDecl.name.text,
                        caseName: caseName,
                        associatedValues: associatedValues,
                        targetType: "\(targetInfo.featureName).\(targetInfo.enumType)"
                    )
                }

                if targetInfo.isWholeEnumForward,
                   let existingForward = forwards.first(where: {
                       $0.isWholeEnumForward &&
                       $0.targetFeature == targetInfo.featureName &&
                       $0.targetEnumType == targetInfo.enumType
                   }) {
                    throw MacroError.message("Whole-target forwarding for \(targetInfo.featureName).\(targetInfo.enumType) is already declared on \(enumDecl.name.text).\(existingForward.parentCaseName)")
                }

                forwards.append(_ForwardInfo(
                    parentCaseName: caseName,
                    associatedValues: associatedValues,
                    targetFeature: targetInfo.featureName,
                    targetEnumType: targetInfo.enumType,
                    targetCaseName: targetInfo.caseName,
                    isWholeEnumForward: targetInfo.isWholeEnumForward,
                    isValueForward: isValueForward,
                    isIOResult: isIOResult
                ))
            }
        }

        return forwards
    }

    /// Forwards are matched to a `@NestedState` child by the child's type name. Each forward needs a child of that
    /// type, each child needs a forward, and a child type can be nested only once.
    private static func _validateComposition(nestedStates: [NestedStateProperty], forwards: [_ForwardInfo]) throws {
        var propertiesByFeature: [String: [String]] = [:]
        for nestedState in nestedStates {
            propertiesByFeature[nestedState.featureName, default: []].append(nestedState.propertyName)
        }
        for feature in propertiesByFeature.keys.sorted() {
            let properties = propertiesByFeature[feature]!
            guard properties.count == 1 else {
                throw MacroError.message("\(feature) is nested more than once (\(properties.joined(separator: ", "))). Forwards are matched to a child by its type, so a child type can be nested only once")
            }
        }
        for forward in forwards where propertiesByFeature[forward.targetFeature] == nil {
            let attribute = forward.isValueForward ? "ForwardValue" : "Forward"
            let enumName = forward.isIOResult ? "IOResult" : "Input"
            throw MacroError.message("@\(attribute) on \(enumName).\(forward.parentCaseName) targets \(forward.targetFeature), but State has no @NestedState of type \(forward.targetFeature).State. Name the child the same way in both, and declare State, Input and IOResult inside the parent, not in an extension")
        }
        for nestedState in nestedStates where !forwards.contains(where: { $0.targetFeature == nestedState.featureName }) {
            throw MacroError.message("@NestedState var \(nestedState.propertyName) has no @Forward to \(nestedState.featureName), so it would never run. Forward its inputs or results, or remove @NestedState")
        }
    }

    private static func _countAttributes(named name: String, in caseDecl: EnumCaseDeclSyntax) -> Int {
        caseDecl.attributes.filter { element in
            guard case let .attribute(attribute) = element else { return false }
            return isAttributeNamed(attribute, name: name)
        }.count
    }

    /// A child forwarded with `@Forward(Feature.Action.self)` is a plain TCA reducer. The actions its effects send
    /// need an IOResult case, and it cannot also be forwarded as a state machine or provided by `@NestedStateMachine`.
    private static func _validateReducerChildren(
        nestedStates: [NestedStateProperty],
        childProviders: [String: NestedStateMachineProperty],
        forwards: [_ForwardInfo]
    ) throws {
        for nestedState in nestedStates {
            let feature = nestedState.featureName
            let childForwards = forwards.filter { $0.targetFeature == feature }
            let actionForwards = childForwards.filter { $0.targetEnumType == "Action" }
            guard !actionForwards.isEmpty else { continue }

            guard actionForwards.count == childForwards.count else {
                throw MacroError.message("Forward either \(feature).Action.self (a plain reducer) or \(feature)'s Input and IOResult (a state machine), not both")
            }
            guard actionForwards.contains(where: \.isIOResult) else {
                throw MacroError.message("Plain reducer \(feature) needs an IOResult case with @Forward(\(feature).Action.self) for the actions its effects send")
            }
            if childProviders[nestedState.propertyName] != nil {
                throw MacroError.message("@NestedStateMachine var \(nestedState.propertyName) provides a state machine, but \(feature) is a plain reducer; it is created with \(feature)()")
            }
        }
    }

    private static func _validateWholeEnumForward(
        enumName: String,
        caseName: String,
        associatedValues: [_AssociatedValue],
        targetType: String
    ) throws {
        guard associatedValues.count == 1, associatedValues[0].type == targetType else {
            throw MacroError.message("Whole-enum @Forward on \(enumName).\(caseName) requires exactly one associated value of type \(targetType)")
        }
    }

    private static func _findAttribute(named name: String, in caseDecl: EnumCaseDeclSyntax) -> AttributeSyntax? {
        for attr in caseDecl.attributes {
            if case let .attribute(attribute) = attr,
               isAttributeNamed(attribute, name: name) {
                return attribute
            }
        }
        return nil
    }

    static func isAttributeNamed(_ attribute: AttributeSyntax, name: String) -> Bool {
        // Try IdentifierTypeSyntax first (most common case)
        if let identType = attribute.attributeName.as(IdentifierTypeSyntax.self) {
            return identType.name.text == name
        }
        // Fallback to trimmed description
        let attrName = attribute.attributeName.trimmedDescription
        return attrName == name || attrName.hasPrefix("\(name)<") || attrName.hasPrefix("\(name)(")
    }

    private static func _parseForwardTarget(
        from attribute: AttributeSyntax,
        attributeName: String,
        requiredWholeEnumType: String?
    ) throws -> _ForwardTarget {
        guard let arguments = attribute.arguments else {
            throw MacroError.message("@\(attributeName) requires a target argument")
        }

        // The argument could be:
        // 1. MemberAccessExpr: CounterFeature.Input.incrementTapped
        // 2. MemberAccessExpr with .self: PresetsFeature.IOResult.self

        let argString: String
        if let labeledList = arguments.as(LabeledExprListSyntax.self),
           let first = labeledList.first {
            argString = first.expression.trimmedDescription
        } else {
            argString = arguments.trimmedDescription
        }

        // Parse the member access expression
        // Examples:
        //   "CounterFeature.Input.incrementTapped" -> feature=CounterFeature, enum=Input, case=incrementTapped
        //   "PresetsFeature.IOResult.self" -> feature=PresetsFeature, enum=IOResult, case=self (whole enum)

        let components = argString.split(separator: ".").map(String.init)

        guard components.count >= 3 else {
            throw MacroError.message("@\(attributeName) target must be in format FeatureName.EnumType.caseName or FeatureName.EnumType.self (got: \(argString))")
        }

        let caseName = components.last!
        let enumType = components[components.count - 2]
        let featureName = components.dropLast(2).joined(separator: ".")

        let isWholeEnumForward = caseName == "self"

        if let requiredWholeEnumType {
            guard isWholeEnumForward, enumType == requiredWholeEnumType else {
                throw MacroError.message("@\(attributeName) target must be in format FeatureName.\(requiredWholeEnumType).self (got: \(argString))")
            }
        }

        return _ForwardTarget(
            featureName: featureName,
            enumType: enumType,
            caseName: isWholeEnumForward ? nil : caseName,
            isWholeEnumForward: isWholeEnumForward
        )
    }

    func makeGeneratedMembers() -> [DeclSyntax] {
        let access = _accessPrefix
        let nestedReducers = _makeNestedStateMachineReducers()

        guard !nestedReducers.isEmpty else {
            let reduceNested: DeclSyntax = """
            \(raw: access)func reduceNested(into state: inout State, action: Action) -> Effect<Action> {
                .none
            }
            """
            return [reduceNested]
        }

        // The default `body` runs this first, then the state machine's own transition.
        let reduceNested: DeclSyntax = """
        \(raw: access)func reduceNested(into state: inout State, action: Action) -> Effect<Action> {
            _nestedReducers._reduce(into: &state, action: action)
        }
        """

        let children: DeclSyntax = """
        @ReducerBuilder<State, Action>
        private var _nestedReducers: some Reducer<State, Action> {
            \(raw: nestedReducers.joined(separator: "\n\n"))
        }
        """

        return [reduceNested, children]
    }

    private func _makeNestedStateMachineReducers() -> [String] {
        // Group forwards by feature
        var featureForwards: [String: (inputForwards: [_ForwardInfo], ioResultForwards: [_ForwardInfo])] = [:]

        for forward in inputForwards {
            var entry = featureForwards[forward.targetFeature] ?? ([], [])
            entry.inputForwards.append(forward)
            featureForwards[forward.targetFeature] = entry
        }

        for forward in ioResultForwards {
            var entry = featureForwards[forward.targetFeature] ?? ([], [])
            entry.ioResultForwards.append(forward)
            featureForwards[forward.targetFeature] = entry
        }

        // Generate NestedStateMachine for each nested state that has forwards
        var reducers: [String] = []

        for nestedState in nestedStates {
            guard let forwards = featureForwards[nestedState.featureName] else { continue }

            if forwards.ioResultForwards.contains(where: { $0.targetEnumType == "Action" }) {
                reducers.append(_makeNestedReducer(nestedState, forwards: forwards))
                continue
            }

            // Each mapping turns one parent case into a child action.
            let inputMappings = forwards.inputForwards.map(_inputMapping)

            // IOResult cases that target the child's Input deliver the parent's own result into the child as an Input.
            // The rest carry the child's results, and come back from it through fromChildIOResult.
            let commandForwards = forwards.ioResultForwards.filter { $0.targetEnumType == "Input" }
            let resultForwards = forwards.ioResultForwards.filter { $0.targetEnumType != "Input" }

            let ioResultMappings = resultForwards.map { forward -> _ChildMapping in
                if forward.isValueForward {
                    let valueForwarding = _makeValueInputForwarding(forward.associatedValues)
                    return _ChildMapping(parentCase: ".\(forward.parentCaseName)\(valueForwarding.pattern)", childAction: ".ioResult(\(valueForwarding.call))")
                }
                if forward.isWholeEnumForward {
                    return _ChildMapping(parentCase: ".\(forward.parentCaseName)(let childResult)", childAction: ".ioResult(childResult)")
                }
                let valueForwarding = _makeValueForwarding(forward.associatedValues)
                return _ChildMapping(parentCase: ".\(forward.parentCaseName)\(valueForwarding.pattern)", childAction: ".ioResult(.\(forward.targetCaseName!)\(valueForwarding.call))")
            } + commandForwards.map(_inputMapping)

            // `if case` checks rather than a switch, whose `default` would warn "will never be executed" when the
            // parent forwards every case.
            let checks = inputMappings.map { _ifCaseCheck(on: "input", $0) } + ioResultMappings.map { _ifCaseCheck(on: "ioResult", $0) }
            guard !checks.isEmpty else { continue }  // No mappings, skip this nested state
            let toChildActionBody = (checks + ["return nil"]).joined(separator: "\n            ")

            // Generate fromChildIOResult to map each child IOResult to a parent IOResult.
            // A switch has no default: every child IOResult must be forwarded, or this fails to compile
            // ("switch must be exhaustive"). A child without IOResults (IOResult == Never) needs no forward.
            let individualForwards = resultForwards.filter { !$0.isWholeEnumForward }
            let wholeForward = resultForwards.first(where: \.isWholeEnumForward)
            let fromChildIOResultBody: String
            if individualForwards.isEmpty, let wholeForward {
                fromChildIOResultBody = ".\(wholeForward.parentCaseName)\(_argument(of: wholeForward, value: "childResult"))"
            } else if individualForwards.isEmpty {
                // No result forwards: an empty body, because an empty switch over a Never result warns "will never be
                // executed". A child that does have results still fails to compile here ("missing return").
                fromChildIOResultBody = "// Every IOResult of \(nestedState.featureName) must be forwarded with @Forward."
            } else {
                var resultCases = individualForwards.map { forward -> String in
                    let valueForwarding = _makeValueForwarding(forward.associatedValues)
                    return "case .\(forward.targetCaseName!)\(valueForwarding.pattern): return .\(forward.parentCaseName)\(valueForwarding.call)"
                }
                if let wholeForward {
                    resultCases.append("case let result: return .\(wholeForward.parentCaseName)\(_argument(of: wholeForward, value: "result"))")
                }
                fromChildIOResultBody = """
                // Every IOResult of \(nestedState.featureName) must be forwarded with @Forward.
                            switch childResult {
                            \(resultCases.joined(separator: "\n            "))
                            }
                """
            }

            // A child provided by a @NestedStateMachine property has that property's type, which may wrap the feature.
            let provider = childProviders[nestedState.propertyName]
            let childType = provider?.childType ?? nestedState.featureName
            let child = provider?.propertyName ?? "\(nestedState.featureName)()"

            let reducer = """
            NestedStateMachine<Self, \(childType)>(
                    state: \\.\(nestedState.propertyName),
                    toChildAction: { (action: Action) -> \(nestedState.featureName).Action? in
                        \(toChildActionBody)
                    },
                    fromChildIOResult: { @Sendable (childResult: \(nestedState.featureName).IOResult) -> IOResult in
                        \(fromChildIOResultBody)
                    },
                    child: { \(child) }
                )
            """

            reducers.append(reducer)
        }

        return reducers
    }

    /// A plain TCA reducer child: actions sent into it are parent Inputs, and actions its effects send are parent IOResults.
    private func _makeNestedReducer(
        _ nestedState: NestedStateProperty,
        forwards: (inputForwards: [_ForwardInfo], ioResultForwards: [_ForwardInfo])
    ) -> String {
        let feature = nestedState.featureName
        let ioResultForward = forwards.ioResultForwards[0]
        let ioResultCase = ioResultForward.parentCaseName
        var toChild = forwards.inputForwards.map { forward in
            """
            if case .input(.\(forward.parentCaseName)(let childAction)) = action {
                            return childAction
                        }
            """
        }
        toChild.append("""
            if case .ioResult(.\(ioResultCase)(let childAction)) = action {
                            return childAction
                        }
            """)

        return """
        NestedReducer<Self, \(feature)>(
                state: \\.\(nestedState.propertyName),
                toChildAction: { (action: Action) -> \(feature).Action? in
                    \(toChild.joined(separator: "\n            "))
                    return nil
                },
                fromChildAction: { @Sendable (childAction: \(feature).Action) -> IOResult in
                    .\(ioResultCase)\(_argument(of: ioResultForward, value: "childAction"))
                },
                child: { \(feature)() }
            )
        """
    }

    /// The mapping that turns a parent case into one of the child's inputs.
    private func _inputMapping(_ forward: _ForwardInfo) -> _ChildMapping {
        if forward.isValueForward {
            let valueForwarding = _makeValueInputForwarding(forward.associatedValues)
            return _ChildMapping(parentCase: ".\(forward.parentCaseName)\(valueForwarding.pattern)", childAction: ".input(\(valueForwarding.call))")
        }
        if forward.isWholeEnumForward {
            return _ChildMapping(parentCase: ".\(forward.parentCaseName)(let childInput)", childAction: ".input(childInput)")
        }
        let valueForwarding = _makeValueForwarding(forward.associatedValues)
        return _ChildMapping(parentCase: ".\(forward.parentCaseName)\(valueForwarding.pattern)", childAction: ".input(.\(forward.targetCaseName!)\(valueForwarding.call))")
    }

    /// `if case .input(.parentCase(let value)) = action { return .input(.childCase(value)) }`
    private func _ifCaseCheck(on parentEvent: String, _ mapping: _ChildMapping) -> String {
        """
        if case .\(parentEvent)(\(mapping.parentCase)) = action {
                        return \(mapping.childAction)
                    }
        """
    }

    /// The argument list that builds a parent case from one value, with the case's label if it has one:
    /// `(childResult)` for `case child(Child.IOResult)`, `(result: childResult)` for `case child(result: Child.IOResult)`.
    private func _argument(of forward: _ForwardInfo, value: String) -> String {
        guard let label = forward.associatedValues.first?.label else { return "(\(value))" }
        return "(\(label): \(value))"
    }

    private func _makeValueForwarding(_ associatedValues: [_AssociatedValue]) -> (pattern: String, call: String) {
        if associatedValues.isEmpty {
            return ("", "")
        }

        let bindings = associatedValues.enumerated().map { index, value -> String in
            let name = value.label ?? "v\(index)"
            return "let \(name)"
        }

        let args = associatedValues.enumerated().map { index, value -> String in
            let name = value.label ?? "v\(index)"
            // Include label in call if present: `label: value`
            if let label = value.label {
                return "\(label): \(name)"
            } else {
                return name
            }
        }

        return ("(\(bindings.joined(separator: ", ")))", "(\(args.joined(separator: ", ")))")
    }

    private func _makeValueInputForwarding(_ associatedValues: [_AssociatedValue]) -> (pattern: String, call: String) {
        let associatedValue = associatedValues[0]
        let name = associatedValue.label ?? "value"
        return ("(let \(name))", name)
    }
}

// MARK: - Helper Types

/// One parent case and the child action it becomes, e.g. `.counterIncrement` → `.input(.incrementTapped)`.
private struct _ChildMapping {
    let parentCase: String
    let childAction: String
}

private struct _AssociatedValue {
    let label: String?
    let type: String
}

private struct _ForwardInfo {
    let parentCaseName: String
    let associatedValues: [_AssociatedValue]
    let targetFeature: String
    let targetEnumType: String
    let targetCaseName: String?
    let isWholeEnumForward: Bool
    let isValueForward: Bool
    let isIOResult: Bool
}

private struct _ForwardTarget {
    let featureName: String
    let enumType: String
    let caseName: String?
    let isWholeEnumForward: Bool
}

// MARK: - Extensions

private extension _StateMachineAnalyzer {
    var _accessPrefix: String {
        _parentAccessModifier.map { $0 + " " } ?? ""
    }

    var _parentAccessModifier: String? {
        for modifier in parentDecl.modifiers {
            let text = modifier.name.text
            if text == "public" || text == "package" {
                return text
            }
        }
        return nil
    }
}

private extension VariableDeclSyntax {
    func _hasAttribute(named name: String) -> Bool {
        for attr in attributes {
            if case let .attribute(attribute) = attr,
               _StateMachineAnalyzer.isAttributeNamed(attribute, name: name) {
                return true
            }
        }
        return false
    }
}
