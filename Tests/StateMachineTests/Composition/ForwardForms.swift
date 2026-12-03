import ComposableArchitecture
import StateMachine

/// A child with labeled associated values, for single-case and whole-enum forwards.
@StateMachine
struct Pair: StateMachine {
    struct State: Equatable {
        var events: [String] = []
    }

    enum Input: Sendable, Equatable {
        case set(name: String, value: Int)
        case ping
    }

    typealias CancelID = Never

    enum IOEffect: Sendable, Hashable, CancelableByID {
        case echo(name: String, value: Int)
        case pong
    }

    enum IOResult: Sendable, Equatable {
        case echoed(name: String, value: Int)
        case ponged
    }

    static func reduceInput(_ state: State, _ input: Input) -> Transition {
        switch input {
        case .set(let name, let value): .effect(.echo(name: name, value: value))
        case .ping: .effect(.pong)
        }
    }

    static func reduceIOResult(_ state: State, _ ioResult: IOResult) -> Transition {
        switch ioResult {
        case .echoed(let name, let value): .state(State(events: state.events + ["\(name)=\(value)"]))
        case .ponged: .state(State(events: state.events + ["pong"]))
        }
    }

    func runIOEffect(_ ioEffect: IOEffect) -> IOEffectJob<IOResult> {
        switch ioEffect {
        case .echo(let name, let value): .value { .echoed(name: name, value: value) }
        case .pong: .value { .ponged }
        }
    }
}

/// A child whose Input and IOResult are values, for `@ForwardValue`.
@StateMachine
struct Doubler: StateMachine {
    struct State: Equatable {
        var last = 0
    }

    typealias Input = Int
    typealias CancelID = Never

    enum IOEffect: Sendable, Hashable, CancelableByID {
        case double(Int)
    }

    typealias IOResult = Int

    static func reduceInput(_ state: State, _ input: Int) -> Transition {
        .effect(.double(input))
    }

    static func reduceIOResult(_ state: State, _ ioResult: Int) -> Transition {
        .state(State(last: ioResult))
    }

    func runIOEffect(_ ioEffect: IOEffect) -> IOEffectJob<IOResult> {
        switch ioEffect {
        case .double(let value): .value { value * 2 }
        }
    }
}

/// Every forward form, with labeled parent cases, so the generated code is compiled, not only string-compared.
@StateMachine
@ComposableStateMachine
struct ForwardForms: StateMachine {
    struct State: Equatable {
        @NestedState var pair = Pair.State()
        @NestedState var doubler = Doubler.State()
        @NestedState var search = SearchReducer.State()
    }

    enum Input: Sendable, Equatable {
        @Forward(Pair.Input.set)
        case setPair(name: String, value: Int)

        @Forward(Pair.Input.ping)
        case pingPair

        @ForwardValue(Doubler.Input.self)
        case double(value: Int)

        @Forward(SearchReducer.Action.self)
        case search(action: SearchReducer.Action)
    }

    typealias CancelID = Never
    typealias IOEffect = Never

    enum IOResult: Sendable, Equatable {
        // A single-case forward takes precedence over the whole-enum forward below it.
        @Forward(Pair.IOResult.echoed)
        case pairEchoed(name: String, value: Int)

        @Forward(Pair.IOResult.self)
        case pair(result: Pair.IOResult)

        @ForwardValue(Doubler.IOResult.self)
        case doubled(value: Int)

        @Forward(SearchReducer.Action.self)
        case search(action: SearchReducer.Action)
    }

    static func reduceInput(_ state: State, _ input: Input) -> Transition {
        .identity
    }

    static func reduceIOResult(_ state: State, _ ioResult: IOResult) -> Transition {
        .identity
    }
}

/// A parent that commands its child state machine: its own effect's result is forwarded into the child as an Input.
@StateMachine
@ComposableStateMachine
struct CommandingParent: StateMachine {
    struct State: Equatable {
        @NestedState var pair = Pair.State()
    }

    enum Input: Sendable, Equatable {
        case go
    }

    typealias CancelID = Never

    enum IOEffect: Sendable, Hashable, CancelableByID {
        case command
    }

    enum IOResult: Sendable, Equatable {
        /// This feature's own result, delivered into Pair as its `set` input.
        @Forward(Pair.Input.set)
        case commandPair(name: String, value: Int)

        @Forward(Pair.IOResult.self)
        case pair(Pair.IOResult)
    }

    static func reduceInput(_ state: State, _ input: Input) -> Transition {
        .effect(.command)
    }

    static func reduceIOResult(_ state: State, _ ioResult: IOResult) -> Transition {
        .identity
    }

    func runIOEffect(_ ioEffect: IOEffect) -> IOEffectJob<IOResult> {
        switch ioEffect {
        case .command: .value { .commandPair(name: "a", value: 1) }
        }
    }
}
