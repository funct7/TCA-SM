import ComposableArchitecture

extension StateMachine {
    
    /// What the runtime adds to a transition `apply` applies: the reports of its mistakes and, for a defined one,
    /// its decorations' effects. `state` is the state the transition was computed from.
    static func runtimeEffect(for transition: Transition, state: State, action: Action) -> Effect<Action> {
        let report = reportEffect(errors(in: transition, state: state, action: action))
        guard case .defined(let changes) = transition else { return report }
        let decorations = decorationEffect(for: TransitionContext<Self>(oldState: state, event: action, changes: changes))
        return .merge(report, decorations)
    }
    
}

extension StateMachine {
    
    /// The mistakes in a transition, named by case only.
    ///
    /// The names are built only when there is a mistake, so a correct transition costs no reflection.
    static func errors(in transition: Transition, state: State, action: Action) -> [StateMachineError] {
        let kinds: [StateMachineError.Kind] = switch transition {
        case .undefined: [.undefinedTransition]
        case .defined(let changes): changes.duplicateEffects.map { .duplicateEffect(effect: effectName($0)) }
        }
        guard !kinds.isEmpty else { return [] }

        let feature = String(reflecting: Self.self)
        let stateCase = stateName(state)
        let event = eventName(action)
        return kinds.map { StateMachineError(kind: $0, feature: feature, state: stateCase, event: event) }
    }
    
    /// Reports the errors to the reporter of the runtime that is reducing right now.
    static func reportEffect(_ errors: [StateMachineError]) -> Effect<Action> {
        guard !errors.isEmpty else { return .none }
        let reporter = RuntimeContext.errorReporter
        return .run { _ in
            for error in errors {
                await reporter.report(error)
            }
        }
    }
    
}

extension StateMachine {
    
    /// The effects the runtime's decorations add to a defined transition of this state machine.
    static func decorationEffect(for context: TransitionContext<Self>) -> Effect<Action> {
        let decorations = RuntimeContext.decorations
        guard !decorations.isEmpty else { return .none }
        return .merge(decorations.map { $0.effect(for: context) })
    }
    
}
