import ComposableArchitecture

public extension StateMachine {
    
    static func reduce(_ state: State, _ action: Action) -> Transition {
        switch action {
        case .input(let input): reduceInput(state, input)
        case .ioResult(let ioResult): reduceIOResult(state, ioResult)
        }
    }
    
    func applyIOEffect(_ ioEffect: IOEffect) -> Effect<Action> {
        let results = runIOEffect(ioEffect)
        return .run { send in
            for try await result in results {
                await send(.ioResult(result))
            }
        }
    }
    
    /// Runs the effect, cancellable by its ``CancelableByID/cancelID`` when it has one.
    func cancellableIOEffect(_ ioEffect: IOEffect) -> Effect<Action> {
        let effect = applyIOEffect(ioEffect)
        return ioEffect.cancelID.map { effect.cancellable(id: $0) } ?? effect
    }
    
    /// Applies the transition that `action` produced: cancels its cancel IDs, replaces the state,
    /// then starts all its effects together.
    ///
    /// An `undefined` transition is applied like `identity`, and a duplicate effect starts once. Both are reported
    /// to the runtime's ``StateMachineErrorReporter`` by an effect, naming only the cases of the state,
    /// the action and the effect.
    func apply(_ transition: Transition, for action: Action, to state: inout State) -> Effect<Action> {
        let report = Self.reportEffect(Self.errors(in: transition, state: state, action: action))
        guard case .defined(let changes) = transition else { return report }
        if let nextState = changes.nextState { state = nextState }
        return .merge(
            report,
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

    func reduceNested(into state: inout State, action: Action) -> Effect<Action> {
        .none
    }

    /// Runs the nested children first, then this state machine's own transition on the state they changed.
    var body: some Reducer<State, Action> {
        Reduce { state, action in
            let nested = reduceNested(into: &state, action: action)
            let own = handle(action, state: &state)
            return .merge(nested, own)
        }
    }

}

public extension StateMachine where IOResult == Never {
    
    static func reduceIOResult(_ state: State, _ ioResult: Never) -> Transition { }
    
    func runIOEffect(_ ioEffect: Never) -> IOResultStream { }

}

public extension StateMachine {
    
    /// The state's case name, or its type name when the state is a struct. Case names only, never values.
    static func stateName(_ state: State) -> String {
        StateMachineNames.caseName(of: state)
    }
    
    /// The event's kind and case name, e.g. `input cancel`. Case names only, never values.
    static func eventName(_ event: Action) -> String {
        switch event {
        case .input(let input): "input \(StateMachineNames.caseName(of: input))"
        case .ioResult(let ioResult): "ioResult \(StateMachineNames.caseName(of: ioResult))"
        }
    }
    
    /// The effect's case name. Case names only, never values.
    static func effectName(_ effect: IOEffect) -> String {
        StateMachineNames.caseName(of: effect)
    }
    
    /// The cancel ID's case name. Case names only, never values.
    static func cancelIDName(_ cancelID: CancelID) -> String {
        StateMachineNames.caseName(of: cancelID)
    }
    
}

extension StateMachine {
    
    /// The feature that reports name: the decorated state machine for a `Decorated` one.
    static var featureName: String {
        (Self.self as? any DecoratedStateMachine.Type)?.baseFeatureName ?? String(reflecting: Self.self)
    }
    
    /// The mistakes in a transition, named by case only.
    ///
    /// The names are built only when there is a mistake, so a correct transition costs no reflection.
    static func errors(in transition: Transition, state: State, action: Action) -> [StateMachineError] {
        let kinds: [StateMachineError.Kind] = switch transition {
        case .undefined: [.undefinedTransition]
        case .defined(let changes): changes.duplicateEffects.map { .duplicateEffect(effect: effectName($0)) }
        }
        guard !kinds.isEmpty else { return [] }

        let feature = featureName
        let stateCase = stateName(state)
        let event = eventName(action)
        return kinds.map { StateMachineError(kind: $0, feature: feature, state: stateCase, event: event) }
    }
    
    /// Reports the errors to the reporter of the runtime that is reducing right now.
    static func reportEffect(_ errors: [StateMachineError]) -> Effect<Action> {
        guard !errors.isEmpty else { return .none }
        let reporter = ErrorReporterContext.current
        return .run { _ in
            for error in errors {
                await reporter.report(error)
            }
        }
    }
    
}
