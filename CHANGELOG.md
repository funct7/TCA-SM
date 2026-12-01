# Changelog

All notable changes to this package. Versions before 0.2.0 were tagged upstream.

## [0.2.0] - Unreleased

A redesign of transitions, cancellation and effect composition, built to match Kakao T's environment. It breaks the API: see [Migration](#migration-from-011).

### Added

- `StateMachineTransition`, the value a reducer returns: `.undefined`, or `.defined(Changes)` with the cancel IDs, the next state and the effects to apply.
  - Changes are applied in a fixed order: cancels first, then the state, then all effects started together.
  - Transitions are written in the same order: `.cancel(…)` → `.state(…)` → `.effect(…)`. Each part is optional. A wrong order or a repeated part is a compile error with a message.
  - `.cancel` skips `nil` IDs, so a conditional cancel stays one expression: `.cancel(isVisible ? .tooltip : nil).state(next)`.
  - `Equatable` when `State` is. Effects and cancel IDs are sets: their order does not matter for equality, and the effects of one transition start in an unspecified order.
- Cancellation by ID: `StateMachine.CancelID` and `CancelableByID`. Each effect is cancellable by its own `cancelID`.
- Error reporting: `apply(_:for:to:)` reports two mistakes, naming only cases and types, never associated values:
  - an `.undefined` transition (applied like `.identity`)
  - a duplicate effect in one `.effect(…)` (it still runs once). The transition also records it in `Changes.duplicateEffects`, which is part of its equality, so reducer tests catch it.
- `StateMachineError`: the kind of mistake and the case names of the feature, state, event and effect. It is a `CustomNSError`, so reporters that take an `NSError`, such as Crashlytics, group it by kind.
- `StateMachineErrorReporter` (`func report(_:) async`), with `.runtimeWarning` (the default, through `reportIssue`) and `.combined(…)`. `Runtimes.make(initialState:errorReporter:stateMachine:withDependencies:)` takes one, and every state machine in the runtime, nested children included, reports to it.
- `handle(_:state:)`: reduces an action and applies the transition. The default `body` calls it. The transition builders and `reduce(_:_:)` report nothing, so they can be called as pure queries.
- `reduceNested(into:action:)`: a `StateMachine` requirement that runs the nested children, with a default that runs none. The default `body` runs it first, then the state machine's own transition on the state the children changed. `@ComposableStateMachine` generates it.
- Decorations: effects such as analytics or a trace, added to a state machine's transitions without the state machine knowing.
  - `StateMachineDecoration`: a static, pure `effects(for:)` that decides from a `TransitionContext` (the old state, the event, the changes, and the computed `newState`), and a `@MainActor` `run(_:)` that sends nothing back.
  - `Decorated`: a state machine with a decoration. It has the base's `State`, `Input` and `IOResult`, so `Runtime<Decorated<D>>` is `Runtime<Base>` and views don't change. An `.undefined` transition stays `.undefined`, with no decoration effects. Base effects keep their cancel IDs; decoration effects have none, so the base's cancels don't stop them. Reports name the base and its effects.
  - Decoration effects run on the main actor, in event order, so a trace's lines come out in order.
  - A decorated composed state machine runs its children first. A child is decorated by providing it with `@NestedStateMachine`.
  - `CombinedDecoration`, made with `combined(with:)`: two decorations of the same state machine.
- Case names for logs and traces, never values: `stateName(_:)`, `eventName(_:)`, `effectName(_:)` and `cancelIDName(_:)` on `StateMachine`, and `StateMachineNames.caseName(of:)` for any value. Reports use the same names.
- `@ForwardValue`: forwards a parent case's single value as a child's whole `Input` or `IOResult`, for a child whose `Input` or `IOResult` is a value type rather than an enum.
- A `@Forward` on an `IOResult` case can target a child's `Input`: the parent's own effect result goes into the child as an Input. That is how a parent commands a nested state machine.
- `NestedReducer`: runs a plain TCA reducer as a child of a state machine. An action sent into the child is a parent Input; an action the child's effects send is a parent IOResult, which goes back into the child.
- `@Forward(Feature.Action.self)` on an `Input` and an `IOResult` case composes a plain TCA reducer child, marked with `@NestedState`, with `@ComposableStateMachine`. The macro generates its `NestedReducer`.
- `@NestedStateMachine`: marks the parent property that provides a nested child, paired with the `@NestedState` of the same name, so the child can take the parent's services through its initializer. A child without one is still created with `Child()`. The property's type is the child's type, so it can wrap the feature.
- `StateMachineTests`: runtime tests with `TestStore`, plus `Transition` value, composition, decoration and case-name tests.
- `README.ko.md`: Korean version of the guide.

### Changed

