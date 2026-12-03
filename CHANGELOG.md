# Changelog

All notable changes to this package. Versions before 0.2.0 were tagged upstream.

## [0.2.0] - Unreleased

A redesign of transitions, cancellation and effect composition. It breaks the API: see [Migration](#migration-from-011).

### Added

- `StateMachineTransition`, the value a reducer returns: `.undefined`, or `.defined(Changes)` with the cancel IDs, the next state and the effects to apply.
  - Changes are applied in a fixed order: cancels first, then the state, then all effects started together.
  - Transitions are written in the same order: `.cancel(…)` → `.state(…)` → `.effect(…)`. Each part is optional. A wrong order or a repeated part is a compile error with a message.
  - `.cancel` skips `nil` IDs, so a conditional cancel stays one expression: `.cancel(isVisible ? .tooltip : nil).state(next)`.
  - `.effect` also takes an `[IOEffect]`, for effects whose number depends on the state: `.state(next).effect(effects)`. It works wherever the variadic form does, records duplicates the same way, and an empty list adds no effects (`.effect([])` is `.identity`).
  - `Equatable` when `State` is. Effects and cancel IDs are sets: their order does not matter for equality, and the effects of one transition start in an unspecified order.
- Cancellation by ID: `StateMachine.CancelID` and `CancelableByID`. Each effect is cancellable by its own `cancelID`.
- Error reporting: `apply(_:for:to:)` reports two mistakes, naming only cases and types, never associated values:
  - an `.undefined` transition (applied like `.identity`)
  - a duplicate effect in one `.effect(…)` (it still runs once). The transition also records it in `Changes.duplicateEffects`, which is part of its equality, so reducer tests catch it.
- `StateMachineError`: the kind of mistake and the case names of the feature, state, event and effect. It is a `CustomNSError`, so reporters that take an `NSError`, such as Crashlytics, group it by kind.
- `StateMachineErrorReporter` (`func report(_:) async`), with `.runtimeWarning` (the default, through `reportIssue`) and `.combined(…)`. `Runtimes.make(_:initialState:errorReporter:decorations:withDependencies:)` takes one, and every state machine in the runtime, nested children included, reports to it.
- `handle(_:state:)`: reduces an action and applies the transition. The default `body` and the `@ComposableStateMachine` `body` call it. The transition builders and `reduce(_:_:)` report nothing, so they can be called as pure queries.
- Decorations: effects such as analytics or a trace, added to a state machine's transitions without the state machine knowing.
  - `StateMachineDecoration`: a static, pure `effects(for:)` that decides from a `TransitionContext` (the old state, the event, the changes, and the computed `newState`), and an `async` `run(_:)` that sends nothing back.
  - A runtime's decorations, passed to `Runtimes.make(…, decorations:)`, apply to every state machine of their `Base` type in it, nested children included. `apply` adds their effects to each defined transition; an `.undefined` one gets none.
  - Decoration effects are ordinary effects with no cancel ID: they run off the main actor and may do I/O. Like any effects of different events, those of events that come together (two sends in one main-actor turn, results arriving at once) may start in either order.
- `IOEffectJob`, what `runIOEffect` returns: a description of the work, which the runtime starts later, in the effect's own task and after the transition's cancels. Nothing runs while a transition is applied. `.value { … }` returns one result, `.stream { send in … }` sends any number, and `.run { … }` sends none.
- `StateMachineError.make(kind:feature:state:event:)`, for example to test a reporter.
- Case names for logs and traces, never values: `stateName(_:)`, `eventName(_:)`, `effectName(_:)` and `cancelIDName(_:)` on `StateMachine`, and `StateMachineNames.caseName(of:)` for any value. Reports use the same names.
- `@ForwardValue`: forwards a parent case's single value as a child's whole `Input` or `IOResult`, for a child whose `Input` or `IOResult` is a value type rather than an enum.
- A `@Forward` on an `IOResult` case can target a child's `Input`: the parent's own effect result goes into the child as an Input. That is how a parent commands a nested state machine.
- `NestedReducer`: runs a plain TCA reducer as a child of a state machine. An action sent into the child is a parent Input; an action the child's effects send is a parent IOResult, which goes back into the child.
- `@Forward(Feature.Action.self)` on an `Input` and an `IOResult` case composes a plain TCA reducer child, marked with `@NestedState`, with `@ComposableStateMachine`. The macro generates its `NestedReducer`.
- `@NestedStateMachine`: marks the parent property that provides a nested child, paired with the `@NestedState` of the same name, so the child can take the parent's services through its initializer. A child without one is still created with `Child()`. The property's type is the child's type, so it can wrap the feature.
- `StateMachineTests`: runtime tests with `TestStore`, plus `Transition` value, composition, decoration and case-name tests.
- `README.ko.md`: Korean version of the guide.
- A Requirements section in the README: the Swift version, platforms and dependency versions.

### Changed

- **Breaking:** `StateMachine.Transition` is `StateMachineTransition<State, IOEffect, CancelID>` instead of `(State?, IOEffect?)`.
- **Breaking:** `IOEffect` must be `Sendable & Hashable & CancelableByID`. A feature without cancellation declares `typealias CancelID = Never`.
- **Breaking:** a parent built with `@ComposableStateMachine` must forward every child `IOResult` case (case by case or as a whole enum), or it fails to compile (`switch must be exhaustive`). Forwarding child inputs stays optional.
- **Breaking:** `apply(_:to:)` is `apply(_:for:to:)`. It takes the action, so it can report mistakes.
- `@ComposableStateMachine` generates only `body`, using the library's `reduce` and `apply`.
- `@StateMachine` and `@ComposableStateMachine` accept only a struct. They used to accept an actor, which cannot conform to TCA's `Reducer`.
- **Breaking:** `@ComposableStateMachine` also rejects a `@Forward` on a case declaration with several cases (`case a, b`), which forwarded all of them, and two IOResult cases that forward the same child result, of which only the first ever received it. `@NestedState` on anything but a property is an error instead of being ignored.
- **Breaking:** `@ComposableStateMachine` reports a child it cannot compose instead of leaving it out of `body`: a `@Forward` whose target has no `@NestedState` of that type (such as a typealias, or `State` declared in an extension), a `@NestedState` with no forward, the same child type nested twice, and two `@Forward`s on one case.
- **Breaking:** a `@Forward` on an `Input` case must target the child's `Input` (or a plain reducer's whole `Action`), and one on an `IOResult` case the child's `IOResult` or `Input`. A mismatched target used to compile and deliver the wrong kind of event.
- **Breaking:** `@NestedState` on a property whose type is not `FeatureName.State`, such as `CounterFeature.State?` or `[CounterFeature.State]`, or whose initializer does not name the type, is a compile error on the property. It used to be skipped silently, which left the child out of `body`.
- **Breaking:** a state machine's `Action` must be `StateMachineEvent<Input, IOResult>`, which `@StateMachine` declares. Custom actions are gone (see Removed).
- **Breaking:** `NestedStateMachine` is `NestedStateMachine<Parent, Child>`, over the parent and child state machines, instead of `NestedStateMachine<ParentState, ParentAction, Child>`. It maps results with `fromChildIOResult: (Child.IOResult) -> Parent.IOResult` instead of `fromChildAction: (Child.Action) -> Parent.Action?`. Every child result has a parent result by type, so hand-written composition cannot drop one either.
- `NestedStateMachine` runs the child through `_reduce(into:action:)`, as TCA's `Scope` does, so the child's whole `body` runs, without the deprecated `reduce(into:action:)`.
- **Breaking:** `runIOEffect` returns `IOEffectJob<IOResult>` instead of `AsyncStream<IOResult>`; `IOResultStream` and `AsyncStream.single` are gone. A stream started its work as soon as it was built, while the transition was applied and before its cancels ran, and a hand-built one kept running after its effect was cancelled.
- **Breaking:** `applyIOEffect(_:)` and `cancellableIOEffect(_:)` are internal. A hand-written `body` that called them started effects without their reports and decorations; it calls `handle(_:state:)` or `apply(_:for:to:)` instead.
- **Breaking:** `Runtimes.make` takes the state machine itself as its first argument, an `@autoclosure` still built inside the prepared dependencies, instead of a closure: `Runtimes.make(Feature(), initialState: Feature.State())`. `SM` is inferred. A reducer wrapping the state machine, such as `Feature()._printChanges()`, can't be passed any more; to trace transitions, use a decoration.
- `Runtime` scopes with the case key path `\.input`.
- **Breaking:** the minimums are TCA 1.26.1 or later (was exactly 1.25.5) and swift-syntax 600.0.0..<605.0.0 (was 509.0.0..<605.0.0). 600.0.0 is the first swift-syntax that tells a macro the declaration's enclosing context, which the access fix below needs.
- `StateMachineEvent`'s case key paths `\.input` and `\.ioResult` come from `@CasePathable` instead of hand-written code.
- Sources and tests are organized by what they serve: `Core` (a standalone state machine), `Composition` (nested children and their macros), `Runtime` (`Runtimes.make`, reports and decorations) and `Names`. The macro module splits the same way, and `@ComposableStateMachine`'s implementation is split into analysis and generation.
- `TCA-SM.instructions.md` is now `README.md`.

