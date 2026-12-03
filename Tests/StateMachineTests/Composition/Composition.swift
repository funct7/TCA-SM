import ComposableArchitecture
import StateMachine

/// A child with one effect, composed into `Parent` by `@ComposableStateMachine`.
@StateMachine
struct Child: StateMachine {
    struct State: Equatable {
        var value = 0
    }

    enum Input: Sendable, Equatable {
        case load
        case impossible
    }

    typealias CancelID = Never

    enum IOEffect: Sendable, Hashable, CancelableByID {
        case load
    }

    enum IOResult: Sendable, Equatable {
        case loaded(Int)
    }

    static func reduceInput(_ state: State, _ input: Input) -> Transition {
        switch input {
        case .load: .effect(.load)
        case .impossible: .undefined
        }
    }

    static func reduceIOResult(_ state: State, _ ioResult: IOResult) -> Transition {
        switch ioResult {
        case .loaded(let value): .state(State(value: value))
        }
    }

    func runIOEffect(_ ioEffect: IOEffect) -> IOEffectJob<IOResult> {
        switch ioEffect {
        case .load: .value { .loaded(42) }
        }
    }
}

@StateMachine
@ComposableStateMachine
struct Parent: StateMachine {
    struct State: Equatable {
        @NestedState var child = Child.State()
    }

    enum Input: Sendable, Equatable {
        @Forward(Child.Input.load)
        case loadChild

        @Forward(Child.Input.impossible)
        case childImpossible
    }

    typealias CancelID = Never
    typealias IOEffect = Never

    enum IOResult: Sendable, Equatable {
        @Forward(Child.IOResult.self)
        case child(Child.IOResult)
    }

    static func reduceInput(_ state: State, _ input: Input) -> Transition {
        .identity
    }

    static func reduceIOResult(_ state: State, _ ioResult: IOResult) -> Transition {
        .identity
    }
}

/// A child whose custom body counts the actions it receives before running the state machine,
/// so a test can see that `NestedStateMachine` runs the child's whole body.
@StateMachine
struct ProbeChild: StateMachine {
    struct State: Equatable {
        var bodyRuns = 0
    }
    
    enum Input: Sendable, Equatable {
        case ping
    }
    
    typealias CancelID = Never
    typealias IOEffect = Never
    typealias IOResult = Never
    
    static func reduceInput(_ state: State, _ input: Input) -> Transition {
        .identity
    }
    
    var body: some Reducer<State, Action> {
        Reduce { state, _ in
            state.bodyRuns += 1
            return .none
        }
        Reduce { state, action in
            handle(action, state: &state)
        }
    }
}

@StateMachine
@ComposableStateMachine
struct ProbeParent: StateMachine {
    struct State: Equatable {
        @NestedState var child = ProbeChild.State()
    }
    
    enum Input: Sendable, Equatable {
        @Forward(ProbeChild.Input.ping)
        case pingChild
    }
    
    typealias CancelID = Never
    typealias IOEffect = Never
    typealias IOResult = Never
    
    static func reduceInput(_ state: State, _ input: Input) -> Transition {
        .identity
    }
}

/// A child that loads the value its parent gives it.
@StateMachine
struct InjectedChild: StateMachine {
    struct State: Equatable {
        var value = 0
    }

    enum Input: Sendable, Equatable {
        case load
    }

    typealias CancelID = Never

    enum IOEffect: Sendable, Hashable, CancelableByID {
        case load
    }

    enum IOResult: Sendable, Equatable {
        case loaded(Int)
    }

    let loadedValue: Int

    static func reduceInput(_ state: State, _ input: Input) -> Transition {
        switch input {
        case .load: .effect(.load)
        }
    }

    static func reduceIOResult(_ state: State, _ ioResult: IOResult) -> Transition {
        switch ioResult {
        case .loaded(let value): .state(State(value: value))
        }
    }

    func runIOEffect(_ ioEffect: IOEffect) -> IOEffectJob<IOResult> {
        let loadedValue = loadedValue
        return switch ioEffect {
        case .load: .value { .loaded(loadedValue) }
        }
    }
}

/// A parent that provides its child with `@NestedStateMachine`, passing the child its own value.
@StateMachine
@ComposableStateMachine
struct InjectingParent: StateMachine {
    struct State: Equatable {
        @NestedState var child = InjectedChild.State()
    }

    enum Input: Sendable, Equatable {
        @Forward(InjectedChild.Input.load)
        case loadChild
    }

    typealias CancelID = Never
    typealias IOEffect = Never

    enum IOResult: Sendable, Equatable {
        @Forward(InjectedChild.IOResult.self)
        case child(InjectedChild.IOResult)
    }

    let childValue: Int

    @NestedStateMachine
    var child: InjectedChild { InjectedChild(loadedValue: childValue) }

    static func reduceInput(_ state: State, _ input: Input) -> Transition {
        .identity
    }

    static func reduceIOResult(_ state: State, _ ioResult: IOResult) -> Transition {
        .identity
    }
}
