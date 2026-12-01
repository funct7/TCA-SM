import ComposableArchitecture

/// A reducer that runs a child state machine on part of its parent state machine's state.
///
/// Parent actions are forwarded to the child with `toChildAction`. The child's IOResults come back
/// through `fromChildIOResult` as parent IOResults.
///
/// Usage, in the parent's `reduceNested` (which `@ComposableStateMachine` generates):
/// ```swift
/// func reduceNested(into state: inout State, action: Action) -> Effect<Action> {
///     CombineReducers {
///         NestedStateMachine<Self, PresetsFeature>(
///             state: \.presets,
///             toChildAction: { action in
///                 switch action {
///                 case .input(.presetsLoad): .input(.loadButtonTapped)
///                 case .ioResult(.presetsResult(let result)): .ioResult(result)
///                 default: nil
///                 }
///             },
///             fromChildIOResult: { result in .presetsResult(result) },
///             child: { PresetsFeature() }
///         )
///     }
///     ._reduce(into: &state, action: action)
/// }
/// ```
public struct NestedStateMachine<Parent : StateMachine, Child : StateMachine> : Reducer {
    public typealias State = Parent.State
    public typealias Action = Parent.Action

    private let _statePath: WritableKeyPath<Parent.State, Child.State>
    private let _toChildAction: (Parent.Action) -> Child.Action?
    private let _fromChildIOResult: @Sendable (Child.IOResult) -> Parent.IOResult
    private let _child: () -> Child

    /// Creates a nested state machine reducer.
    ///
    /// - Parameters:
    ///   - state: WritableKeyPath to the child's state within the parent's state.
    ///   - toChildAction: Maps parent actions to child actions. Returns `nil` for actions that aren't for the child.
    ///   - fromChildIOResult: Maps each of the child's IOResults to a parent IOResult.
    ///   - child: A closure that creates the child state machine.
    public init(
        state: WritableKeyPath<Parent.State, Child.State>,
        toChildAction: @escaping (Parent.Action) -> Child.Action?,
        fromChildIOResult: @escaping @Sendable (Child.IOResult) -> Parent.IOResult,
        child: @escaping () -> Child
    ) {
        self._statePath = state
        self._toChildAction = toChildAction
        self._fromChildIOResult = fromChildIOResult
        self._child = child
    }

    public func reduce(into state: inout Parent.State, action: Parent.Action) -> Effect<Parent.Action> {
        guard let childAction = _toChildAction(action) else {
            return .none
        }
        // Run the child's whole body (its own nested children, wrappers and reports) on the scoped state,
        // the same way TCA's Scope runs its child.
        let childEffect = _child()._reduce(into: &state[keyPath: _statePath], action: childAction)
        let fromChildIOResult = _fromChildIOResult

        // The child's effects send only its IOResults (see applyIOEffect); they come back as parent IOResults.
        return childEffect.map { childAction in
            switch childAction {
            case .ioResult(let ioResult):
                .ioResult(fromChildIOResult(ioResult))
            case .input:
                // Only a custom body can do this, e.g. with TCA's Scope on an Input case. TCA's public Effect API
                // cannot drop an action, so this stops with the fix in the message.
                fatalError("""
                    \(Child.featureName) sent \(Child.eventName(childAction)) from an effect, but a nested \
                    state machine's effects must send only IOResults. If its body composes a plain TCA reducer with \
                    Scope on an Input case, compose it with NestedReducer or @Forward(Reducer.Action.self) instead.
                    """)
            }
        }
    }
}
