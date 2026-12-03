import SwiftSyntax
import SwiftSyntaxMacros
import Foundation

/// A `@ComposableStateMachine` declaration, read and checked: each `@NestedState` child and how the parent composes
/// it. `CompositionGeneration.swift` writes the code for it.
struct CompositionAnalyzer {
    /// The access modifier for the generated `body`, with a trailing space, or "" for internal.
    let accessPrefix: String
    /// The children, in the order State declares them.
    let children: [NestedChild]

    static func analyze(declaration: some DeclGroupSyntax, in context: some MacroExpansionContext) throws -> Self {
        // A state machine is a TCA Reducer, which an actor cannot be.
        guard declaration.is(StructDeclSyntax.self) else {
            throw MacroError.message("@ComposableStateMachine can only be attached to a struct")
        }

        let nestedStates = _nestedStates(in: declaration)
        let childProviders = try _childProviders(in: declaration, nestedStateNames: nestedStates.names)
        let forwards = try _writtenForwards(in: declaration, of: .input) + _writtenForwards(in: declaration, of: .ioResult)
        try _validateComposition(nestedStates: nestedStates.properties, forwards: forwards)

        let children = try nestedStates.properties.map { state in
            try _child(
                state,
                provider: childProviders[state.propertyName],
                forwards: forwards.filter { $0.child == state.featureName }
            )
        }
        return Self(accessPrefix: memberAccessPrefix(of: declaration, in: context), children: children)
    }
}

private extension CompositionAnalyzer {

    /// The `@NestedState` properties of State that could be read, and the names of all of them.
    static func _nestedStates(in declaration: some DeclGroupSyntax) -> (properties: [NestedStateProperty], names: Set<String>) {
        let stateStruct = declaration.memberBlock.members
            .compactMap { $0.decl.as(StructDeclSyntax.self) }
            .first { $0.name.text == "State" }

        var properties: [NestedStateProperty] = []
        var names: Set<String> = []
        for member in stateStruct?.memberBlock.members ?? [] {
            guard let varDecl = member.decl.as(VariableDeclSyntax.self),
                  varDecl._hasAttribute(named: "NestedState") else { continue }
            // A property that cannot be read is reported by @NestedState itself, on the property.
            properties += (try? NestedStateProperty.read(varDecl)) ?? []
            names.formUnion(varDecl.bindings.compactMap { $0.pattern.as(IdentifierPatternSyntax.self)?.identifier.text })
        }
        return (properties, names)
    }

    /// The `@NestedStateMachine` properties that provide children, by property name. Each pairs with the
    /// `@NestedState` of the same name.
    static func _childProviders(
        in declaration: some DeclGroupSyntax,
        nestedStateNames: Set<String>
    ) throws -> [String: NestedStateMachineProperty] {
        var providers: [String: NestedStateMachineProperty] = [:]
        for member in declaration.memberBlock.members {
            guard let varDecl = member.decl.as(VariableDeclSyntax.self),
                  varDecl._hasAttribute(named: "NestedStateMachine"),
                  // A property that cannot be read is reported by @NestedStateMachine itself, on the property.
                  let provider = try? NestedStateMachineProperty.read(varDecl) else { continue }
            guard nestedStateNames.contains(provider.propertyName) else {
                throw MacroError.message("@NestedStateMachine var \(provider.propertyName) has no matching @NestedState var \(provider.propertyName) in State")
            }
            providers[provider.propertyName] = provider
        }
        return providers
    }

