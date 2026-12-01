import Foundation

/// Adds effects to a state machine's transitions, such as analytics or a trace, without the state machine knowing.
///
/// `effects(for:)` is pure, like a reducer: it decides from the transition alone. `run(_:)` does the IO. Wrap the
/// state machine in ``Decorated`` to apply a decoration; its views, its tests and its own code stay as they are.
///
/// `effects(for:)` is static, so it can't read the decoration's properties. Put settings in the type instead,
/// for example as a generic parameter.
public protocol StateMachineDecoration : Sendable {
    associatedtype Base : StateMachine
    associatedtype Effect : Hashable & Sendable

    /// The effects to add to one defined transition. Pure. Never called for `.undefined`.
    static func effects(for context: TransitionContext<Base>) -> Set<Effect>

    /// Runs one effect. It sends nothing back to the state machine.
    ///
    /// Runs on the main actor, after the transition is applied, in the order the events happened: a trace's lines
    /// come out in event order. Keep it short. For slow work, start a task here; its order is then its own.
    @MainActor func run(_ effect: Effect)
}

public extension StateMachineDecoration {

    /// Applies both decorations: each sees the same transitions, and their effects are added together.
    func combined<Other : StateMachineDecoration>(with other: Other) -> CombinedDecoration<Self, Other>
    where Other.Base == Base {
        CombinedDecoration(self, other)
    }

}
