import Foundation

/// An associated value of a parent case: its label, if it has one, and its type.
struct AssociatedValue {
    let label: String?
    let type: String
}

/// A case of the parent's Input or IOResult, with its associated values.
struct ParentCase {
    let name: String
    let associatedValues: [AssociatedValue]
}

/// What a forward selects in the child's Input or IOResult.
enum Selection : Equatable {
    /// `@Forward(Child.Input.someCase)`: one case. The parent case's values become its values.
    case single(String)
    /// `@Forward(Child.Input.self)`: the parent case carries a whole child value.
    case whole
    /// `@ForwardValue(Child.Input.self)`: the parent case's one value is the child's whole Input or IOResult.
    case value
}

/// A parent case, and what it selects in a child's Input or IOResult.
struct Forward {
    let parentCase: ParentCase
    let selection: Selection
}

/// How a parent composes one `@NestedState` child.
enum ChildComposition {
    /// A child state machine.
    /// - inputs: parent Input cases that become the child's inputs.
    /// - commands: parent IOResult cases that become the child's inputs: the parent's own results, sent into the child.
    /// - results: parent IOResult cases that the child's results come back as.
    case stateMachine(inputs: [Forward], commands: [Forward], results: [Forward])
    /// A plain TCA reducer child: the parent Input cases sent into it, and the parent IOResult case that the actions
    /// of its effects come back as.
    case reducer(inputs: [ParentCase], result: ParentCase)
}

/// A `@NestedState` child: its state property, the property that provides it, if any, and how it is composed.
struct NestedChild {
    let state: NestedStateProperty
    let provider: NestedStateMachineProperty?
    let composition: ChildComposition
}
