import SwiftSyntax
import SwiftSyntaxBuilder
import Foundation

/// Writes a composition's generated `body`: a `NestedStateMachine` or `NestedReducer` for each child, then the
/// parent's own `Reduce`.
extension CompositionAnalyzer {

    func makeGeneratedMembers() -> [DeclSyntax] {
        let reducers = children.map(_makeReducer(for:))
        let reducerList = reducers.isEmpty ? "" : reducers.joined(separator: "\n\n") + "\n\n"

        let body: DeclSyntax = """
        @ReducerBuilder<State, Action>
        \(raw: accessPrefix)var body: some Reducer<State, Action> {
            \(raw: reducerList)Reduce { state, action in
                handle(action, state: &state)
            }
        }
        """

        return [body]
    }

}

private extension CompositionAnalyzer {

    func _makeReducer(for child: NestedChild) -> String {
        switch child.composition {
        case .stateMachine(let inputs, let commands, let results):
            _makeNestedStateMachine(child, inputs: inputs, commands: commands, results: results)
        case .reducer(let inputs, let result):
            _makeNestedReducer(child.state, inputs: inputs, result: result)
        }
    }

    func _makeNestedStateMachine(_ child: NestedChild, inputs: [Forward], commands: [Forward], results: [Forward]) -> String {
        let feature = child.state.featureName

        // Each mapping turns one parent case into a child action. IOResult cases that target the child's Input
        // (commands) deliver the parent's own result into the child as an Input; the rest carry the child's results.
        let inputMappings = inputs.map(_inputMapping(_:))
        let ioResultMappings = results.map(_resultMapping(_:)) + commands.map(_inputMapping(_:))

        // `if case` checks rather than a switch, whose `default` would warn "will never be executed" when the parent
        // forwards every case.
        let checks = inputMappings.map { _ifCaseCheck(on: "input", $0) } + ioResultMappings.map { _ifCaseCheck(on: "ioResult", $0) }
        let toChildActionBody = (checks + ["return nil"]).joined(separator: "\n            ")

        // A child provided by a @NestedStateMachine property has that property's type, which may wrap the feature.
        let childType = child.provider?.childType ?? feature
        let childInstance = child.provider?.propertyName ?? "\(feature)()"

        return """
        NestedStateMachine<Self, \(childType)>(
                state: \\.\(child.state.propertyName),
                toChildAction: { (action: Action) -> \(feature).Action? in
                    \(toChildActionBody)
                },
                fromChildIOResult: { @Sendable (childResult: \(feature).IOResult) -> IOResult in
                    \(_fromChildIOResultBody(feature: feature, results: results))
                },
                child: { \(childInstance) }
            )
        """
    }

    /// Maps each child IOResult to a parent IOResult. A switch has no default: every child IOResult must be forwarded,
    /// or it fails to compile ("switch must be exhaustive"). A child without IOResults (`IOResult == Never`) needs no
    /// forward.
    func _fromChildIOResultBody(feature: String, results: [Forward]) -> String {
        let singles = results.compactMap { forward -> (parentCase: ParentCase, childCase: String)? in
            switch forward.selection {
            case .single(let childCase): (forward.parentCase, childCase)
            case .whole, .value: nil
            }
        }
        // A whole-enum or value forward catches every result the single-case forwards don't.
        let catchAll = results.first { forward in
            switch forward.selection {
            case .single: false
            case .whole, .value: true
            }
        }

        if singles.isEmpty, let catchAll {
            return ".\(catchAll.parentCase.name)\(_argument(of: catchAll.parentCase, value: "childResult"))"
        }
        if singles.isEmpty {
            // An empty body, because an empty switch over a Never result warns "will never be executed". A child that
            // does have results still fails to compile here ("missing return").
            return "// Every IOResult of \(feature) must be forwarded with @Forward."
        }

        var resultCases = singles.map { single -> String in
            let valueForwarding = _makeValueForwarding(single.parentCase.associatedValues)
            return "case .\(single.childCase)\(valueForwarding.pattern): return .\(single.parentCase.name)\(valueForwarding.call)"
        }
        if let catchAll {
            resultCases.append("case let result: return .\(catchAll.parentCase.name)\(_argument(of: catchAll.parentCase, value: "result"))")
        }
        return """
        // Every IOResult of \(feature) must be forwarded with @Forward.
                    switch childResult {
                    \(resultCases.joined(separator: "\n            "))
                    }
        """
    }

