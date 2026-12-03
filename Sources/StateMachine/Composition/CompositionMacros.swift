/// Enables state machine composition by generating `body` with `NestedStateMachine` reducers.
///
/// Use this macro on features that compose child state machines. It reads:
/// - `@NestedState` markers on State properties to discover child state paths
/// - `@NestedStateMachine` markers on parent properties that provide child instances
/// - `@Forward` markers on Input/IOResult enum cases to discover action mappings
///
/// Example:
/// ```swift
/// @ComposableStateMachine
/// struct ParentFeature: StateMachine {
///     struct State {
///         @NestedState var counter: CounterFeature.State
///     }
///     enum Input {
///         @Forward(CounterFeature.Input.incrementTapped)
///         case counterIncrement
///     }
///     // ...
/// }
/// ```
@attached(member, names: named(body))
public macro ComposableStateMachine() = #externalMacro(
    module: "StateMachineMacros",
    type: "ComposableStateMachineMacro"
)

/// Marks a State property as containing a nested feature's state.
///
/// The `@ComposableStateMachine` macro reads this to discover child state paths.
///
/// Example:
/// ```swift
/// struct State {
///     @NestedState var counter: CounterFeature.State
///     @NestedState var presets: PresetsFeature.State
/// }
/// ```
@attached(peer)
public macro NestedState() = #externalMacro(
    module: "StateMachineMacros",
    type: "NestedStateMacro"
)

/// Marks the parent property that provides a nested child state machine.
///
/// It pairs with the `@NestedState` property of the same name, and `@ComposableStateMachine` runs the child
/// it returns. Use it when the child needs the parent's services. A child without one is created with `Child()`.
///
/// Example:
/// ```swift
/// struct State {
///     @NestedState var orderDetail = OrderDetailFeature.State()
/// }
///
/// let deliveryService: DeliveryService
///
/// @NestedStateMachine
/// var orderDetail: OrderDetailFeature { OrderDetailFeature(service: deliveryService) }
/// ```
@attached(peer)
public macro NestedStateMachine() = #externalMacro(
    module: "StateMachineMacros",
    type: "NestedStateMachineMacro"
)

/// Marks an Input or IOResult case as forwarding to a child feature's action.
///
/// The `@ComposableStateMachine` macro reads this to generate action mappings.
///
/// Example:
/// ```swift
/// enum Input {
///     @Forward(CounterFeature.Input.self)
///     case counter(CounterFeature.Input)
///
///     @Forward(CounterFeature.Input.incrementTapped)
///     case counterIncrement
///
///     @Forward(CounterFeature.Input.setValue)
///     case counterSetValue(Int)  // associated values are forwarded
/// }
///
/// enum IOResult {
///     @Forward(PresetsFeature.IOResult.self)
///     case presetsResult(PresetsFeature.IOResult)
///
///     @Forward(PresetsFeature.IOResult.loaded)
///     case presetsLoaded([Preset])
/// }
/// ```
@attached(peer)
public macro Forward<T>(_ target: T) = #externalMacro(
    module: "StateMachineMacros",
    type: "ForwardMacro"
)

/// Marks an Input or IOResult case as forwarding its associated value as the child's entire value.
///
/// Use this when the child feature's `Input` or `IOResult` is a value type rather than an enum case.
///
/// Example:
/// ```swift
/// enum Input {
///     @ForwardValue(NumberFactLoader.Input.self)
///     case load(Int)
/// }
///
/// enum IOResult {
///     @ForwardValue(NumberFactLoader.IOResult.self)
///     case loaded(String)
/// }
/// ```
@attached(peer)
public macro ForwardValue<T>(_ target: T.Type) = #externalMacro(
    module: "StateMachineMacros",
    type: "ForwardValueMacro"
)
