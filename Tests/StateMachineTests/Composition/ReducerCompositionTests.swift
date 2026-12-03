import ComposableArchitecture
import StateMachine
import XCTest

@MainActor
final class ReducerCompositionTests: XCTestCase {

    func testActionsSentIntoTheChildAreParentInputs() async {
        let store = TestStore(initialState: MapScreen.State()) { MapScreen() }

        await store.send(.input(.map(.zoom(3)))) { $0.map.zoom = 3 }
        await store.send(.input(.map(.inside(.updatePois(["a", "b"]))))) { $0.map.pois = ["a", "b"] }
        await store.send(.input(.map(.delegate(.poiTapped("a"))))) { $0.selectedPOI = "a" }
    }

    func testActionsTheChildsEffectsSendAreParentIOResultsAndReachTheChild() async {
        let store = TestStore(initialState: SearchScreen.State()) { SearchScreen() }

        await store.send(.input(.search(.search("q")))) { $0.search.query = "q" }
        await store.receive(.ioResult(.search(.loaded(["q1", "q2"])))) { $0.search.results = ["q1", "q2"] }
        await store.receive(.ioResult(.search(.delegate(.found(2))))) { $0.foundCount = 2 }
    }

    func testComposableStateMachineGeneratesTheNestedReducer() async {
        let store = TestStore(initialState: ComposedSearchScreen.State()) { ComposedSearchScreen() }

        await store.send(.input(.search(.search("q")))) { $0.search.query = "q" }
        await store.receive(.ioResult(.search(.loaded(["q1", "q2"])))) { $0.search.results = ["q1", "q2"] }
        await store.receive(.ioResult(.search(.delegate(.found(2))))) { $0.foundCount = 2 }
    }

    func testAViewScopedToTheChildSendsParentInputs() {
        let runtime = Runtimes.make(MapScreen(), initialState: MapScreen.State())
        let map = runtime.scope(state: \.map, action: \.map)

        map.send(.zoom(5))
        map.send(.delegate(.poiTapped("b")))

        XCTAssertEqual(runtime.state.map.zoom, 5)
        XCTAssertEqual(runtime.state.selectedPOI, "b")
    }
}
