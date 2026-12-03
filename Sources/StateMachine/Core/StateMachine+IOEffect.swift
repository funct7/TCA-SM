import ComposableArchitecture

public extension StateMachine where IOEffect == Never {
    
    func runIOEffect(_ ioEffect: Never) -> IOEffectJob<IOResult> { }

}

extension StateMachine {
    
    /// The effect that runs the job `runIOEffect` describes. Building it starts nothing: the job starts when TCA runs
    /// the effect, after the transition's cancels. Every result comes back as an action.
    func applyIOEffect(_ ioEffect: IOEffect) -> Effect<Action> {
        let job = runIOEffect(ioEffect)
        return .run { send in
            guard !Task.isCancelled else { return }
            await job.operation(IOEffectJob.Send(deliver: { result in await send(.ioResult(result)) }))
        }
    }
    
    /// Runs the effect, cancellable by its ``CancelableByID/cancelID`` when it has one.
    func cancellableIOEffect(_ ioEffect: IOEffect) -> Effect<Action> {
        let effect = applyIOEffect(ioEffect)
        return ioEffect.cancelID.map { effect.cancellable(id: $0) } ?? effect
    }
    
}
