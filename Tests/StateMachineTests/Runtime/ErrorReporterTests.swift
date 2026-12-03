import ComposableArchitecture
import XCTest

@testable import StateMachine

final class ErrorReporterTests: XCTestCase {
    private let _error = StateMachineError(kind: .undefinedTransition, feature: "App.Feature", state: "idle", event: "input refresh")

    func testRuntimeWarningReportsTheDescriptionAsAnIssue() async {
        let issues = IssueCollector()

        await withIssueReporters([issues]) {
            await RuntimeWarningErrorReporter().report(_error)
        }

        XCTAssertEqual(issues.messages.value, ["Undefined transition in App.Feature: state idle, input refresh"])
    }

    func testCombinedReportsToEachReporter() async {
        let first = ErrorCollector()
        let second = ErrorCollector()

        await CombinedErrorReporter([first, second]).report(_error)

        XCTAssertEqual(first.errors.value, [_error])
        XCTAssertEqual(second.errors.value, [_error])
    }
}
