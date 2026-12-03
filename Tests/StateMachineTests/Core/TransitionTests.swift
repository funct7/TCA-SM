import ComposableArchitecture
import XCTest

@testable import StateMachine

final class TransitionTests: XCTestCase {
    private typealias _Transition = Ticker.Transition
    private typealias _Changes = _Transition.Changes

    private let _state = Ticker.State(fired: ["a"], restarts: 1)

    func testIdentityHasNoChanges() {
        XCTAssertEqual(_Transition.identity, .defined(_Changes()))
    }

    func testUndefinedIsNotIdentity() {
        XCTAssertNotEqual(_Transition.undefined, .identity)
    }

    func testEachPartFillsItsField() {
        XCTAssertEqual(_Transition.cancel(.tick), .defined(_Changes(cancelIDs: [.tick])))
        XCTAssertEqual(_Transition.state(_state), .defined(_Changes(nextState: _state)))
        XCTAssertEqual(_Transition.effect(.tick("a")), .defined(_Changes(effects: [.tick("a")])))
    }

    func testFullChain() {
        let transition: _Transition = .cancel(.tick, .tock).state(_state).effect(.tick("a"), .tock("b"))
        XCTAssertEqual(transition, .defined(_Changes(
            cancelIDs: [.tick, .tock],
            nextState: _state,
            effects: [.tick("a"), .tock("b")]
        )))
    }

    func testPartialChains() {
        XCTAssertEqual(_Transition.cancel(.tick).state(_state), .defined(_Changes(cancelIDs: [.tick], nextState: _state)))
        XCTAssertEqual(_Transition.cancel(.tick).effect(.tick("a")), .defined(_Changes(cancelIDs: [.tick], effects: [.tick("a")])))
        XCTAssertEqual(_Transition.state(_state).effect(.tick("a")), .defined(_Changes(nextState: _state, effects: [.tick("a")])))
    }

    func testNilCancelIDsAreSkipped() {
        XCTAssertEqual(_Transition.cancel(nil), .identity)
        XCTAssertEqual(_Transition.cancel(.tick, nil), .cancel(.tick))
        XCTAssertEqual(_Transition.cancel(nil).state(_state), .state(_state))
    }

    func testDuplicateEffectIsKeptOnceAndRecorded() {
        let transition: _Transition = .effect(.tick("a"), .tock("b"), .tick("a"))

        XCTAssertEqual(transition, .defined(_Changes(effects: [.tick("a"), .tock("b")], duplicateEffects: [.tick("a")])))
    }

    func testDuplicateEffectIsRecordedAfterCancelAndState() {
        XCTAssertEqual(
            _Transition.cancel(.tick).effect(.tock("b"), .tock("b")),
            .defined(_Changes(cancelIDs: [.tick], effects: [.tock("b")], duplicateEffects: [.tock("b")]))
        )
        XCTAssertEqual(
            _Transition.state(_state).effect(.tock("b"), .tock("b")),
            .defined(_Changes(nextState: _state, effects: [.tock("b")], duplicateEffects: [.tock("b")]))
        )
        XCTAssertEqual(
            _Transition.cancel(.tick).state(_state).effect(.tock("b"), .tock("b")),
            .defined(_Changes(cancelIDs: [.tick], nextState: _state, effects: [.tock("b")], duplicateEffects: [.tock("b")]))
        )
    }

    func testATransitionWithADuplicateIsNotEqualToOneWithout() {
        XCTAssertNotEqual(_Transition.effect(.tick("a"), .tick("a")), .effect(.tick("a")))
    }
    
    func testEffectListMatchesVariadicEverywhere() {
        let effects: [Ticker.IOEffect] = [.tick("a"), .tock("b")]

        XCTAssertEqual(_Transition.effect(effects), .effect(.tick("a"), .tock("b")))
        XCTAssertEqual(_Transition.cancel(.tick).effect(effects), .cancel(.tick).effect(.tick("a"), .tock("b")))
        XCTAssertEqual(_Transition.state(_state).effect(effects), .state(_state).effect(.tick("a"), .tock("b")))
        XCTAssertEqual(
            _Transition.cancel(.tick).state(_state).effect(effects),
            .cancel(.tick).state(_state).effect(.tick("a"), .tock("b"))
        )
    }

    func testEmptyEffectListAddsNoEffects() {
        let none: [Ticker.IOEffect] = []

        XCTAssertEqual(_Transition.effect(none), .identity)
        XCTAssertEqual(_Transition.cancel(.tick).effect(none), .cancel(.tick))
        XCTAssertEqual(_Transition.state(_state).effect(none), .state(_state))
        XCTAssertEqual(_Transition.cancel(.tick).state(_state).effect(none), .cancel(.tick).state(_state))
    }

    func testDuplicateInEffectListIsKeptOnceAndRecorded() {
        let effects: [Ticker.IOEffect] = [.tick("a"), .tock("b"), .tick("a")]

        XCTAssertEqual(
            _Transition.effect(effects),
            .defined(_Changes(effects: [.tick("a"), .tock("b")], duplicateEffects: [.tick("a")]))
        )
        XCTAssertEqual(
            _Transition.cancel(.tick).state(_state).effect(effects),
            .defined(_Changes(
                cancelIDs: [.tick],
                nextState: _state,
                effects: [.tick("a"), .tock("b")],
                duplicateEffects: [.tick("a")]
            ))
        )
    }

    func testOrderWithinAPartDoesNotMatter() {
        XCTAssertEqual(_Transition.effect(.tick("a"), .tock("b")), .effect(.tock("b"), .tick("a")))
        XCTAssertEqual(_Transition.cancel(.tick, .tock), .cancel(.tock, .tick))
    }
}