### Removed

- **Breaking:** the `StateMachine` transition helpers: `nextState`, `run`, `transition`, `identity`, `undefined` and `unsafe`. Use the `Transition` entry points instead (`.state`, `.effect`, `.cancel`, `.identity`, `.undefined`).
- **Breaking:** `@EffectComposition`, `@ComposableEffect`, `ComposableEffect` and `ComposableEffectConvertible`, along with the `merge`/`concat` combinators. Write `runIOEffect` by hand. To run effects in parallel, list them in one `.effect(…)`. For a sequence, see "Sequences of Effects" in the README.
- **Breaking:** `DebuggableStateMachine`. Use `CancelID` instead.
- **Breaking:** custom actions: `StateMachineEventConvertible`. Nothing used them, and their extra cases could not be used with `Scope`.
- **Breaking:** `@NestedFeature`. Nothing read it: `@ComposableStateMachine` nests only `@NestedState` properties.
- **Breaking:** `Store.make`. Use `Runtimes.make`, which also takes an error reporter and decorations. A state machine is driven by a runtime, not a store.
- **Breaking:** `StandardRuntime` and `StandardRuntimes`. With custom actions gone, they were `Runtime` and `Runtimes` under other names. Use `Runtime` and `Runtimes`.
- `@available(iOS 16, *)` annotations, which repeated the iOS 16 minimum.

