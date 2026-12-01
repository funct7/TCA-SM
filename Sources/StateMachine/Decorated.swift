import ComposableArchitecture

/// A state machine with a decoration: the base state machine's transitions, plus the effects the decoration adds.
///
/// It has the base's state, inputs and results, so a runtime of it is a runtime of the base, and views don't change:
///
/// ```swift
/// Runtimes<Feature>.make(initialState: Feature.State()) {
///     Decorated(Feature(), decoration: FeatureAnalytics(client).combined(with: Trace<Feature, NamesOnly>()))
/// }
/// ```
///
/// An `.undefined` transition stays `.undefined`, with no decoration effects. Reports name the base state machine
/// and its effects. A decorated composed state machine runs its children first, as the base does; decorate a
/// child by providing it with `@NestedStateMachine`.
public struct Decorated<Decoration : StateMachineDecoration> : StateMachine {
    public typealias Base = Decoration.Base
    public typealias State = Base.State
    public typealias Input = Base.Input
    public typealias IOResult = Base.IOResult
    public typealias CancelID = Base.CancelID
    public typealias Action = StateMachineEvent<Input, IOResult>

    public enum IOEffect : Hashable, Sendable, CancelableByID {
        /// The base's own effect, cancellable by its own cancel ID.
        case base(Base.IOEffect)
        /// The decoration's effect. It has no cancel ID, so the base's cancels don't stop it.
        case decoration(Decoration.Effect)
    }

    public let base: Base
    public let decoration: Decoration

    public init(_ base: Base, decoration: Decoration) {
        self.base = base
        self.decoration = decoration
    }
}

public extension Decorated {

    static func reduceInput(_ state: State, _ input: Input) -> Transition {
        _decorating(Base.reduceInput(state, input), from: state, for: .input(input))
    }

    static func reduceIOResult(_ state: State, _ ioResult: IOResult) -> Transition {
        _decorating(Base.reduceIOResult(state, ioResult), from: state, for: .ioResult(ioResult))
    }

    func runIOEffect(_ ioEffect: IOEffect) -> IOResultStream {
        switch ioEffect {
        case .base(let effect):
            return base.runIOEffect(effect)
        case .decoration(let effect):
            let decoration = decoration
            // Created while the transition is applied, so in event order. The main actor starts its tasks in the
            // order they were created; a task on the global executor could start out of order.
            return AsyncStream { continuation in
                Task { @MainActor in
                    decoration.run(effect)
                    continuation.finish()
                }
            }
        }
    }

    func reduceNested(into state: inout State, action: Action) -> Effect<Action> {
        base.reduceNested(into: &state, action: action)
    }

}

private extension Decorated {

    /// The base's transition with its effects lifted, plus the decoration's effects. `.undefined` stays as it is.
    static func _decorating(_ transition: Base.Transition, from state: State, for event: Action) -> Transition {
        switch transition {
        case .undefined:
            return .undefined
        case .defined(let changes):
            let context = TransitionContext<Base>(oldState: state, event: event, changes: changes)
            let added = Decoration.effects(for: context).map(IOEffect.decoration(_:))
            return .defined(Transition.Changes(
                cancelIDs: changes.cancelIDs,
                nextState: changes.nextState,
                effects: Set(changes.effects.map(IOEffect.base(_:))).union(added),
                duplicateEffects: Set(changes.duplicateEffects.map(IOEffect.base(_:)))
            ))
        }
    }

}

extension Decorated.IOEffect {
    public var cancelID: Decorated.CancelID? {
        switch self {
        case .base(let effect): effect.cancelID
        case .decoration: nil
        }
    }
}

extension Decorated.IOEffect : CaseNameWrapper {
    var wrappedValueForCaseName: Any {
        switch self {
        case .base(let effect): effect
        case .decoration(let effect): effect
        }
    }
}

/// A state machine that reports under another one's name.
protocol DecoratedStateMachine {
    static var baseFeatureName: String { get }
}

extension Decorated : DecoratedStateMachine {
    static var baseFeatureName: String {
        Base.featureName
    }
}
