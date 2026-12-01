import Foundation
import ComposableArchitecture

// MARK: - Runtime

public typealias Runtime<SM> = Store<SM.State, SM.Input> where SM : StateMachine

// MARK: - Runtimes

@MainActor
public enum Runtimes<SM> where SM : StateMachine { }

public extension Runtimes {
    
    /// Creates a runtime that accepts `SM.Input`.
    ///
    /// The closure may return the state machine itself or any reducer wrapping it,
    /// such as `Feature()._printChanges()`.
    ///
    /// Every state machine in the runtime, nested children included, reports its mistakes to `errorReporter`.
    static func make<R>(
        initialState: @autoclosure () -> SM.State,
        errorReporter: any StateMachineErrorReporter = RuntimeWarningErrorReporter(),
        @ReducerBuilder<SM.State, SM.Action> stateMachine: () -> R,
        withDependencies prepareDependencies: ((inout DependencyValues) -> Void)? = nil
    ) -> Runtime<SM>
    where R : Reducer, R.State == SM.State, R.Action == SM.Action
    {
        Store<SM.State, SM.Action>(
            initialState: initialState(),
            reducer: { ErrorReportingReducer(base: stateMachine(), reporter: errorReporter) },
            withDependencies: prepareDependencies
        )
        .scope(state: \.self, action: \.input)
    }
    
}
