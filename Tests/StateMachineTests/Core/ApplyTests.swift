import ComposableArchitecture
import XCTest

@testable import StateMachine

@MainActor
final class ApplyTests: XCTestCase {

    func testEffectResultComesBackAsIOResult() async {
        let clock = TestClock()
        let store = TestStore(initialState: Ticker.State()) { Ticker(clock: clock) }

        await store.send(.input(.start("a")))
        await clock.advance(by: .seconds(1))
        await store.receive(.ioResult(.fired("a"))) { $0.fired = ["a"] }
    }

    func testCancelRunsBeforeStartingAnEffectWithTheSameID() async {
        let clock = TestClock()
        let store = TestStore(initialState: Ticker.State()) { Ticker(clock: clock) }

        await store.send(.input(.start("a")))
        await clock.advance(by: .milliseconds(500))
        await store.send(.input(.restart("b"))) { $0.restarts = 1 }

        // "a" would have fired now; it was cancelled.
        await clock.advance(by: .milliseconds(500))
        // "b" fires one second after the restart.
        await clock.advance(by: .milliseconds(500))
        await store.receive(.ioResult(.fired("b"))) { $0.fired = ["b"] }
    }

    func testEffectsStartTogetherAndCancelSeparately() async {
        let clock = TestClock()
        let store = TestStore(initialState: Ticker.State()) { Ticker(clock: clock) }

        await store.send(.input(.startTickAndTock))
        await store.send(.input(.stopTick))
        await clock.advance(by: .seconds(2))
        await store.receive(.ioResult(.fired("tock"))) { $0.fired = ["tock"] }
    }

    func testCancelStopsEveryListedID() async {
        let clock = TestClock()
        let store = TestStore(initialState: Ticker.State()) { Ticker(clock: clock) }

        await store.send(.input(.startTickAndTock))
        await store.send(.input(.stopAll))
        await clock.advance(by: .seconds(2))
    }

    func testUndefinedChangesNothingAndRunsNothing() async {
        let clock = TestClock()
        let store = TestStore(initialState: Ticker.State(fired: ["a"], restarts: 1)) {
            RuntimeContextReducer(base: Ticker(clock: clock), errorReporter: ErrorCollector(), decorations: [])
        }

        await store.send(.input(.impossible("x")))
    }

    func testDuplicateEffectRunsOnce() async {
        let clock = TestClock()
        let store = TestStore(initialState: Ticker.State()) {
            RuntimeContextReducer(base: Ticker(clock: clock), errorReporter: ErrorCollector(), decorations: [])
        }

        await store.send(.input(.startTwo("a", "a")))
        await clock.advance(by: .seconds(1))
        await store.receive(.ioResult(.fired("a"))) { $0.fired = ["a"] }
    }
}
