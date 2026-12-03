/// Generates the Action typealias for StateMachine types.
///
/// This macro generates:
/// ```swift
/// typealias Action = StateMachineEvent<Input, IOResult>
/// ```
///
/// Example:
/// ```swift
/// @StateMachine
/// struct MyFeature: StateMachine {
///     struct State { ... }
///     enum Input { ... }
///     enum IOResult { ... }
///     // No need for: typealias Action = StateMachineEvent<Input, IOResult>
/// }
/// ```
@attached(member, names: named(Action))
public macro StateMachine() = #externalMacro(
    module: "StateMachineMacros",
    type: "StateMachineMacro"
)
