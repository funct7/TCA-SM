import ComposableArchitecture
import StateMachine

/// Collects reported errors instead of reporting them.
struct ErrorCollector: StateMachineErrorReporter {
    let errors = LockIsolated<[StateMachineError]>([])

    func report(_ error: StateMachineError) async {
        errors.withValue { $0.append(error) }
    }
}
