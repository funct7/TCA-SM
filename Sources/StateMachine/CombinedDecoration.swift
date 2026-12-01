import Foundation

/// Two decorations of the same state machine, applied together. Create it with `combined(with:)`.
public struct CombinedDecoration<First : StateMachineDecoration, Second : StateMachineDecoration> : StateMachineDecoration
where First.Base == Second.Base {
    public typealias Base = First.Base

    public enum Effect : Hashable, Sendable {
        case first(First.Effect)
        case second(Second.Effect)
    }

    public let first: First
    public let second: Second

    public init(_ first: First, _ second: Second) {
        self.first = first
        self.second = second
    }
}

public extension CombinedDecoration {

    static func effects(for context: TransitionContext<Base>) -> Set<Effect> {
        Set(First.effects(for: context).map(Effect.first(_:)))
            .union(Second.effects(for: context).map(Effect.second(_:)))
    }

    @MainActor func run(_ effect: Effect) {
        switch effect {
        case .first(let effect): first.run(effect)
        case .second(let effect): second.run(effect)
        }
    }

}

extension CombinedDecoration.Effect : CaseNameWrapper {
    var wrappedValueForCaseName: Any {
        switch self {
        case .first(let effect): effect
        case .second(let effect): effect
        }
    }
}