    /// The forwards written on the cases of the parent's Input or IOResult, each checked on its own.
    static func _writtenForwards(in declaration: some DeclGroupSyntax, of parentEnum: _ParentEnum) throws -> [_WrittenForward] {
        guard let enumDecl = declaration.memberBlock.members
            .compactMap({ $0.decl.as(EnumDeclSyntax.self) })
            .first(where: { $0.name.text == parentEnum.rawValue }) else { return [] }

        var forwards: [_WrittenForward] = []
        for member in enumDecl.memberBlock.members {
            guard let caseDecl = member.decl.as(EnumCaseDeclSyntax.self),
                  let forward = try _writtenForward(on: caseDecl, of: parentEnum) else { continue }
            if forward.takesWholeEnum,
               let existing = forwards.first(where: { $0.takesWholeEnum && $0.child == forward.child && $0.childEnum == forward.childEnum }) {
                throw MacroError.message("Whole-target forwarding for \(forward.child).\(forward.childEnum.rawValue) is already declared on \(parentEnum.rawValue).\(existing.parentCase.name)")
            }
            forwards.append(forward)
        }
        return forwards
    }

    /// The forward on one case declaration, or nil when it has none.
    static func _writtenForward(on caseDecl: EnumCaseDeclSyntax, of parentEnum: _ParentEnum) throws -> _WrittenForward? {
        let forwardAttributes = caseDecl._attributes(named: "Forward")
        let forwardValueAttributes = caseDecl._attributes(named: "ForwardValue")
        guard let attribute = forwardAttributes.first ?? forwardValueAttributes.first,
              let element = caseDecl.elements.first else { return nil }

        let enumName = parentEnum.rawValue
        let caseName = element.name.text
        if !forwardAttributes.isEmpty && !forwardValueAttributes.isEmpty {
            throw MacroError.message("Use either @Forward or @ForwardValue on \(enumName).\(caseName), not both")
        }
        for (attributeName, attributes) in [("Forward", forwardAttributes), ("ForwardValue", forwardValueAttributes)] where attributes.count > 1 {
            throw MacroError.message("Use one @\(attributeName) on \(enumName).\(caseName)")
        }
        let isValueForward = forwardAttributes.isEmpty
        let attributeName = isValueForward ? "ForwardValue" : "Forward"
        if caseDecl.elements.count > 1 {
            let names = caseDecl.elements.map(\.name.text).joined(separator: ", ")
            throw MacroError.message("@\(attributeName) on \(enumName).\(caseName) is attached to several cases (\(names)); declare each forwarded case on its own")
        }

        let associatedValues = element.parameterClause?.parameters.map { parameter in
            AssociatedValue(
                label: parameter.firstName?.text == "_" ? nil : parameter.firstName?.text,
                type: parameter.type.trimmedDescription
            )
        } ?? []
        if isValueForward && associatedValues.count != 1 {
            throw MacroError.message("@ForwardValue requires exactly one associated value on \(enumName).\(caseName)")
        }

        let target = try _parseTarget(of: attribute, attributeName: attributeName, requiredWholeEnum: isValueForward ? enumName : nil)

        // An Input case targets the child's Input. An IOResult case targets the child's IOResult (the child's results
        // come back through it) or the child's Input (the parent's own result goes into the child). Either can target
        // a plain reducer's whole Action.
        let allowedChildEnums: [_ChildEnum] = parentEnum == .ioResult ? [.ioResult, .input, .action] : [.input, .action]
        guard let childEnum = _ChildEnum(rawValue: target.enumName), allowedChildEnums.contains(childEnum) else {
            let required = parentEnum == .ioResult ? "IOResult or Input" : "Input"
            throw MacroError.message("@Forward on \(enumName).\(caseName) must target the child's \(required) (got \(target.child).\(target.enumName).\(target.caseName ?? "self"))")
        }
        // A value forward can't get here: `_parseTarget` already required it to target the parent's own enum.
        if childEnum == .action && target.caseName != nil {
            throw MacroError.message("@Forward on \(enumName).\(caseName) must forward a plain reducer's whole action: FeatureName.Action.self")
        }

        let selection: Selection = if isValueForward {
            .value
        } else if let childCase = target.caseName {
            .single(childCase)
        } else {
            .whole
        }
        if selection == .whole {
            try _validateWholeEnumForward(
                enumName: enumName,
                caseName: caseName,
                associatedValues: associatedValues,
                targetType: "\(target.child).\(target.enumName)"
            )
        }

        return _WrittenForward(
            parentEnum: parentEnum,
            attributeName: attributeName,
            parentCase: ParentCase(name: caseName, associatedValues: associatedValues),
            child: target.child,
            childEnum: childEnum,
            selection: selection
        )
    }

