import ComposableArchitecture
import XCTest

@testable import StateMachine

/// A date dependency, read by its type.
private struct _StampDate: TestDependencyKey {
    static let testValue = _StampDate(date: .distantPast)
    let date: Date
}

/// Stamps the date of its dependencies, to check that a runtime prepares them.
@StateMachine
private struct _Stamper: StateMachine {
    @ObservableState
    struct State: Equatable {
        var stamped: Date?
    }

    enum Input: Sendable, Equatable {
        case stamp
    }

    typealias CancelID = Never

    enum IOEffect: Sendable, Hashable, CancelableByID {
        case now
    }

    enum IOResult: Sendable, Equatable {
        case stamped(Date)
    }

    @Dependency(_StampDate.self) var stampDate

    static func reduceInput(_ state: State, _ input: Input) -> Transition {
        switch input {
        case .stamp: .effect(.now)
        }
    }

    static func reduceIOResult(_ state: State, _ ioResult: IOResult) -> Transition {
        switch ioResult {
        case .stamped(let date): .state(State(stamped: date))
        }
    }

    func runIOEffect(_ ioEffect: IOEffect) -> IOEffectJob<IOResult> {
        let date = stampDate.date
        return switch ioEffect {
        case .now: .value { .stamped(date) }
        }
    }
}

@MainActor
final class RuntimeTests: XCTestCase {

    func testRuntimePreparesTheDependencies() async {
        let fixed = Date(timeIntervalSince1970: 1_000)
        let runtime = Runtimes.make(_Stamper(), initialState: _Stamper.State(), withDependencies: { $0[_StampDate.self] = _StampDate(date: fixed) })

        await runtime.send(.stamp).finish()

        XCTAssertEqual(runtime.state.stamped, fixed)
    }

    func testRuntimeIsMadeFromTheStateMachineAndAcceptsInputs() {
        let runtime: Runtime<Ticker> = Runtimes.make(Ticker(clock: TestClock()), initialState: Ticker.State())

        runtime.send(.restart("a"))

        XCTAssertEqual(runtime.state.restarts, 1)
    }

    func testRuntimeDeliversAnUndefinedTransitionToItsReporter() async {
        let reporter = ErrorCollector()
        let runtime = Runtimes.make(Ticker(clock: ImmediateClock()), initialState: Ticker.State(), errorReporter: reporter)

        await runtime.send(.impossible("x")).finish()

        XCTAssertEqual(reporter.errors.value, [
            StateMachineError(kind: .undefinedTransition, feature: "StateMachineTests.Ticker", state: "State", event: "input impossible"),
        ])
    }

    func testRuntimeDeliversADuplicateEffectToItsReporter() async {
        let reporter = ErrorCollector()
        let runtime = Runtimes.make(Ticker(clock: ImmediateClock()), initialState: Ticker.State(), errorReporter: reporter)

        await runtime.send(.startTwo("a", "a")).finish()

        XCTAssertEqual(reporter.errors.value, [
            StateMachineError(
                kind: .duplicateEffect(effect: "tick"),
                feature: "StateMachineTests.Ticker",
                state: "State",
                event: "input startTwo"
            ),
        ])
    }

    func testRuntimeDeliversANestedChildsErrorToItsReporter() async {
        let reporter = ErrorCollector()
        let runtime = Runtimes.make(Parent(), initialState: Parent.State(), errorReporter: reporter)

        await runtime.send(.childImpossible).finish()

        XCTAssertEqual(reporter.errors.value, [
            StateMachineError(kind: .undefinedTransition, feature: "StateMachineTests.Child", state: "State", event: "input impossible"),
        ])
    }
}
