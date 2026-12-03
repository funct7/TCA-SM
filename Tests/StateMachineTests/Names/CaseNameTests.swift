import ComposableArchitecture
import StateMachine
import XCTest

final class CaseNameTests: XCTestCase {
    private enum _Event {
        case plain
        case payload(String)
        case pair(String, Int)
    }

    private enum _Described: CustomStringConvertible {
        case plain
        var description: String { "custom" }
    }

    private struct _Value {
        let secret: String
    }

    func testCaseNameOmitsAssociatedValues() {
        XCTAssertEqual(StateMachineNames.caseName(of: _Event.plain), "plain")
        XCTAssertEqual(StateMachineNames.caseName(of: _Event.payload("private-payload")), "payload")
        XCTAssertEqual(StateMachineNames.caseName(of: _Event.pair("private-payload", 1)), "pair")
    }

    func testCaseNameFallsBackToTypeName() {
        XCTAssertEqual(StateMachineNames.caseName(of: _Described.plain), "_Described")
        XCTAssertEqual(StateMachineNames.caseName(of: _Value(secret: "private-payload")), "_Value")
    }

    func testStateMachineNamesItsStatesEventsEffectsAndCancelIDs() {
        XCTAssertEqual(Door.stateName(.open), "open")
        XCTAssertEqual(Ticker.stateName(Ticker.State()), "State")
        XCTAssertEqual(Door.eventName(.input(.knockTwice("private-payload"))), "input knockTwice")
        XCTAssertEqual(Door.eventName(.ioResult(.echoed("private-payload"))), "ioResult echoed")
        XCTAssertEqual(Door.effectName(.echo("private-payload")), "echo")
        XCTAssertEqual(Door.cancelIDName(.chime), "chime")
    }
}