    /// Reads `Feature.Enum.case` or `Feature.Enum.self`. The feature name can hold dots and generic arguments.
    static func _parseTarget(of attribute: AttributeSyntax, attributeName: String, requiredWholeEnum: String?) throws -> _Target {
        guard let arguments = attribute.arguments else {
            throw MacroError.message("@\(attributeName) requires a target argument")
        }
        let argString: String
        if let labeledList = arguments.as(LabeledExprListSyntax.self), let first = labeledList.first {
            argString = first.expression.trimmedDescription
        } else {
            argString = arguments.trimmedDescription
        }

        let components = argString.split(separator: ".").map(String.init)
        guard components.count >= 3, let last = components.last else {
            throw MacroError.message("@\(attributeName) target must be in format FeatureName.EnumType.caseName or FeatureName.EnumType.self (got: \(argString))")
        }
        let enumName = components[components.count - 2]
        let child = components.dropLast(2).joined(separator: ".")
        let caseName = last == "self" ? nil : last

        if let requiredWholeEnum, caseName != nil || enumName != requiredWholeEnum {
            throw MacroError.message("@\(attributeName) target must be in format FeatureName.\(requiredWholeEnum).self (got: \(argString))")
        }
        return _Target(child: child, enumName: enumName, caseName: caseName)
    }

    static func _validateWholeEnumForward(
        enumName: String,
        caseName: String,
        associatedValues: [AssociatedValue],
        targetType: String
    ) throws {
        guard associatedValues.count == 1, associatedValues[0].type == targetType else {
            throw MacroError.message("Whole-enum @Forward on \(enumName).\(caseName) requires exactly one associated value of type \(targetType)")
        }
    }

    /// Forwards are matched to a `@NestedState` child by the child's type name. Each forward needs a child of that
    /// type, each child needs a forward, and a child type can be nested only once.
    static func _validateComposition(nestedStates: [NestedStateProperty], forwards: [_WrittenForward]) throws {
        var propertiesByFeature: [String: [String]] = [:]
        for nestedState in nestedStates {
            propertiesByFeature[nestedState.featureName, default: []].append(nestedState.propertyName)
        }
        for (feature, properties) in propertiesByFeature.sorted(by: { $0.key < $1.key }) where properties.count > 1 {
            throw MacroError.message("\(feature) is nested more than once (\(properties.joined(separator: ", "))). Forwards are matched to a child by its type, so a child type can be nested only once")
        }
        for forward in forwards where propertiesByFeature[forward.child] == nil {
            throw MacroError.message("@\(forward.attributeName) on \(forward.parentEnum.rawValue).\(forward.parentCase.name) targets \(forward.child), but State has no @NestedState of type \(forward.child).State. Name the child the same way in both, and declare State, Input and IOResult inside the parent, not in an extension")
        }
        for nestedState in nestedStates where !forwards.contains(where: { $0.child == nestedState.featureName }) {
            throw MacroError.message("@NestedState var \(nestedState.propertyName) has no @Forward to \(nestedState.featureName), so it would never run. Forward its inputs or results, or remove @NestedState")
        }
    }