- **Breaking:** `StateMachine.Transition` is `StateMachineTransition<State, IOEffect, CancelID>` instead of `(State?, IOEffect?)`.
- **Breaking:** `IOEffect` must be `Sendable & Hashable & CancelableByID`. A feature without cancellation declares `typealias CancelID = Never`.
- **Breaking:** a parent built with `@ComposableStateMachine` must forward every child `IOResult` case (case by case or as a whole enum), or it fails to compile (`switch must be exhaustive`). Forwarding child inputs stays optional.
- **Breaking:** `apply(_:to:)` is `apply(_:for:to:)`. It takes the action, so it can report mistakes.
- `@ComposableStateMachine` generates `reduceNested(into:action:)`, which runs the children from a private `_nestedReducers`, instead of `body`. The default `body` runs the children, then the parent's own transition, as before. A hand-written composition can still list its children in `body`, but has to implement `reduceNested` instead to be decorated.
- `@StateMachine` and `@ComposableStateMachine` accept only a struct. They used to accept an actor, which cannot conform to TCA's `Reducer`.
- **Breaking:** `@ComposableStateMachine` reports a child it cannot compose instead of leaving it out of `body`: a `@Forward` whose target has no `@NestedState` of that type (such as a typealias, or `State` declared in an extension), a `@NestedState` with no forward, the same child type nested twice, and two `@Forward`s on one case.
- **Breaking:** a `@Forward` on an `Input` case must target the child's `Input` (or a plain reducer's whole `Action`), and one on an `IOResult` case the child's `IOResult` or `Input`. A mismatched target used to compile and deliver the wrong kind of event.
- **Breaking:** `@NestedState` on a property whose type is not `FeatureName.State`, such as `CounterFeature.State?` or `[CounterFeature.State]`, or whose initializer does not name the type, is a compile error on the property. It used to be skipped silently, which left the child out of `body`.
- **Breaking:** a state machine's `Action` must be `StateMachineEvent<Input, IOResult>`, which `@StateMachine` declares. Custom actions are gone (see Removed).
- **Breaking:** `NestedStateMachine` is `NestedStateMachine<Parent, Child>`, over the parent and child state machines, instead of `NestedStateMachine<ParentState, ParentAction, Child>`. It maps results with `fromChildIOResult: (Child.IOResult) -> Parent.IOResult` instead of `fromChildAction: (Child.Action) -> Parent.Action?`. Every child result has a parent result by type, so hand-written composition cannot drop one either.
- `NestedStateMachine` runs the child through `_reduce(into:action:)`, as TCA's `Scope` does, so the child's whole `body` runs, without the deprecated `reduce(into:action:)`.
- `Runtimes.make` accepts any reducer that wraps the state machine, such as `Feature()._printChanges()`.
- `Runtime` scopes with the case key path `\.input`.
- **Breaking:** the minimums match Kakao T: iOS 17 (was iOS 16), TCA 1.26.1 or later (was exactly 1.25.5), and swift-syntax 601.0.1..<605.0.0 (was 509.0.0..<605.0.0).
- Builds in Kakao T's environment: `swift-tools-version: 5.9` (Swift 5 language mode; was 6.1) with complete strict concurrency checking. `Package.resolved` pins Kakao T's versions, except xctest-dynamic-overlay, because 1.5.2 crashes `TestStore` on Xcode 27.
- `StateMachineEvent`'s case key paths `\.input` and `\.ioResult` come from `@CasePathable` instead of hand-written code.
- `TCA-SM.instructions.md` is now `README.md`.

### Removed

- **Breaking:** the `StateMachine` transition helpers: `nextState`, `run`, `transition`, `identity`, `undefined` and `unsafe`. Use the `Transition` entry points instead (`.state`, `.effect`, `.cancel`, `.identity`, `.undefined`).
- **Breaking:** `@EffectComposition`, `@ComposableEffect`, `ComposableEffect` and `ComposableEffectConvertible`, along with the `merge`/`concat` combinators. Write `runIOEffect` by hand. To run effects in parallel, list them in one `.effect(…)`. For a sequence, see "Sequences of Effects" in the README.
- **Breaking:** `DebuggableStateMachine`. Use `CancelID` instead.
- **Breaking:** custom actions: `StateMachineEventConvertible`. Nothing used them, and their extra cases could not be used with `Scope`.
- **Breaking:** `@NestedFeature`. Nothing read it: `@ComposableStateMachine` nests only `@NestedState` properties.
- **Breaking:** `Store.make`. Use `Runtimes.make`, which also takes a wrapping reducer and an error reporter. A state machine is driven by a runtime, not a store.
- **Breaking:** `StandardRuntime` and `StandardRuntimes`. With custom actions gone, they were `Runtime` and `Runtimes` under other names. Use `Runtime` and `Runtimes`.
- `@available(iOS 16, *)` annotations, now that the minimum is iOS 17.

### Fixed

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

Runtimes:

| 0.1.1 | 0.2.0 |
|-------|-------|
| `StandardRuntime<F>` | `Runtime<F>` |
| `StandardRuntimes<F>.make(…)` | `Runtimes<F>.make(…)` |

Code that used a fork with `cancelID:` arguments (such as Kakao T's Logistics) also maps as follows:

| Fork | 0.2.0 |
|------|-------|
| `nextState(s, cancelID: id)` | `.cancel(id).state(s)` |
| `run(e, cancelID: id)` | `.cancel(id).effect(e)` |
| `transition(s, e, cancelID: id)` | `.cancel(id).state(s).effect(e)` |
| `cancel(id)` | `.cancel(id)` |
| `nextState(s, cancelID: c ? .x : nil)` | `.cancel(c ? .x : nil).state(s)` |
| `== .state(s, nil)` | `== .state(s)` |
| `== .transition(s, e, nil)` | `== .state(s).effect(e)` |
| `== .transition(s, e, .x)` | `== .cancel(.x).state(s).effect(e)` |

Other changes:

- Make each `IOEffect` (and its payloads) `Hashable`, and conform it to `CancelableByID`.
- Add `typealias CancelID = Never` to features without cancellation.
- Replace `@EffectComposition` and the `EffectRunner` conformance with a hand-written `runIOEffect` that switches over `IOEffect`.
- Code that pattern-matches a transition reads `case .defined(let changes)` and then `changes.nextState`, `changes.effects` or `changes.cancelIDs`.
- A wrapper reducer that calls `reduce(into:action:)` on a state machine can call `_reduce(into:action:)` to avoid TCA's deprecation warning.
- A custom `body` that called `apply(transition, to: &state)` calls `apply(transition, for: action, to: &state)`, or `handle(action, state: &state)`.
- A hand-written `NestedStateMachine` passes `fromChildIOResult: { .presetsResult($0) }` (or a `switch` over the child's `IOResult`) instead of `fromChildAction`.
