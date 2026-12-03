import ComposableArchitecture
import XCTest

@testable import StateMachine

/// A state machine whose jobs record when they run, one of each kind.
@StateMachine
private struct _Recorder: StateMachine {
    struct State: Equatable { }

    enum Input: Sendable, Equatable {
        case start(IOEffect)
    }

    typealias CancelID = Never

    enum IOEffect: Sendable, Hashable, CancelableByID {
        case value(String)
        case stream([String])
        case run(String)
    }

    enum IOResult: Sendable, Equatable {
        case got(String)
    }

    let log: LockIsolated<[String]>

    static func reduceInput(_ state: State, _ input: Input) -> Transition {
        switch input {
        case .start(let effect): .effect(effect)
        }
    }

    static func reduceIOResult(_ state: State, _ ioResult: IOResult) -> Transition {
        .identity
    }

    func runIOEffect(_ ioEffect: IOEffect) -> IOEffectJob<IOResult> {
        let log = log
        return switch ioEffect {
        case .value(let text):
            .value {
                log.withValue { $0.append(text) }
                return .got(text)
            }
        case .stream(let texts):
            .stream { send in
                for text in texts {
                    log.withValue { $0.append(text) }
                    await send(.got(text))
                }
            }
        case .run(let text):
            .run { log.withValue { $0.append(text) } }
        }
    }
}

@MainActor
final class IOEffectJobTests: XCTestCase {

    func testDescribingAJobStartsNothing() async throws {
        let log = LockIsolated<[String]>([])

        // The effect is built, as `apply` builds it, but never run.
        _ = _Recorder(log: log).applyIOEffect(.run("started"))
        try await Task.sleep(for: .milliseconds(50))

        XCTAssertEqual(log.value, [])
    }

    func testAValueJobSendsItsResult() async {
        let store = TestStore(initialState: _Recorder.State()) { _Recorder(log: LockIsolated([])) }

        await store.send(.input(.start(.value("a"))))
        await store.receive(.ioResult(.got("a")))
    }

    func testAStreamJobSendsEachResult() async {
        let store = TestStore(initialState: _Recorder.State()) { _Recorder(log: LockIsolated([])) }

        await store.send(.input(.start(.stream(["a", "b"]))))
        await store.receive(.ioResult(.got("a")))
        await store.receive(.ioResult(.got("b")))
    }

    func testARunJobSendsNothing() async {
        let log = LockIsolated<[String]>([])
        let store = TestStore(initialState: _Recorder.State()) { _Recorder(log: log) }

        // An action sent back would fail this exhaustive store.
        await store.send(.input(.start(.run("a"))))
        await store.finish()

        XCTAssertEqual(log.value, ["a"])
    }
}
