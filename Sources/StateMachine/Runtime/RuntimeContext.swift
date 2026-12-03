import ComposableArchitecture

/// What the runtime that is reducing right now gives every state machine in it, nested children included.
enum RuntimeContext {
    @TaskLocal static var errorReporter: any StateMachineErrorReporter = RuntimeWarningErrorReporter()
    @TaskLocal static var decorations: [any StateMachineDecoration] = []
}

/// Binds a runtime's error reporter and decorations while its state machine reduces.
///
/// `Runtimes.make` installs it. A `Store` or `TestStore` built without it reports with `.runtimeWarning` and has
/// no decorations.
struct RuntimeContextReducer<Base : Reducer> : Reducer {
    let base: Base
    let errorReporter: any StateMachineErrorReporter
    let decorations: [any StateMachineDecoration]

    func reduce(into state: inout Base.State, action: Base.Action) -> Effect<Base.Action> {
        RuntimeContext.$errorReporter.withValue(errorReporter) {
            RuntimeContext.$decorations.withValue(decorations) {
                base._reduce(into: &state, action: action)
            }
        }
    }
}
