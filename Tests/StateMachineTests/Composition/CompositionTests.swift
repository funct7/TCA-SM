import ComposableArchitecture
import XCTest

@MainActor
final class CompositionTests: XCTestCase {

    func testForwardedInputRunsChildAndItsResultComesBackThroughParent() async {
        let store = TestStore(initialState: Parent.State()) { Parent() }

        await store.send(.input(.loadChild))
        await store.receive(.ioResult(.child(.loaded(42)))) { $0.child.value = 42 }
    }

    func testNestedStateMachineRunsTheChildsWholeBody() async {
        let store = TestStore(initialState: ProbeParent.State()) { ProbeParent() }

        await store.send(.input(.pingChild)) { $0.child.bodyRuns = 1 }
    }

    func testNestedStateMachinePropertyProvidesTheChild() async {
        let store = TestStore(initialState: InjectingParent.State()) { InjectingParent(childValue: 7) }

        await store.send(.input(.loadChild))
        await store.receive(.ioResult(.child(.loaded(7)))) { $0.child.value = 7 }
    }
}
