# Backlog

Known issues, future directions and cleanups, kept for later. None of them blocks 0.2.0.

## Package

### Future direction

Not now, but for a later, bigger rethink: give each state machine a dependency type and make `runIOEffect(effect, dependencies)` static. Feature types would become namespaces (an enum with a base state and no initializer), and the runtime would hold the dependency value. That would also reopen whether TCA is needed underneath. Don't name the type `Dependency`: it would hide TCA's `@Dependency` inside features.

Nesting the same child type twice (such as pickup and dropoff address pickers): forwards are matched to a child by its type, so it is a compile error today. Supporting it needs forwards that name the property, and separate cancel IDs per instance, since TCA's cancel IDs are shared by every instance of a child type.

A provider for plain reducer children: a plain TCA reducer child is always created with `Child()`. If one needs the parent's services through its initializer, add a marker like `@NestedStateMachine` for it (the name `@NestedReducer` is free).

### To try: hooks into composition and transitions

Josh wants both built to compare with each other and with IOResult-to-Input forwards (which shipped), as ways to wire logic the macro's `@Forward`s don't express.

- **Hand-written reducers inside the generated `body`.** A marker (name to decide, e.g. `@ComposedReducer`) on a parent property of type `some Reducer<State, Action>`. `@ComposableStateMachine` splices each marked property into the `body` it generates, after the generated children and before the parent's own `Reduce`. It is an escape hatch for any mapping the macro can't express, such as a hand-written `NestedStateMachine` whose `toChildAction` turns a parent result into a child input. A child wired by hand must not also be `@NestedState`, or it runs twice; the macro should reject the same state property in both. Estimate: a few hours (peer marker macro, splice, expansion and runtime tests, README).
- **Hooks into transitions.** A way to observe each transition as it is applied, for analytics or logging like Logistics' Tiara decorator: for example a `didApply(_ transition:, for action:, from state:)` requirement with a default, or `Runtimes.make(onTransition:)`, called from `apply` so nested children are covered. To decide: which state the hook sees (before or after), whether it may start effects, and how it relates to the error reporter. Estimate: about a day.
