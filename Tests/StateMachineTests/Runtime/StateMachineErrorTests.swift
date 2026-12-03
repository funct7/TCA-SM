import Foundation
import XCTest

@testable import StateMachine

final class StateMachineErrorTests: XCTestCase {

    func testUndefinedTransitionErrorNamesCasesOnly() {
        let errors = Ticker.errors(
            in: .undefined,
            state: Ticker.State(fired: ["private-payload"]),
            action: .input(.impossible("private-payload"))
        )

        XCTAssertEqual(errors, [
            StateMachineError(kind: .undefinedTransition, feature: "StateMachineTests.Ticker", state: "State", event: "input impossible"),
        ])
    }

    func testDuplicateEffectErrorNamesCasesOnly() {
        let errors = Ticker.errors(
            in: .effect(.tick("private-payload"), .tick("private-payload")),
            state: Ticker.State(),
            action: .input(.startTwo("private-payload", "private-payload"))
        )

        XCTAssertEqual(errors, [
            StateMachineError(
                kind: .duplicateEffect(effect: "tick"),
                feature: "StateMachineTests.Ticker",
                state: "State",
                event: "input startTwo"
            ),
        ])
    }

    func testATransitionWithoutMistakesHasNoErrors() {
        XCTAssertEqual(Ticker.errors(in: .effect(.tick("a")), state: Ticker.State(), action: .input(.start("a"))), [])
    }

    func testNSErrorKeepsTheKindAndCaseNames() {
        let error = StateMachineError(kind: .duplicateEffect(effect: "fetch"), feature: "App.Feature", state: "idle", event: "input refresh")
        let nsError = error as NSError

        XCTAssertEqual(nsError.domain, "StateMachine.StateMachineError")
        XCTAssertEqual(nsError.code, 2)
        XCTAssertEqual(nsError.localizedDescription, "Duplicate effect in App.Feature: state idle, input refresh, effect fetch")
        XCTAssertEqual(nsError.userInfo["feature"] as? String, "App.Feature")
        XCTAssertEqual(nsError.userInfo["state"] as? String, "idle")
        XCTAssertEqual(nsError.userInfo["event"] as? String, "input refresh")
        XCTAssertEqual(nsError.userInfo["effect"] as? String, "fetch")
    }
}
