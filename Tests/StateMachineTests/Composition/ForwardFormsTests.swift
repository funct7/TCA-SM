import ComposableArchitecture
import XCTest

/// Runs each forward form of `ForwardForms` through the generated `body`.
@MainActor
final class ForwardFormsTests: XCTestCase {

    func testSingleCaseForwardsWithLabeledValues() async {
        let store = TestStore(initialState: ForwardForms.State()) { ForwardForms() }

        await store.send(.input(.setPair(name: "a", value: 1)))
        await store.receive(.ioResult(.pairEchoed(name: "a", value: 1))) { $0.pair.events = ["a=1"] }
    }

    func testWholeEnumForwardWithALabelCatchesTheRest() async {
        let store = TestStore(initialState: ForwardForms.State()) { ForwardForms() }

        await store.send(.input(.pingPair))
        await store.receive(.ioResult(.pair(result: .ponged))) { $0.pair.events = ["pong"] }
    }

    func testValueForwardsWithLabels() async {
        let store = TestStore(initialState: ForwardForms.State()) { ForwardForms() }

        await store.send(.input(.double(value: 3)))
        await store.receive(.ioResult(.doubled(value: 6))) { $0.doubler.last = 6 }
    }

    func testPlainReducerForwardsWithLabels() async {
        let store = TestStore(initialState: ForwardForms.State()) { ForwardForms() }

        await store.send(.input(.search(action: .search("q")))) { $0.search.query = "q" }
        await store.receive(.ioResult(.search(action: .loaded(["q1", "q2"])))) { $0.search.results = ["q1", "q2"] }
        await store.receive(.ioResult(.search(action: .delegate(.found(2)))))
    }

    func testParentIOResultForwardedToChildInput() async {
        let store = TestStore(initialState: CommandingParent.State()) { CommandingParent() }

        await store.send(.input(.go))
        // The parent's result goes into Pair as its `set` input; Pair's own result comes back through the parent.
        await store.receive(.ioResult(.commandPair(name: "a", value: 1)))
        await store.receive(.ioResult(.pair(.echoed(name: "a", value: 1)))) { $0.pair.events = ["a=1"] }
    }
}
