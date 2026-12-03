import Foundation

/// The result of a reducer: either `undefined`, or the changes to apply.
///
/// Changes are applied in a fixed order: the cancel IDs are cancelled first, then the state is replaced,
/// then all effects are started together. Transitions are written in the same order:
///
/// ```swift
/// .identity
/// .undefined
/// .cancel(.timer)
/// .cancel(.timer).state(next)
/// .cancel(.timer).state(next).effect(.fetch(id), .toast(message))
/// .state(next).effect(.fetch(id))
/// .effect(.fetch(id))
/// .state(next).effect(effects) // an [IOEffect] whose size depends on the state
/// ```
///
/// Writing the parts in another order, or one part twice, is a compile error.
public enum StateMachineTransition<State, IOEffect : Hashable, CancelID : Hashable> {
    /// A state/event combination that should not happen. Applied like `identity`.
    case undefined
    case defined(Changes)

    public struct Changes {
        /// Cancelled first.
        public let cancelIDs: Set<CancelID>
        /// Then replaces the state. `nil` keeps the state.
        public let nextState: State?
        /// Then started together.
        public let effects: Set<IOEffect>
        /// Effects listed more than once in one `.effect(…)`, variadic or array. Each still starts once; the runtime reports them.
        public let duplicateEffects: Set<IOEffect>

        init(
            cancelIDs: Set<CancelID> = [],
            nextState: State? = nil,
            effects: Set<IOEffect> = [],
            duplicateEffects: Set<IOEffect> = []
        ) {
            self.cancelIDs = cancelIDs
            self.nextState = nextState
            self.effects = effects
            self.duplicateEffects = duplicateEffects
        }
    }

    /// A transition with cancel IDs, which can continue with `state(_:)` or `effect(_:_:)`.
    public struct WithCancels {
        let cancelIDs: Set<CancelID>
    }

    /// A transition with cancel IDs and a next state, which can continue with `effect(_:_:)`.
    public struct WithState {
        let cancelIDs: Set<CancelID>
        let nextState: State
    }
}

private typealias _Transition = StateMachineTransition

extension StateMachineTransition.Changes : Equatable where State : Equatable { }
extension StateMachineTransition : Equatable where State : Equatable { }

extension StateMachineTransition.Changes : Sendable where State : Sendable, IOEffect : Sendable, CancelID : Sendable { }
extension StateMachineTransition : Sendable where State : Sendable, IOEffect : Sendable, CancelID : Sendable { }

public extension StateMachineTransition {

    static var identity: Self { .defined(Changes()) }

    /// Cancels the given IDs. `nil` IDs are skipped, so a conditional cancel stays one expression.
    static func cancel(_ first: CancelID?, _ rest: CancelID?...) -> Self {
        .defined(Changes(cancelIDs: Self._cancelIDs(first, rest)))
    }

    static func cancel(_ first: CancelID?, _ rest: CancelID?...) -> WithCancels {
        WithCancels(cancelIDs: Self._cancelIDs(first, rest))
    }

    static func state(_ nextState: State) -> Self {
        .defined(Changes(nextState: nextState))
    }

    static func state(_ nextState: State) -> WithState {
        WithState(cancelIDs: [], nextState: nextState)
    }

    /// Starts the given effects together.
    static func effect(_ first: IOEffect, _ rest: IOEffect...) -> Self {
        let listed = Self._effects([first] + rest)
        return .defined(Changes(effects: listed.effects, duplicateEffects: listed.duplicates))
    }

    /// Starts the given effects together, for a list built at runtime.
    /// An empty list adds no effects: `.effect([])` is `.identity`.
    static func effect(_ effects: [IOEffect]) -> Self {
        let listed = Self._effects(effects)
        return .defined(Changes(effects: listed.effects, duplicateEffects: listed.duplicates))
    }

}

public extension StateMachineTransition.WithCancels {

    func state(_ nextState: State) -> StateMachineTransition {
        .defined(_Transition.Changes(cancelIDs: cancelIDs, nextState: nextState))
    }

    func state(_ nextState: State) -> StateMachineTransition.WithState {
        _Transition.WithState(cancelIDs: cancelIDs, nextState: nextState)
    }

    func effect(_ first: IOEffect, _ rest: IOEffect...) -> StateMachineTransition {
        effect([first] + rest)
    }

    /// An empty list adds no effects: `.cancel(id).effect([])` is `.cancel(id)`.
    func effect(_ effects: [IOEffect]) -> StateMachineTransition {
        let listed = StateMachineTransition._effects(effects)
        return .defined(_Transition.Changes(cancelIDs: cancelIDs, effects: listed.effects, duplicateEffects: listed.duplicates))
    }

}

public extension StateMachineTransition.WithState {

    func effect(_ first: IOEffect, _ rest: IOEffect...) -> StateMachineTransition {
        effect([first] + rest)
    }

    /// An empty list adds no effects: `.state(next).effect([])` is `.state(next)`.
    func effect(_ effects: [IOEffect]) -> StateMachineTransition {
        let listed = StateMachineTransition._effects(effects)
        return .defined(_Transition.Changes(
            cancelIDs: cancelIDs,
            nextState: nextState,
            effects: listed.effects,
            duplicateEffects: listed.duplicates
        ))
    }

}

// A finished transition cannot be extended. These turn a wrong order into a compile error with a reason.
public extension StateMachineTransition {

    @available(*, unavailable, message: "write .cancel(...) first: cancels run before the state change and effects")
    func cancel(_ first: CancelID?, _ rest: CancelID?...) -> Self { fatalError() }

    @available(*, unavailable, message: "write .state(...) before .effect(...), and only once")
    func state(_ nextState: State) -> Self { fatalError() }

    @available(*, unavailable, message: "list all effects in one .effect(...)")
    func effect(_ first: IOEffect, _ rest: IOEffect...) -> Self { fatalError() }

    @available(*, unavailable, message: "list all effects in one .effect(...)")
    func effect(_ effects: [IOEffect]) -> Self { fatalError() }

}

private extension StateMachineTransition {

    static func _cancelIDs(_ first: CancelID?, _ rest: [CancelID?]) -> Set<CancelID> {
        Set(([first] + rest).compactMap { $0 })
    }

    /// Collects the listed effects, and separately the ones listed more than once: listing an effect twice is a bug.
    static func _effects(_ effects: [IOEffect]) -> (effects: Set<IOEffect>, duplicates: Set<IOEffect>) {
        effects.reduce(into: (effects: Set<IOEffect>(), duplicates: Set<IOEffect>())) { listed, effect in
            let isNew = listed.effects.insert(effect).inserted
            if !isNew {
                listed.duplicates.insert(effect)
            }
        }
    }

}
