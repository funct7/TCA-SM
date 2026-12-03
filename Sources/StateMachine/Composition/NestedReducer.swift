import ComposableArchitecture

/// A reducer that runs a plain TCA reducer as a child of a state machine, on part of the parent's state.
///
/// A child action's place in the parent depends on where it comes from, not on its case:
/// - An action sent into the child, by a view or forwarded by the parent, is a parent Input.
/// - An action the child's effects send is a parent IOResult: `fromChildAction` maps it, and it goes back into
///   the child through `toChildAction`, like any result of IO the child started.
///
/// So a `.delegate(…)` sent by a view is an Input, and one sent by `.send(.delegate(…))` in an effect is an IOResult.
///
/// Usage:
/// ```swift
/// var body: some Reducer<State, Action> {
///     NestedReducer<Self, MapReducer>(
///         state: \.map,
///         toChildAction: { action in
///             switch action {
///             case .input(.map(let childAction)), .ioResult(.map(let childAction)): childAction
///             default: nil
///             }
///         },
///         fromChildAction: { childAction in .map(childAction) },
///         child: { MapReducer() }
///     )
///     // ... parent's own reducer
/// }
/// ```
public struct NestedReducer<Parent : StateMachine, Child : Reducer> : Reducer {
    public typealias State = Parent.State
    public typealias Action = Parent.Action

    private let _statePath: WritableKeyPath<Parent.State, Child.State>
    private let _toChildAction: (Parent.Action) -> Child.Action?
    private let _fromChildAction: @Sendable (Child.Action) -> Parent.IOResult
    private let _child: () -> Child

    /// Creates a nested reducer.
    ///
    /// - Parameters:
    ///   - state: WritableKeyPath to the child's state within the parent's state.
    ///   - toChildAction: Maps parent actions, Inputs and IOResults, to child actions. Returns `nil` for actions
    ///     that aren't for the child.
    ///   - fromChildAction: Maps each action the child's effects send to a parent IOResult.
    ///   - child: A closure that creates the child reducer.
    public init(
        state: WritableKeyPath<Parent.State, Child.State>,
        toChildAction: @escaping (Parent.Action) -> Child.Action?,
        fromChildAction: @escaping @Sendable (Child.Action) -> Parent.IOResult,
        child: @escaping () -> Child
    ) {
        self._statePath = state
        self._toChildAction = toChildAction
        self._fromChildAction = fromChildAction
        self._child = child
    }

    public func reduce(into state: inout Parent.State, action: Parent.Action) -> Effect<Parent.Action> {
        guard let childAction = _toChildAction(action) else {
            return .none
        }
        // Run the child's whole body on the scoped state, the same way TCA's Scope runs its child.
        let childEffect = _child()._reduce(into: &state[keyPath: _statePath], action: childAction)
        let fromChildAction = _fromChildAction

        // Whatever the child's effects send is the result of IO the child started.
        return childEffect.map { childAction in .ioResult(fromChildAction(childAction)) }
    }
}
