import ComposableArchitecture
import XCTest

@testable import StateMachine

@MainActor
final class DecorationTests: XCTestCase {

    func testADecorationsEffectsArePureAndTestableOnTheirOwn() throws {
        guard case .defined(let changes) = Door.reduce(.closed, .input(.lock)) else {
            return XCTFail("Locking a closed door is defined")
        }
        let context = TransitionContext<Door>(oldState: .closed, event: .input(.lock), changes: changes)

        XCTAssertEqual(DoorTrace.effects(for: context), [.line("closed input lock → locked")])
    }

    func testTheNewStateIsTheOldStateWhenTheTransitionKeepsIt() throws {
        guard case .defined(let changes) = Door.reduce(.closed, .input(.ring(1))) else {
            return XCTFail("Ringing is defined")
        }
        let context = TransitionContext<Door>(oldState: .closed, event: .input(.ring(1)), changes: changes)

        XCTAssertEqual(context.newState, .closed)
    }

    func testARuntimesDecorationsRunForEachTransition() async {
        let lines = LockIsolated<[String]>([])
        let runtime: Runtime<Door> = Runtimes.make(
            Door(),
            initialState: .closed,
            decorations: [DoorTrace(lines: lines)]
        )

        await runtime.send(.lock).finish()

        XCTAssertEqual(runtime.state, .locked)
        XCTAssertEqual(lines.value, ["closed input lock → locked"])
    }

    func testAnUndefinedTransitionGetsNoDecorationEffects() async {
        let lines = LockIsolated<[String]>([])
        let runtime = Runtimes.make(
            Door(),
            initialState: .locked,
            errorReporter: ErrorCollector(),
            decorations: [DoorTrace(lines: lines)]
        )

        await runtime.send(.open).finish()

        XCTAssertEqual(lines.value, [])
    }

    func testDecorationEffectsSendNothingBack() async {
        let lines = LockIsolated<[String]>([])
        let store = TestStore(initialState: Door.State.closed) {
            RuntimeContextReducer(base: Door(), errorReporter: ErrorCollector(), decorations: [DoorTrace(lines: lines)])
        }

        // An action sent back by a decoration would fail this exhaustive store.
        await store.send(.input(.lock)) { $0 = .locked }
        await store.finish()

        XCTAssertEqual(lines.value, ["closed input lock → locked"])
    }

    func testTheBaseCancelsDoNotStopDecorationEffects() async {
        let lines = LockIsolated<[String]>([])
        let store = TestStore(initialState: Door.State.closed) {
            RuntimeContextReducer(base: Door(), errorReporter: ErrorCollector(), decorations: [SlowDoorTrace(lines: lines)])
        }

        // The open's decoration effect is still waiting when the close cancels the chime. It would be cancelled too,
        // and write nothing, if decoration effects shared the chime's cancel ID.
        await store.send(.input(.open)) { $0 = .open }
        await store.send(.input(.close)) { $0 = .closed }
        await store.finish()

        // Decoration effects of different events start in no guaranteed order.
        XCTAssertEqual(Set(lines.value), ["closed input open → open", "open input close → closed"])
    }

    func testEachStateMachineGetsTheDecorationsForItsType() async {
        let doorLines = LockIsolated<[String]>([])
        let panelLines = LockIsolated<[String]>([])
        let runtime = Runtimes.make(
            DoorPanel(),
            initialState: DoorPanel.State(),
            decorations: [DoorTrace(lines: doorLines), PanelTrace(lines: panelLines)]
        )

        await runtime.send(.lockDoor).finish()

        XCTAssertEqual(runtime.state, DoorPanel.State(door: .locked, locks: 1))
        // The nested child's own transition.
        XCTAssertEqual(doorLines.value, ["closed input lock → locked"])
        // The parent's own transition sees the door its child already locked.
        XCTAssertEqual(panelLines.value, ["door locked, locks 0 → 1"])
    }

    func testSeveralDecorationsOfOneStateMachineAllRun() async {
        let lines = LockIsolated<[String]>([])
        let rings = LockIsolated<[Int]>([])
        let runtime = Runtimes.make(
            Door(),
            initialState: .closed,
            decorations: [DoorTrace(lines: lines), RingLog(rings: rings)]
        )

        await runtime.send(.ring(7)).finish()

        XCTAssertEqual(lines.value, ["closed input ring → closed"])
        XCTAssertEqual(rings.value, [7])
    }

    func testEveryDecorationEffectOfABurstRunsOnce() async {
        let rings = LockIsolated<[Int]>([])
        let runtime = Runtimes.make(Door(), initialState: .closed, decorations: [RingLog(rings: rings)])

        // All sent in one main-actor turn. Their decoration effects may start in any order, so only the set is
        // checked; an ordered effect runner is planned.
        let tasks = (0..<1_000).map { runtime.send(.ring($0)) }
        for task in tasks {
            await task.finish()
        }

        XCTAssertEqual(rings.value.count, 1_000)
        XCTAssertEqual(Set(rings.value), Set(0..<1_000))
    }
}
