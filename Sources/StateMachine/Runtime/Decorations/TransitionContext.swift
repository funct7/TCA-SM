import ComposableArchitecture

/// What a decoration sees of one transition: the state it was computed from, the event, and its changes.
///
/// It only exists for a defined transition, so an `.undefined` one never gets decoration effects.
public struct TransitionContext<SM : StateMachine> {
    /// The state this state machine's transition was computed from. For a composed state machine, it already
    /// includes what its children did with the same event.
    public let oldState: SM.State
    public let event: SM.Action
    public let changes: SM.Transition.Changes

    /// The state after the transition: its next state, or the old state when it keeps it.
    public var newState: SM.State {
        changes.nextState ?? oldState
    }

    /// Creates a context, for example to test a decoration's effects on their own:
    ///
    /// ```swift
    /// guard case .defined(let changes) = Feature.reduce(state, event) else { return XCTFail() }
    /// let effects = Analytics.effects(for: TransitionContext(oldState: state, event: event, changes: changes))
    /// ```
    public init(oldState: SM.State, event: SM.Action, changes: SM.Transition.Changes) {
        self.oldState = oldState
        self.event = event
        self.changes = changes
    }
}