### Fixed

- `@StateMachine` and `@ComposableStateMachine` give the members they generate the access of the extension a struct is declared in, when the struct has no access modifier of its own. A state machine in a `public extension` failed to compile, with an internal `Action` and `body`.
- `@ComposableStateMachine` reads module-qualified markers, such as `@StateMachine.Forward(…)`. It used to ignore them.
- A state machine without effects (`IOEffect == Never`) gets `runIOEffect` for free, even when it has results, such as a composed parent that only forwards its children's results. The default required `IOResult == Never`.
- `@ComposableStateMachine` maps each single-case `IOResult` forward back to its own parent case, ahead of a whole-enum forward. 0.1.1 mapped every child `IOResult` to the first forwarded case.
- Generated code no longer warns `will never be executed` or `default will never be executed`: `toChildAction` uses `if case` checks instead of a `switch` with a `default`, and a child with no forwarded results (`IOResult == Never`) gets an empty `fromChildIOResult` instead of an empty `switch`.
- Generated code keeps the label of a forwarded parent case, such as `case child(result: Child.IOResult)` or `case search(action: SearchReducer.Action)`. It used to fail to compile with `missing argument label`.
- A trailing comment after a `@NestedState` type annotation (`var counter: CounterFeature.State // …`) no longer hides the type, which left the child out of `body`.

### Migration from 0.1.1

Reducers:

| 0.1.1 | 0.2.0 |
|-------|-------|
| `nextState(s)` | `.state(s)` |
| `run(e)` | `.effect(e)` |
| `transition(s, e)` | `.state(s).effect(e)` |
| `identity` / `undefined` | `.identity` / `.undefined` |
| `run(.merge(a, b))` | `.effect(a, b)` |

IO:

| 0.1.1 | 0.2.0 |
|-------|-------|
| `func runIOEffect(_:) -> IOResultStream` | `func runIOEffect(_:) -> IOEffectJob<IOResult>` |
| `.single { result }` | `.value { result }` |
| `AsyncStream { c in Task { … c.yield(r) … c.finish() } }` | `.stream { send in … await send(r) … }` |
| a stream that yields nothing | `.run { … }` |

Runtimes:

| 0.1.1 | 0.2.0 |
|-------|-------|
| `StandardRuntime<F>` | `Runtime<F>` |
| `StandardRuntimes<F>.make(initialState: s) { F() }` | `Runtimes.make(F(), initialState: s)` |

Other changes:

- Make each `IOEffect` (and its payloads) `Hashable`, and conform it to `CancelableByID`.
- Add `typealias CancelID = Never` to features without cancellation.
- Replace `@EffectComposition` and the `EffectRunner` conformance with a hand-written `runIOEffect` that switches over `IOEffect`.
- Code that pattern-matches a transition reads `case .defined(let changes)` and then `changes.nextState`, `changes.effects` or `changes.cancelIDs`.
- A wrapper reducer that calls `reduce(into:action:)` on a state machine can call `_reduce(into:action:)` to avoid TCA's deprecation warning.
- A custom `body` that called `apply(transition, to: &state)` calls `apply(transition, for: action, to: &state)`, or `handle(action, state: &state)`.
- A hand-written `NestedStateMachine` passes `fromChildIOResult: { .presetsResult($0) }` (or a `switch` over the child's `IOResult`) instead of `fromChildAction`.
