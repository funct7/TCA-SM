import ComposableArchitecture
import StateMachine

/// A small feature for runtime tests: each effect fires once after a delay on the given clock.
@StateMachine
struct Ticker: StateMachine {
    @ObservableState
    struct State: Equatable {
        var fired: [String] = []
        var restarts = 0
    }

    enum Input: Sendable, Equatable {
        case start(String)
        /// Starts a tick for each name. The same name twice is a duplicate effect.
        case startTwo(String, String)
        case restart(String)
        case startTickAndTock
        case stopTick
        case stopAll
        case impossible(String)
    }

    enum CancelID: Hashable, Sendable {
        case tick
        case tock
    }

    enum IOEffect: Sendable, Hashable, CancelableByID {
        case tick(String)
        case tock(String)

        var cancelID: CancelID? {
            switch self {
            case .tick: .tick
            case .tock: .tock
            }
        }
    }

    enum IOResult: Sendable, Equatable {
        case fired(String)
    }

    let clock: any Clock<Duration>

    static func reduceInput(_ state: State, _ input: Input) -> Transition {
        switch input {
        case .start(let name):
            .effect(.tick(name))
        case .startTwo(let first, let second):
            .effect(.tick(first), .tick(second))
        case .restart(let name):
            .cancel(.tick).state(State(fired: state.fired, restarts: state.restarts + 1)).effect(.tick(name))
        case .startTickAndTock:
            .effect(.tick("tick"), .tock("tock"))
        case .stopTick:
            .cancel(.tick)
        case .stopAll:
            .cancel(.tick, .tock)
        case .impossible:
            .undefined
        }
    }

    static func reduceIOResult(_ state: State, _ ioResult: IOResult) -> Transition {
        switch ioResult {
        case .fired(let name):
            .state(State(fired: state.fired + [name], restarts: state.restarts))
        }
    }

    func runIOEffect(_ ioEffect: IOEffect) -> IOEffectJob<IOResult> {
        switch ioEffect {
        case .tick(let name): _fire(name, after: .seconds(1))
        case .tock(let name): _fire(name, after: .seconds(2))
        }
    }

    private func _fire(_ name: String, after duration: Duration) -> IOEffectJob<IOResult> {
        let clock = clock
        return .value {
            try? await clock.sleep(for: duration)
            return .fired(name)
        }
    }
}

extension StateMachineEvent : Equatable where Input : Equatable, IOResult : Equatable {
    public static func == (lhs: Self, rhs: Self) -> Bool {
        switch (lhs, rhs) {
        case let (.input(lhs), .input(rhs)): lhs == rhs
        case let (.ioResult(lhs), .ioResult(rhs)): lhs == rhs
        default: false
        }
    }
}
