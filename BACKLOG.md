# Backlog

Known issues, future directions and cleanups, kept for later. None of them blocks 0.2.0.

## Package

### Next: an effect runner of our own

Effects of different events start in no guaranteed order, and a cancel in the same main-actor turn misses an effect whose task TCA hasn't started yet. The README documents both. Josh wants TCA-SM to run effects itself. The effect API is already in place (`IOEffectJob`: `.value`, `.stream`, `.run`, started by the library). To plan before any code:

- **Ordered starts, parallel runs**: every effect starts on one serial executor (not the main actor), in the order `apply` created it. Each runs alone until its first suspension, then in parallel with the rest.
- **Its own cancellation**: effects registered synchronously in `apply`, so a cancel in the same turn reaches them.
- **Decorations get ordering for free**: the code at the top of a decoration's `run`, before its first `await`, runs in event order, so a trace needs no sequence numbers.

### Future direction

Not now, but for a later, bigger rethink: give each state machine a dependency type and make `runIOEffect(effect, dependencies)` static. Feature types would become namespaces (an enum with a base state and no initializer), and the runtime would hold the dependency value. That would also reopen whether TCA is needed underneath. Don't name the type `Dependency`: it would hide TCA's `@Dependency` inside features.

Nesting the same child type twice (such as pickup and dropoff address pickers): forwards are matched to a child by its type, so it is a compile error today. Supporting it needs forwards that name the property, and separate cancel IDs per instance, since TCA's cancel IDs are shared by every instance of a child type.

A provider for plain reducer children: a plain TCA reducer child is always created with `Child()`. If one needs the parent's services through its initializer, add a marker like `@NestedStateMachine` for it (the name `@NestedReducer` is free).

### TCA 2

`apply` orders cancels before effects with `Effect.concatenate`, which TCA 1.26 soft-deprecates (a hard deprecation under `ComposableArchitecture2Deprecations`). Replace it when moving to TCA 2, or with the effect runner.

### To try: hand-written reducers in the generated body

Josh wants this built to compare with IOResult-to-Input forwards (which shipped), as a way to wire logic the macro's `@Forward`s don't express. (Hooks into transitions, the other idea here, became decorations.)

- **Hand-written reducers inside the generated `body`.** A marker (name to decide, e.g. `@ComposedReducer`) on a parent property of type `some Reducer<State, Action>`. `@ComposableStateMachine` splices each marked property into the `body` it generates, after the generated children and before the parent's own `Reduce`. It is an escape hatch for any mapping the macro can't express, such as a hand-written `NestedStateMachine` whose `toChildAction` turns a parent result into a child input. A child wired by hand must not also be `@NestedState`, or it runs twice; the macro should reject the same state property in both. Estimate: a few hours (peer marker macro, splice, expansion and runtime tests, README).
