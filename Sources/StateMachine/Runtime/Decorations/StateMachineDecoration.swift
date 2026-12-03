import ComposableArchitecture

/// Adds effects to a state machine's transitions, such as analytics or a trace, without the state machine knowing.
///
/// `effects(for:)` is pure, like a reducer: it decides from the transition alone. `run(_:)` does the IO. Pass
/// decorations to `Runtimes.make(_:initialState:errorReporter:decorations:withDependencies:)`: each one applies to
/// every state machine of its `Base` type in that runtime, nested children included.
///
/// `effects(for:)` is static, so it can't read the decoration's properties. Put settings in the type instead,
/// for example as a generic parameter.
public protocol StateMachineDecoration<Base> : Sendable {
    associatedtype Base : StateMachine
    associatedtype DecorationEffect : Hashable & Sendable

    /// The effects to add to one defined transition. Pure. Never called for `.undefined`.
    static func effects(for context: TransitionContext<Base>) -> Set<DecorationEffect>

    /// Runs one effect. It sends nothing back to the state machine.
    ///
    /// It is an ordinary effect: it runs after the transition is applied, off the main actor, and may do I/O. Like
    /// any effects of different events, the effects of two events that come together, such as two sends in one
    /// main-actor turn or two results arriving at once, may start in either order.
    func run(_ effect: DecorationEffect) async
}

extension StateMachineDecoration {

    /// This decoration's effects for a transition of `SM`, or none when `SM` isn't its `Base`.
    func effect<SM : StateMachine>(for context: TransitionContext<SM>) -> Effect<SM.Action> {
        guard let context = context as? TransitionContext<Base> else { return .none }
        let decoration = self
        return .merge(Self.effects(for: context).map { effect in
            .run { _ in await decoration.run(effect) }
        })
    }

}
