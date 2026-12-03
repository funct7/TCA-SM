import Foundation
import ComposableArchitecture

public protocol StateMachine : Reducer
where Action == StateMachineEvent<Input, IOResult>, IOEffect.CancelID == CancelID {
    associatedtype Input : Sendable
    associatedtype IOEffect : Sendable & Hashable & CancelableByID
    associatedtype IOResult : Sendable
    associatedtype CancelID : Hashable & Sendable

    typealias Transition = StateMachineTransition<State, IOEffect, CancelID>

    static func reduceInput(_ state: State, _ input: Input) -> Transition
    static func reduceIOResult(_ state: State, _ ioResult: IOResult) -> Transition
    /// Describes the work of an effect. The runtime starts it later, in the effect's own task (see `IOEffectJob`).
    func runIOEffect(_ ioEffect: IOEffect) -> IOEffectJob<IOResult>
}