    /// A plain TCA reducer child: actions sent into it are parent Inputs, and actions its effects send are parent IOResults.
    func _makeNestedReducer(_ state: NestedStateProperty, inputs: [ParentCase], result: ParentCase) -> String {
        let feature = state.featureName
        var toChild = inputs.map { parentCase in
            """
            if case .input(.\(parentCase.name)(let childAction)) = action {
                            return childAction
                        }
            """
        }
        toChild.append("""
            if case .ioResult(.\(result.name)(let childAction)) = action {
                            return childAction
                        }
            """)

        return """
        NestedReducer<Self, \(feature)>(
                state: \\.\(state.propertyName),
                toChildAction: { (action: Action) -> \(feature).Action? in
                    \(toChild.joined(separator: "\n            "))
                    return nil
                },
                fromChildAction: { @Sendable (childAction: \(feature).Action) -> IOResult in
                    .\(result.name)\(_argument(of: result, value: "childAction"))
                },
                child: { \(feature)() }
            )
        """
    }

    /// The mapping that turns a parent case into one of the child's inputs.
    func _inputMapping(_ forward: Forward) -> _ChildMapping {
        let parentCase = forward.parentCase
        switch forward.selection {
        case .value:
            let valueForwarding = _makeSingleValueForwarding(parentCase.associatedValues)
            return _ChildMapping(parentCase: ".\(parentCase.name)\(valueForwarding.pattern)", childAction: ".input(\(valueForwarding.call))")
        case .whole:
            return _ChildMapping(parentCase: ".\(parentCase.name)(let childInput)", childAction: ".input(childInput)")
        case .single(let childCase):
            let valueForwarding = _makeValueForwarding(parentCase.associatedValues)
            return _ChildMapping(parentCase: ".\(parentCase.name)\(valueForwarding.pattern)", childAction: ".input(.\(childCase)\(valueForwarding.call))")
        }
    }

    /// The mapping that turns a parent case into one of the child's results, which goes back into the child.
    func _resultMapping(_ forward: Forward) -> _ChildMapping {
        let parentCase = forward.parentCase
        switch forward.selection {
        case .value:
            let valueForwarding = _makeSingleValueForwarding(parentCase.associatedValues)
            return _ChildMapping(parentCase: ".\(parentCase.name)\(valueForwarding.pattern)", childAction: ".ioResult(\(valueForwarding.call))")
        case .whole:
            return _ChildMapping(parentCase: ".\(parentCase.name)(let childResult)", childAction: ".ioResult(childResult)")
        case .single(let childCase):
            let valueForwarding = _makeValueForwarding(parentCase.associatedValues)
            return _ChildMapping(parentCase: ".\(parentCase.name)\(valueForwarding.pattern)", childAction: ".ioResult(.\(childCase)\(valueForwarding.call))")
        }
    }

    /// `if case .input(.parentCase(let value)) = action { return .input(.childCase(value)) }`
    func _ifCaseCheck(on parentEvent: String, _ mapping: _ChildMapping) -> String {
        """
        if case .\(parentEvent)(\(mapping.parentCase)) = action {
                        return \(mapping.childAction)
                    }
        """
    }

    /// The argument list that builds a parent case from one value, with the case's label if it has one:
    /// `(childResult)` for `case child(Child.IOResult)`, `(result: childResult)` for `case child(result: Child.IOResult)`.
    func _argument(of parentCase: ParentCase, value: String) -> String {
        guard let label = parentCase.associatedValues.first?.label else { return "(\(value))" }
        return "(\(label): \(value))"
    }

    /// Binds every associated value of a parent case and passes them on with their labels:
    /// `(let name, let v1)` and `(name: name, v1)`.
    func _makeValueForwarding(_ associatedValues: [AssociatedValue]) -> (pattern: String, call: String) {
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

    /// Binds a parent case's one value, which is the child's whole Input or IOResult: `(let value)` and `value`.
    func _makeSingleValueForwarding(_ associatedValues: [AssociatedValue]) -> (pattern: String, call: String) {
        let name = associatedValues.first?.label ?? "value"
        return ("(let \(name))", name)
    }

}

/// One parent case and the child action it becomes, e.g. `.counterIncrement` → `.input(.incrementTapped)`.
private struct _ChildMapping {
    let parentCase: String
    let childAction: String
}
