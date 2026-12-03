import ComposableArchitecture

/// Receives the mistakes state machines make at runtime, such as an `undefined` transition.
///
/// Pass one to `Runtimes.make(_:initialState:errorReporter:decorations:withDependencies:)`. Every state machine
/// in that runtime, nested children included, reports to it. Without one, a runtime uses `.runtimeWarning`.
///
/// ```swift
/// struct CrashlyticsErrorReporter: StateMachineErrorReporter {
///     func report(_ error: StateMachineError) async {
///         Crashlytics.crashlytics().record(error: error)
///     }
/// }
///
/// Runtimes.make(
///     Feature(),
///     initialState: Feature.State(),
///     errorReporter: .combined(.runtimeWarning, CrashlyticsErrorReporter())
/// )
/// ```
public protocol StateMachineErrorReporter : Sendable {
    func report(_ error: StateMachineError) async
}

/// Reports with `reportIssue`: a purple runtime warning in Xcode, a failure in tests, and a fault-level log otherwise.
public struct RuntimeWarningErrorReporter : StateMachineErrorReporter {
    public init() { }

    public func report(_ error: StateMachineError) async {
        reportIssue(error.description)
    }
}

/// Reports to each of its reporters in order.
public struct CombinedErrorReporter : StateMachineErrorReporter {
    private let _reporters: [any StateMachineErrorReporter]

    public init(_ reporters: [any StateMachineErrorReporter]) {
        self._reporters = reporters
    }

    public func report(_ error: StateMachineError) async {
        for reporter in _reporters {
            await reporter.report(error)
        }
    }
}

public extension StateMachineErrorReporter where Self == RuntimeWarningErrorReporter {
    static var runtimeWarning: Self { RuntimeWarningErrorReporter() }
}

public extension StateMachineErrorReporter where Self == CombinedErrorReporter {
    static func combined(_ reporters: any StateMachineErrorReporter...) -> Self {
        CombinedErrorReporter(reporters)
    }
}
