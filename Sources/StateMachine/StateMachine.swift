import Foundation
import ComposableArchitecture

public protocol StateMachine : Reducer
where Action == StateMachineEvent<Input, IOResult>, IOEffect.CancelID == CancelID {
    associatedtype Input : Sendable
    associatedtype IOEffect : Sendable & Hashable & CancelableByID
    associatedtype IOResult : Sendable
    associatedtype CancelID : Hashable & Sendable
    typealias IOResultStream = AsyncStream<IOResult>

    typealias Transition = StateMachineTransition<State, IOEffect, CancelID>

    static func reduceInput(_ state: State, _ input: Input) -> Transition
    static func reduceIOResult(_ state: State, _ ioResult: IOResult) -> Transition
    func runIOEffect(_ ioEffect: IOEffect) -> IOResultStream

    /// Runs the nested children for an event, before this state machine's own transition.
    ///
    /// `@ComposableStateMachine` generates it. A state machine without children has none.
    func reduceNested(into state: inout State, action: Action) -> Effect<Action>
}