    /// Classifies a child by its forwards: a plain reducer when they forward its whole Action, otherwise a state
    /// machine.
    static func _child(
        _ state: NestedStateProperty,
        provider: NestedStateMachineProperty?,
        forwards: [_WrittenForward]
    ) throws -> NestedChild {
        let feature = state.featureName
        let actionForwards = forwards.filter { $0.childEnum == .action }
        if !actionForwards.isEmpty {
            // A plain reducer: the actions its effects send need an IOResult case, and it cannot also be forwarded as
            // a state machine or provided by @NestedStateMachine.
            guard actionForwards.count == forwards.count else {
                throw MacroError.message("Forward either \(feature).Action.self (a plain reducer) or \(feature)'s Input and IOResult (a state machine), not both")
            }
            guard let result = actionForwards.first(where: { $0.parentEnum == .ioResult }) else {
                throw MacroError.message("Plain reducer \(feature) needs an IOResult case with @Forward(\(feature).Action.self) for the actions its effects send")
            }
            if provider != nil {
                throw MacroError.message("@NestedStateMachine var \(state.propertyName) provides a state machine, but \(feature) is a plain reducer; it is created with \(feature)()")
            }
            let inputs = actionForwards.filter { $0.parentEnum == .input }.map(\.parentCase)
            return NestedChild(state: state, provider: nil, composition: .reducer(inputs: inputs, result: result.parentCase))
        }

        let results = forwards.filter { $0.parentEnum == .ioResult && $0.childEnum == .ioResult }
        try _validateResults(results, of: feature)
        return NestedChild(
            state: state,
            provider: provider,
            composition: .stateMachine(
                inputs: forwards.filter { $0.parentEnum == .input }.map(\.forward),
                commands: forwards.filter { $0.parentEnum == .ioResult && $0.childEnum == .input }.map(\.forward),
                results: results.map(\.forward)
            )
        )
    }

    /// Each child result comes back through one parent case, so two parent cases can't take the same child case.
    static func _validateResults(_ results: [_WrittenForward], of feature: String) throws {
        var parentCasesByChildCase: [String: String] = [:]
        for result in results {
            guard case .single(let childCase) = result.selection else { continue }
            if let existing = parentCasesByChildCase[childCase] {
                throw MacroError.message("IOResult.\(existing) and IOResult.\(result.parentCase.name) both forward \(feature).IOResult.\(childCase); each child result comes back through one parent case")
            }
            parentCasesByChildCase[childCase] = result.parentCase.name
        }
    }

}

/// The parent enum a forward is written in.
private enum _ParentEnum : String {
    case input = "Input"
    case ioResult = "IOResult"
}

/// The child enum a forward targets.
private enum _ChildEnum : String {
    case input = "Input"
    case ioResult = "IOResult"
    case action = "Action"
}

/// A forward's target as written: `Feature.Enum.case`, or `Feature.Enum.self` with no case.
private struct _Target {
    let child: String
    let enumName: String
    let caseName: String?
}

/// One `@Forward` or `@ForwardValue` as written on a parent case, checked on its own.
private struct _WrittenForward {
    let parentEnum: _ParentEnum
    let attributeName: String
    let parentCase: ParentCase
    /// The child's type name, as written.
    let child: String
    let childEnum: _ChildEnum
    let selection: Selection

    var forward: Forward {
        Forward(parentCase: parentCase, selection: selection)
    }

    /// Whether it takes the child's whole Input or IOResult, which one case per parent enum may do.
    var takesWholeEnum: Bool {
        switch selection {
        case .single: false
        case .whole, .value: true
        }
    }
}

extension AttributeSyntax {
    /// Whether the attribute is `@name`, `@name(…)`, or module-qualified, as in `@StateMachine.name(…)`.
    func isNamed(_ name: String) -> Bool {
        if let identifier = attributeName.as(IdentifierTypeSyntax.self) {
            return identifier.name.text == name
        }
        if let member = attributeName.as(MemberTypeSyntax.self) {
            return member.name.text == name
        }
        return false
    }
}

private extension EnumCaseDeclSyntax {
    func _attributes(named name: String) -> [AttributeSyntax] {
        attributes.compactMap { element in
            switch element {
            case .attribute(let attribute): attribute.isNamed(name) ? attribute : nil
            case .ifConfigDecl: nil
            }
        }
    }
}

private extension VariableDeclSyntax {
    func _hasAttribute(named name: String) -> Bool {
        attributes.contains { element in
            switch element {
            case .attribute(let attribute): attribute.isNamed(name)
            case .ifConfigDecl: false
            }
        }
    }
}
