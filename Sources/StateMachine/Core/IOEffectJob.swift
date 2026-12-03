import Foundation

/// The work of one `IOEffect`, as `runIOEffect` describes it.
///
/// Describing a job starts nothing. The runtime starts it when it runs the effect: in the effect's own task, after the
/// transition's cancels, and never while a transition is applied. Cancelling the effect cancels that task.
///
/// ```swift
/// func runIOEffect(_ ioEffect: IOEffect) -> IOEffectJob<IOResult> {
///     switch ioEffect {
///     case .fetch(let id):
///         .value { .fetched(await TaskResult { try await api.fetch(id) }) }
///     case .observe:
///         .stream { send in
///             for await event in events { await send(.received(event)) }
///         }
///     case .log(let message):
///         .run { await logger.log(message) }
///     }
/// }
/// ```
public struct IOEffectJob<IOResult : Sendable> : Sendable {
    let operation: @Sendable (Send) async -> Void

    /// Delivers a result to the state machine as an IOResult. Results sent after the effect is cancelled are dropped.
    public struct Send : Sendable {
        let deliver: @Sendable (IOResult) async -> Void

        public func callAsFunction(_ result: IOResult) async {
            await deliver(result)
        }
    }
}

public extension IOEffectJob {

    /// A job with one result: the closure returns it.
    static func value(_ operation: @escaping @Sendable () async -> IOResult) -> Self {
        Self(operation: { send in await send(await operation()) })
    }

    /// A job with any number of results: the closure sends each one. The job ends when the closure returns or the
    /// effect is cancelled.
    static func stream(_ operation: @escaping @Sendable (Send) async -> Void) -> Self {
        Self(operation: operation)
    }

    /// A job with no result: the closure does its work. To send results, use `stream(_:)`.
    static func run(_ operation: @escaping @Sendable () async -> Void) -> Self {
        Self(operation: { _ in await operation() })
    }

}
