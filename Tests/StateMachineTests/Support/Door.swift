import ComposableArchitecture
import StateMachine

/// A state machine with an enum state and a cancellable effect, for tests that need case names.
@StateMachine
struct Door: StateMachine {
    @ObservableState
    enum State: Equatable {
        case closed
        case open
        case locked
    }

    enum Input: Sendable, Equatable {
        case open
        case close
        case lock
        /// Starts the same echo twice: a duplicate effect.
        case knockTwice(String)
        /// Changes nothing.
        case ring(Int)
    }

    enum CancelID: Hashable, Sendable {
        case chime
    }

    enum IOEffect: Sendable, Hashable, CancelableByID {
        /// Runs until it is cancelled.
        case chime
        case echo(String)

        var cancelID: CancelID? {
            switch self {
            case .chime: .chime
            case .echo: nil
            }
        }
    }

    enum IOResult: Sendable, Equatable {
        case echoed(String)
    }

    static func reduceInput(_ state: State, _ input: Input) -> Transition {
        switch (state, input) {
        case (.closed, .open): .state(.open).effect(.chime)
        case (.open, .close): .cancel(.chime).state(.closed)
        case (.closed, .lock): .state(.locked)
        case (_, .knockTwice(let name)): .effect(.echo(name), .echo(name))
        case (_, .ring): .identity
        case (.open, .open), (.locked, .open), (.closed, .close), (.locked, .close), (.open, .lock), (.locked, .lock):
            .undefined
        }
    }

    static func reduceIOResult(_ state: State, _ ioResult: IOResult) -> Transition {
        .identity
    }

    func runIOEffect(_ ioEffect: IOEffect) -> IOEffectJob<IOResult> {
        switch ioEffect {
        case .chime: .run { try? await Task.sleep(for: .seconds(60 * 60)) }
        case .echo(let name): .value { .echoed(name) }
        }
    }
}
