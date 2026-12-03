import ComposableArchitecture

public extension StateMachine {
    
    /// Applies the transition that `action` produced: cancels its cancel IDs, replaces the state,
    /// then starts all its effects together, along with what the runtime adds to it.
    ///
    /// Applying starts no IO: each effect's job starts when TCA runs its effect, after the cancels.
    ///
    /// An `undefined` transition is applied like `identity`, and a duplicate effect starts once. The runtime reports
    /// both, and adds its decorations' effects to a defined transition.
    func apply(_ transition: Transition, for action: Action, to state: inout State) -> Effect<Action> {
        let runtime = Self.runtimeEffect(for: transition, state: state, action: action)
        guard case .defined(let changes) = transition else { return runtime }
        if let nextState = changes.nextState { state = nextState }
        return .merge(
            runtime,
            .concatenate(
                .merge(changes.cancelIDs.map { Effect.cancel(id: $0) }),
                .merge(changes.effects.map(cancellableIOEffect(_:)))
            )
        )
    }
    
    /// Reduces the action and applies the transition. `reduce(_:_:)` stays free of reports,
    /// so it can be called as a pure query.
    func handle(_ action: Action, state: inout State) -> Effect<Action> {
        apply(Self.reduce(state, action), for: action, to: &state)
    }
    
    var body: some Reducer<State, Action> {
        Reduce { state, action in
            handle(action, state: &state)
        }
    }
    
}
