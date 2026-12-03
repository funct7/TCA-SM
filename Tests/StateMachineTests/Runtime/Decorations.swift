import ComposableArchitecture
import StateMachine

/// Writes one line of case names per transition, like a trace.
struct DoorTrace: StateMachineDecoration {
    enum DecorationEffect: Hashable, Sendable {
        case line(String)
    }

    let lines: LockIsolated<[String]>

    static func effects(for context: TransitionContext<Door>) -> Set<DecorationEffect> {
        let old = Door.stateName(context.oldState)
        let new = Door.stateName(context.newState)
        return [.line("\(old) \(Door.eventName(context.event)) → \(new)")]
    }

    func run(_ effect: DecorationEffect) async {
        switch effect {
        case .line(let line): lines.withValue { $0.append(line) }
        }
    }
}

/// Writes the same lines as DoorTrace after a while, and nothing if its effect was cancelled meanwhile.
struct SlowDoorTrace: StateMachineDecoration {
    let lines: LockIsolated<[String]>

    static func effects(for context: TransitionContext<Door>) -> Set<DoorTrace.DecorationEffect> {
        DoorTrace.effects(for: context)
    }

    func run(_ effect: DoorTrace.DecorationEffect) async {
        try? await Task.sleep(for: .milliseconds(100))
        guard !Task.isCancelled else { return }
        switch effect {
        case .line(let line): lines.withValue { $0.append(line) }
        }
    }
}

/// Records each ring's number, for the order of decoration effects.
struct RingLog: StateMachineDecoration {
    enum DecorationEffect: Hashable, Sendable {
        case rang(Int)
    }

    let rings: LockIsolated<[Int]>

    static func effects(for context: TransitionContext<Door>) -> Set<DecorationEffect> {
        switch context.event {
        case .input(.ring(let number)): [.rang(number)]
        case .input, .ioResult: []
        }
    }

    func run(_ effect: DecorationEffect) async {
        switch effect {
        case .rang(let number): rings.withValue { $0.append(number) }
        }
    }
}

/// A parent with a Door child, for decorations at each level.
@StateMachine
@ComposableStateMachine
struct DoorPanel: StateMachine {
    @ObservableState
    struct State: Equatable {
        @NestedState var door: Door.State = .closed
        var locks = 0
    }

    enum Input: Sendable, Equatable {
        @Forward(Door.Input.lock)
        case lockDoor
    }

    typealias CancelID = Never
    typealias IOEffect = Never

    enum IOResult: Sendable, Equatable {
        @Forward(Door.IOResult.self)
        case door(Door.IOResult)
    }

    static func reduceInput(_ state: State, _ input: Input) -> Transition {
        switch input {
        case .lockDoor: .state(State(door: state.door, locks: state.locks + 1))
        }
    }

    static func reduceIOResult(_ state: State, _ ioResult: IOResult) -> Transition {
        .identity
    }
}

/// Records what the parent's own transition sees of its child.
struct PanelTrace: StateMachineDecoration {
    enum DecorationEffect: Hashable, Sendable {
        case line(String)
    }

    let lines: LockIsolated<[String]>

    static func effects(for context: TransitionContext<DoorPanel>) -> Set<DecorationEffect> {
        let door = Door.stateName(context.oldState.door)
        return [.line("door \(door), locks \(context.oldState.locks) → \(context.newState.locks)")]
    }

    func run(_ effect: DecorationEffect) async {
        switch effect {
        case .line(let line): lines.withValue { $0.append(line) }
        }
    }
}
