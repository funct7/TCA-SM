import Foundation
import ComposableArchitecture

public typealias Runtime<SM> = Store<SM.State, SM.Input> where SM : StateMachine

@MainActor
public enum Runtimes<SM> where SM : StateMachine { }

public extension Runtimes {
    
    /// Creates a runtime that accepts `SM.Input`.
    ///
    /// ```swift
    /// let runtime = Runtimes.make(Feature(), initialState: Feature.State())  // a Runtime<Feature>
    /// ```
    ///
    /// The state machine is built inside the prepared dependencies, after `withDependencies` has run.
    ///
    /// Every state machine in the runtime, nested children included, reports its mistakes to `errorReporter`, and
    /// gets the effects of the `decorations` whose `Base` is its type.
    static func make(
        _ stateMachine: @autoclosure () -> SM,
        initialState: @autoclosure () -> SM.State,
        errorReporter: any StateMachineErrorReporter = RuntimeWarningErrorReporter(),
        decorations: [any StateMachineDecoration] = [],
        withDependencies prepareDependencies: ((inout DependencyValues) -> Void)? = nil
    ) -> Runtime<SM> {
        Store<SM.State, SM.Action>(
            initialState: initialState(),
            reducer: {
                RuntimeContextReducer(base: stateMachine(), errorReporter: errorReporter, decorations: decorations)
            },
            withDependencies: prepareDependencies
        )
        .scope(state: \.self, action: \.input)
    }
    
}
