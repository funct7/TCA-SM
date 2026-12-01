# TCA-SM: State Machine Extension for The Composable Architecture

[한국어](README.ko.md)

## Overview

TCA-SM enforces functional core/imperative shell architecture through type-level constraints in The Composable Architecture. It physically separates pure state transitions from IO effects, making architectural violations impossible rather than merely discouraged.

## Core Architecture

### StateMachine Protocol

```swift
protocol StateMachine : Reducer
where Action == StateMachineEvent<Input, IOResult>, IOEffect.CancelID == CancelID {
    associatedtype Input : Sendable
    associatedtype IOEffect : Sendable & Hashable & CancelableByID
    associatedtype IOResult : Sendable
    associatedtype CancelID : Hashable & Sendable
    typealias IOResultStream = AsyncStream<IOResult>

    typealias Transition = StateMachineTransition<State, IOEffect, CancelID>

    static func reduceInput(_ state: State, _ input: Input) -> Transition
    static func reduceIOResult(_ state: State, _ ioResult: IOResult) -> Transition
    func runIOEffect(_ ioEffect: IOEffect) -> IOResultStream

    // Default: no children. @ComposableStateMachine generates it.
    func reduceNested(into state: inout State, action: Action) -> Effect<Action>
}
```

**Architectural Constraints**:

- **Static reduce methods**: Enforce purity—no access to dependencies or instance state
- **Instance runIOEffect**: Enables dependency injection for side effects
- **Transition value**: Reducers describe what should happen; `apply` runs it. State calculation never executes effects
- **Children first**: the default `body` runs `reduceNested` (the nested children), then the state machine's own transition on the state they changed

### Why Static vs Instance Methods

```swift
struct MyFeature : StateMachine {
    @Dependency(\.locationManager) var locationManager  // Available in runIOEffect
    let apiService: any APIService                      // Available in runIOEffect

    // Static = pure, no dependencies access
    static func reduceInput(_ state: State, _ input: Input) -> Transition { ... }

    // Instance = can access dependencies for side effects
    func runIOEffect(_ ioEffect: IOEffect) -> IOResultStream {
        AsyncStream { sender in
            Task {
                _ = await apiService.fetchData()  // ✅ Can access instance properties
                sender.finish()
            }
        }
    }
}
```

## Actions

A state machine's `Action` is always `StateMachineEvent<Input, IOResult>`, which `@StateMachine` declares:

```swift
@CasePathable
@dynamicMemberLookup
public enum StateMachineEvent<Input, IOResult> {
    case input(Input)        // from outside: a view, or a parent
    case ioResult(IOResult)  // from one of the state machine's effects
}
```

It is `@CasePathable`, so `\.input` and `\.ioResult` are case key paths. A runtime scopes to `\.input`, so it accepts only inputs.

## Transitions

A reducer returns a `Transition`: either `.undefined`, or the changes to apply. Changes are applied in a fixed order, and transitions are written in the same order:

1. **Cancel** the given cancel IDs
2. **Replace the state**
3. **Start the effects**, all together

```swift
.identity                                            // no changes
.undefined                                           // cannot happen; applied like .identity
.state(next)
.effect(.fetch(id))
.effect(.toast(message), .fetch(id))                 // several effects, started together
.state(next).effect(.fetch(id))
.cancel(.timer)
.cancel(.timer).state(next)
.cancel(.timer).effect(.fetch(id))
.cancel(.timer, .polling).state(next).effect(.fetch(id))
.cancel(isVisible ? .tooltip : nil).state(next)      // nil IDs are skipped
```

Each part is optional, but the order is fixed by the compiler. Writing a part out of order, or twice, is a compile error that says why:

```swift
.effect(.fetch(id)).state(next)   // error: 'state' is unavailable: write .state(...) before .effect(...), and only once
.state(next).cancel(.timer)       // error: 'cancel' is unavailable: write .cancel(...) first: cancels run before the state change and effects
```

Transitions are `Equatable` when `State` is. Effects and cancel IDs are sets: their order does not matter for equality, and the effects of one transition start in an unspecified order. A reducer test compares whole values:

```swift
XCTAssertEqual(Feature.reduceInput(.idle, .load), .state(.loading).effect(.fetchData))
```

### Cancellation

An effect becomes cancellable by declaring a cancel ID. `IOEffect` conforms to `CancelableByID`:

```swift
enum CancelID: Hashable, Sendable {
    case search
}

enum IOEffect: Sendable, Hashable, CancelableByID {
    case search(String)
    case log(String)

    var cancelID: CancelID? {
        switch self {
        case .search: .search
        case .log: nil
        }
    }
}
```

A feature without cancellation declares `typealias CancelID = Never`, and its `IOEffect` gets `cancelID` for free.

Cancellation is explicit. A state change does not cancel anything by itself:

```swift
case (.loading, .search(let query)):
    // Cancel the in-flight search, then start the new one with the same ID
    .cancel(.search).state(.loading(query: query)).effect(.search(query))
```

Two actions sent in the same main-actor turn are a TCA timing edge case. If the first starts an effect and the second cancels its ID, the effect can still run: TCA registers a `.run` effect's cancel ID only when its task starts, after the turn ends, while the cancel runs at once. Plain TCA behaves the same, and `TestStore` hides it because each `await store.send` lets effects start. If results of a cancelled effect can arrive this way, check the state in `reduceIOResult` and return `.identity` for a result the state no longer expects.

### Sequences of Effects

The effects of one transition start together; there are no `merge`/`concat` combinators. Write a sequence in one of two ways:

- **No decision between the steps**: make it one `IOEffect` case whose branch in `runIOEffect` performs the steps in order. It can yield several `IOResult`s along the way and is cancelled as one unit.
- **A decision between the steps**: return the first step's result as an `IOResult`, and start the next step from `reduceIOResult` based on the state at that moment.

### Reports

Two mistakes are reported to the runtime's error reporter (see Runtime):

| Mistake | Applied as | Example description |
|---------|------------|---------------------|
| An `.undefined` transition | `.identity` | `Undefined transition in App.Feature: state loading, input cancel` |
| The same effect listed twice in one `.effect(...)` | the effect starts once | `Duplicate effect in App.Feature: state idle, input refresh, effect fetch` |

Each report is a `StateMachineError`: the `kind` of mistake and the case names of the `feature`, `state` and `event` (and of the duplicate effect). It never holds associated values: states, inputs and effects can hold personal data. It is also a `CustomNSError` (domain `StateMachine.StateMachineError`, code 1 for an undefined transition and 2 for a duplicate effect, the case names in `userInfo`), so a reporter that takes an `NSError`, such as Crashlytics, groups it by kind.

`apply(_:for:to:)` reports through an effect that calls the reporter, so every transition applied at runtime is checked, in a custom `body` too. Building a transition, or calling `reduceInput`, `reduceIOResult` or `reduce(_:_:)` directly as reducer tests do, reports nothing, so a test can assert `== .undefined`.

A transition records its duplicate effects in `Changes.duplicateEffects`, which is part of its equality. A reducer test that expects `.effect(.fetch(id))` fails if the reducer listed `.fetch(id)` twice.

### Case Names

Reports name cases, never values. The same names are public, for logs and traces:

| Function | Example |
|----------|---------|
| `Feature.stateName(state)` | `loading`. A struct state gives its type name, `State` |
| `Feature.eventName(event)` | `input cancel`, `ioResult loaded` |
| `Feature.effectName(effect)` | `fetch` |
| `Feature.cancelIDName(cancelID)` | `search` |
| `StateMachineNames.caseName(of: value)` | any enum value, such as a field of a composed state: `StateMachineNames.caseName(of: state.mode)` |

None of them includes associated values, which can hold personal data. A decorated state machine's effects are named after the effects they wrap (see Decorations).

## Macros

### @StateMachine Macro

The `@StateMachine` macro generates the Action typealias automatically:

```swift
@StateMachine
struct MyFeature: StateMachine {
    struct State { ... }
    enum Input { ... }
    enum IOResult { ... }
    // No need for: typealias Action = StateMachineEvent<Input, IOResult>
}
```

**Generated code**:
```swift
typealias Action = StateMachineEvent<Input, IOResult>
```

## State Machine Composition

### ComposableStateMachine Macro

The `@ComposableStateMachine` macro enables clean, flat composition of child state machines without nested action cases. It generates `NestedStateMachine` reducers that automatically forward parent `Input`/`IOResult` cases to children while preserving effect propagation.

**Key Benefits**:
- Flat `Input` enums - no `.counter(.input(.incrementTapped))` nesting
- Automatic effect propagation from child to parent
- Type-safe forwarding with `@Forward` markers
- Clean view code: `store.send(.counterIncrement)`

**Basic Usage**:

```swift
@StateMachine
@ComposableStateMachine
struct ParentFeature: StateMachine {
    @ObservableState
    struct State: Equatable {
        var parentData: String?
        @NestedState var counter = CounterFeature.State()
        @NestedState var presets = PresetsFeature.State()
    }

    enum Input: Sendable {
        case parentButtonTapped

        @Forward(CounterFeature.Input.incrementTapped)
        case counterIncrement

        @Forward(CounterFeature.Input.decrementTapped)
        case counterDecrement

        @Forward(PresetsFeature.Input.loadButtonTapped)
        case presetsLoad

        // Associated values are automatically forwarded
        @Forward(PresetsFeature.Input.saveButtonTapped)
        case presetsSave(count: Int, fact: String)
    }

    typealias CancelID = Never

    enum IOEffect: Sendable, Hashable, CancelableByID {
        case fetchData
    }

    enum IOResult: Sendable {
        case dataResult(TaskResult<String>)

        // Whole enum forwarding - receives all child IOResults
        @Forward(PresetsFeature.IOResult.self)
        case presetsResult(PresetsFeature.IOResult)
    }

    static func reduceInput(_ state: State, _ input: Input) -> Transition {
        switch input {
        case .parentButtonTapped:
            .effect(.fetchData)
        case .counterIncrement, .counterDecrement:
            .identity  // Automatically forwarded to CounterFeature
        case .presetsLoad, .presetsSave:
            .identity  // Automatically forwarded to PresetsFeature
        }
    }

    static func reduceIOResult(_ state: State, _ ioResult: IOResult) -> Transition {
        switch ioResult {
        case .dataResult(.success(let data)):
            .state(withVar(state, \.parentData, data))
        case .dataResult(.failure):
            .identity
        case .presetsResult:
            .identity  // Automatically forwarded to PresetsFeature
        }
    }
}

extension ParentFeature {
    func runIOEffect(_ ioEffect: IOEffect) -> IOResultStream {
        switch ioEffect {
        case .fetchData:
            .single { .dataResult(.success("data")) }
        }
    }
}
```

The examples use `withVar`, a small helper that is not part of the package. It returns a copy of a value with one property changed:

```swift
func withVar<Value, Field>(_ value: Value, _ keyPath: WritableKeyPath<Value, Field>, _ newValue: Field) -> Value {
    var copy = value
    copy[keyPath: keyPath] = newValue
    return copy
}
```

**View Usage** - Clean, flat API:

```swift
struct ParentView: View {
    let store: Runtime<ParentFeature>

    var body: some View {
        Form {
            // No nested action cases!
            Button("Increment") { store.send(.counterIncrement) }
            Button("Decrement") { store.send(.counterDecrement) }
            Button("Load Presets") { store.send(.presetsLoad) }
            Button("Save") {
                store.send(.presetsSave(count: store.counter.count, fact: "test"))
            }
        }
    }
}
```

### Markers

**@NestedState** - Marks State properties containing child feature state:

```swift
struct State {
    @NestedState var counter: CounterFeature.State
    @NestedState var presets: PresetsFeature.State
}
```

Type inference works with initializers:
```swift
@NestedState var counter = CounterFeature.State()  // ✅ Inferred
@NestedState var counter: CounterFeature.State    // ✅ Explicit
```

The type must be the child's state, `FeatureName.State`. An optional or array child state (`CounterFeature.State?`, `[CounterFeature.State]`), or an initializer that does not name the type (`= makeCounterState()`), cannot be nested, so it is a compile error on the property.

**@NestedStateMachine** - Marks the parent property that provides a child state machine. It pairs with the `@NestedState` property of the same name. Use it when the child takes its services through its initializer:

```swift
struct State {
    @NestedState var presets = PresetsFeature.State()
}

let appStorage: AppStorageClient

@NestedStateMachine
var presets: PresetsFeature { PresetsFeature(appStorage: appStorage) }
```

- A child without one is created with `Child()`.
- The property's type is the child's type. It can be a state machine that wraps the feature, as long as it has the feature's `State`, `Action` and `IOResult`.
- A `@NestedStateMachine` property with no `@NestedState` of the same name is a compile error.

**@Forward** - Marks Input/IOResult cases that forward to children.

Forwarding inputs is optional: the parent exposes only the child inputs it wants. Forwarding results is not: every child `IOResult` case must be forwarded, either one case at a time or with one whole-enum forward (`@Forward(Child.IOResult.self)`), or the parent fails to compile.

```swift
enum Input {
    // No associated values
    @Forward(CounterFeature.Input.incrementTapped)
    case counterIncrement

    // With associated values - labels are preserved
    @Forward(PresetsFeature.Input.saveButtonTapped)
    case presetsSave(count: Int, fact: String)
}

enum IOResult {
    // Whole enum forwarding - receives all child IOResults
    @Forward(PresetsFeature.IOResult.self)
    case presetsResult(PresetsFeature.IOResult)
}
```

An `IOResult` case can also forward to a child's `Input`. The parent's own result, from one of its effects, then goes into the child as an Input: that is how a parent commands a nested state machine, since a parent cannot send its child an action. Such a case is not one of the child's results, so it does not count toward forwarding them.

```swift
enum IOResult {
    // A result of this feature's own IO, delivered into PresetsFeature as its `saveButtonTapped` input
    @Forward(PresetsFeature.Input.saveButtonTapped)
    case presetPicked(count: Int, fact: String)
}
```

### Generated Code

The macro generates:
1. **reduceNested** - runs `_nestedReducers`, a private property with a `NestedStateMachine` reducer for each child feature. The default `body` runs it first, then the parent's own transition, on the state the children changed
2. **Effect mapping** - Child effects are automatically mapped to parent IOResults

```swift
// Generated by @ComposableStateMachine
func reduceNested(into state: inout State, action: Action) -> Effect<Action> {
    _nestedReducers._reduce(into: &state, action: action)
}

@ReducerBuilder<State, Action>
private var _nestedReducers: some Reducer<State, Action> {
    NestedStateMachine<Self, CounterFeature>(
        state: \.counter,
        toChildAction: { (action: Action) -> CounterFeature.Action? in
            if case .input(.counterIncrement) = action { return .input(.incrementTapped) }
            if case .input(.counterDecrement) = action { return .input(.decrementTapped) }
            return nil
        },
        fromChildIOResult: { @Sendable (childResult: CounterFeature.IOResult) -> IOResult in
            // Every IOResult of CounterFeature must be forwarded with @Forward.
        },  // Empty: CounterFeature has no IOResults (IOResult == Never)
        child: { CounterFeature() }
    )

    NestedStateMachine<Self, PresetsFeature>(
        state: \.presets,
        toChildAction: { (action: Action) -> PresetsFeature.Action? in
            if case .input(.presetsLoad) = action { return .input(.loadButtonTapped) }
            if case .input(.presetsSave(let count, let fact)) = action {
                return .input(.saveButtonTapped(count: count, fact: fact))
            }
            if case .ioResult(.presetsResult(let childResult)) = action { return .ioResult(childResult) }
            return nil
        },
        fromChildIOResult: { @Sendable (childResult: PresetsFeature.IOResult) -> IOResult in
            .presetsResult(childResult)
        },
        child: { PresetsFeature() }
    )
}
```

With single-case forwards, `fromChildIOResult` is a `switch` with no `default`: a child `IOResult` case the parent does not forward is a compile error (`switch must be exhaustive`), with the missing case named. A whole-enum forward covers every result: on its own it is a single expression, and next to single-case forwards it is the `switch`'s last case. A child with no results (`IOResult == Never`) gets an empty closure; if the child does have results and none is forwarded, that empty closure fails to compile (`missing return`).

A child provided by a `@NestedStateMachine` property is generated as `child: { presets }`, with the property's type as the child's type.

### NestedStateMachine Reducer

`NestedStateMachine` is the runtime component that enables composition without TCA's `Scope` + CasePaths pattern:

```swift
public struct NestedStateMachine<Parent: StateMachine, Child: StateMachine>: Reducer {
    private let statePath: WritableKeyPath<Parent.State, Child.State>
    private let toChildAction: (Parent.Action) -> Child.Action?
    private let fromChildIOResult: @Sendable (Child.IOResult) -> Parent.IOResult
    private let child: () -> Child

    public func reduce(into state: inout Parent.State, action: Parent.Action) -> Effect<Parent.Action> {
        guard let childAction = toChildAction(action) else {
            return .none
        }
        // Run the child's whole body, the way TCA's Scope does
        let childEffect = child()._reduce(into: &state[keyPath: statePath], action: childAction)
        // A state machine's effects send only IOResults; each comes back as a parent IOResult
        return childEffect.map { childAction in
            switch childAction {
            case .ioResult(let ioResult):
                .ioResult(fromChildIOResult(ioResult))
            case .input:
                fatalError("... sent input ..., but a state machine's effects only send IOResults.")
            }
        }
    }
}
```

**Key Properties**:
- **Bidirectional mapping**: `toChildAction` forwards parent actions to the child, and `fromChildIOResult` maps each child IOResult to a parent IOResult
- **Both sides are state machines**: `NestedStateMachine<Parent, Child>` takes the parent and child state machine types, so results map IOResult to IOResult
- **Effect propagation**: Child effects (IOResults) are automatically propagated to parent
- **The child's whole body runs**: its own nested children, wrappers such as `_printChanges()`, and its `undefined` reports
- **No case paths needed**: Uses plain switch statements instead of TCA's reflection-based routing
- **Every child result must come back**: a child's `IOResult` answers an effect the child started, so it has to reach the child's `reduceIOResult` through the parent. With `@ComposableStateMachine`, a parent that does not forward every child `IOResult` case fails to compile (`switch must be exhaustive`, with the missing case named). A child without results (`IOResult == Never`) needs no forward. `fromChildIOResult` returns a parent IOResult for every child IOResult, so a hand-written `NestedStateMachine` cannot drop one either
- **A child's effects send only IOResults**: an action sent by an effect is an IOResult, so a nested child whose effect sends an `Input` stops the app with a message naming the child and the case. Only a custom `body` can do that, for example by composing a plain TCA reducer with `Scope` on an Input case; compose it with `NestedReducer` instead (see Plain TCA Reducer Children)

### Plain TCA Reducer Children

`NestedReducer` runs a plain TCA reducer, such as a map view's reducer with `.delegate(…)` actions, as a child of a state machine. A child action's place in the parent depends on where it comes from, not on its case:

- An action sent into the child, by a view or forwarded by the parent, is a parent `Input`.
- An action the child's effects send is a parent `IOResult`. It goes back into the child, the same round trip a state machine child's results make.

So a `.delegate(…)` sent by the view is an Input, and one sent by `.send(.delegate(…))` from an effect is an IOResult. The parent marks the child's state with `@NestedState` and forwards the child's whole `Action` from a case in each:

```swift
@StateMachine
@ComposableStateMachine
struct MapScreen: StateMachine {
    struct State {
        @NestedState var map = MapReducer.State()
        var selectedPOI: String?
    }

    @CasePathable
    enum Input {
        @Forward(MapReducer.Action.self)
        case map(MapReducer.Action)      // sent into the child
    }

    enum IOResult {
        @Forward(MapReducer.Action.self)
        case map(MapReducer.Action)      // sent by the child's effects
    }

    static func reduceInput(_ state: State, _ input: Input) -> Transition {
        switch input {
        case .map(.delegate(.poiTapped(let id))): .state(withVar(state, \.selectedPOI, id))
        case .map: .identity             // the child handles the rest
        }
    }
}
```

`@ComposableStateMachine` generates a `NestedReducer` for the child. Without the macro, list it in `reduceNested` (see Composing Without the Macro):

```swift
NestedReducer<Self, MapReducer>(
    state: \.map,
    toChildAction: { (action: Action) -> MapReducer.Action? in
        if case .input(.map(let childAction)) = action { return childAction }
        if case .ioResult(.map(let childAction)) = action { return childAction }
        return nil
    },
    fromChildAction: { @Sendable (childAction: MapReducer.Action) -> IOResult in
        .map(childAction)
    },
    child: { MapReducer() }
)
```

- The `IOResult` forward is required: it is where the actions the child's effects send arrive. The `Input` forward is optional.
- Forward only the child's whole `Action` (`MapReducer.Action.self`). A child forwarded this way is a plain reducer, so it cannot also be forwarded as a state machine, and it is created with `MapReducer()`, not by a `@NestedStateMachine` property.
- A view drives the child through the runtime with `runtime.scope(state: \.map, action: \.map)`, which is why `Input` is `@CasePathable`.
- The parent cannot send the child an action. To command it, change the child's state in a transition, or start an effect whose result is `.map(command)`: it is an IOResult, so it goes into the child.
- The child's `Action` must be `Sendable`, because `Input` and `IOResult` are.

### Composing Without the Macro

Implement `reduceNested` with the children. The default `body` runs them first, then the parent's own transition:

```swift
func reduceNested(into state: inout State, action: Action) -> Effect<Action> {
    CombineReducers {
        NestedStateMachine<Self, PresetsFeature>(
            state: \.presets,
            toChildAction: { (action: Action) -> PresetsFeature.Action? in
                if case .input(.presetsLoad) = action { return .input(.loadButtonTapped) }
                if case .ioResult(.presetsResult(let childResult)) = action { return .ioResult(childResult) }
                return nil
            },
            fromChildIOResult: { @Sendable (childResult: PresetsFeature.IOResult) -> IOResult in
                .presetsResult(childResult)
            },
            child: { PresetsFeature() }
        )
    }
    ._reduce(into: &state, action: action)
}
```

A hand-written `body` that lists the children before `Reduce { handle(action, state: &state) }` also works, but can't be decorated: `Decorated` runs its base's `reduceNested`, not its `body`.

### Macro Orthogonality

The macros are independent. Each generates different members:

| Macro | Purpose | Generates | Can Use Alone |
|-------|---------|-----------|---------------|
| `@StateMachine` | Action typealias | `Action` | ✅ Yes |
| `@ComposableStateMachine` | State machine composition (nesting children) | `reduceNested`, `_nestedReducers` | ✅ Yes |

**Nested children with parent effects**: write the parent's `runIOEffect` by hand, as in the example above.

```swift
@StateMachine                // Generates Action typealias
@ComposableStateMachine      // Generates reduceNested (the child reducers)
struct Feature: StateMachine {
    // ... nested children with @NestedState
    enum IOEffect { case fetchData }
    // ... runIOEffect switches over IOEffect
}
```

**Nested children without parent effects**:

```swift
@StateMachine
@ComposableStateMachine
struct Feature: StateMachine {
    typealias IOEffect = Never  // No parent effects
    // ... nested children forward to parent
}
```

## Key Design Principles

### 1. Effect Abstraction

Abstract implementation details behind semantic boundaries. IO runners perform side effects and surface outcomes as `IOResult` values without making decisions:

```swift
enum IOEffect {
    case authenticate(username: String, password: String)
    case fetchProfile(Token)
}

enum IOResult {
    case loginResponse(Result<Token, NetworkError>)
    case profileResponse(Result<Profile, NetworkError>)
}

func runIOEffect(_ effect: IOEffect) -> IOResultStream {
    switch effect {
    case let .authenticate(username, password):
        // Pure IO: execute the request and surface the outcome, no branching
        .single {
            do { return .loginResponse(.success(try await api.login(username, password))) }
            catch { return .loginResponse(.failure(.network(error))) }
        }
    case let .fetchProfile(token):
        .single {
            do { return .profileResponse(.success(try await api.fetchProfile(token))) }
            catch { return .profileResponse(.failure(.network(error))) }
        }
    }
}
```

Fetching the profile only after a successful login is a decision, so it belongs in `reduceIOResult`: `.loginResponse(.success(token))` returns `.state(...).effect(.fetchProfile(token))`. See Sequences of Effects.

### 2. Explicit Cancellation

Leaving a state does not cancel its effects. The transition that leaves it says what to cancel:

```swift
static func reduceInput(_ state: State, _ input: Input) -> Transition {
    switch (state, input) {
    case (.loading, .search(let newQuery)):
        // Cancel the previous search before starting the new one
        .cancel(.search).state(.loading(query: newQuery)).effect(.search(newQuery))
    }
}
```

### 3. Multi-Step Operations as State Phases

```swift
enum State {
    case ready
    case authenticating
    case fetchingUser(token: Token)
    case fetchingPosts(user: User, token: Token)
    case complete(user: User, posts: [Post])
    case failed(Error)
}
```

### 4. Deterministic Error Handling

All errors flow through IOResult:

```swift
enum IOResult {
    case dataLoaded(Result<Data, NetworkError>)
    case userSaved(Result<Void, DatabaseError>)
}

// Never:
func runIOEffect(_ effect: IOEffect) throws -> IOResultStream  // ❌
```

### 5. Decision Logic in Reducers

```swift
// Wrong: Logic in IO
func runIOEffect(_ effect: IOEffect) -> IOResultStream {
    switch effect {
    case .fetchData(let useCache):
        // if useCache && cache.hasData {  // ❌ Decision in IO
        //     yield .dataFetched(cache.data)
        // }
        return AsyncStream { sender in
            sender.finish()
        }
    }
}

// Correct: Logic in reducer
static func reduceInput(_ state: State, _ input: Input) -> Transition {
    case .load:
        if state.cacheValid {
            return .state(.loaded(state.cachedData))  // ✅ Pure decision
        } else {
            return .state(.loading).effect(.fetchFreshData)
        }
}
```

## Integration Patterns

### Runtime

A runtime is a `Store` that accepts only `Input`. Views send inputs; `IOResult`s stay inside the state machine.

```swift
let runtime: Runtime<Feature> = Runtimes<Feature>.make(initialState: Feature.State()) {
    Feature()._printChanges()  // the state machine itself, or any reducer wrapping it
}

runtime.send(.numberFactButtonTapped)  // an Input, not .input(...)
```

- `Runtime<SM>` is `Store<SM.State, SM.Input>`, and `Runtimes<SM>.make` creates one.
- `Runtimes` is `@MainActor`, like `Store`.

Mistakes (see Reports) go to the runtime's error reporter. Pass your own to `make`. Every state machine in the runtime, nested children included, reports to it:

```swift
struct CrashlyticsErrorReporter: StateMachineErrorReporter {
    func report(_ error: StateMachineError) async {
        Crashlytics.crashlytics().record(error: error)
    }
}

let runtime = Runtimes<Feature>.make(
    initialState: Feature.State(),
    errorReporter: .combined(.runtimeWarning, CrashlyticsErrorReporter())
) {
    Feature()
}
```

- `.runtimeWarning`, the default, reports with `reportIssue` (from Point-Free's IssueReporting, re-exported by TCA): a purple runtime warning in Xcode, a failure in tests, and a fault-level log otherwise.
- `.combined(...)` reports to each of its reporters in order.
- A `Store` or `TestStore` built without `Runtimes.make` uses `.runtimeWarning`, so in a test a mistake is a failure.

### Standard Body Implementation

The library's default `body`:

```swift
var body: some Reducer<State, Action> {
    Reduce { state, action in
        let nested = reduceNested(into: &state, action: action)  // the children first
        let own = handle(action, state: &state)
        return .merge(nested, own)
    }
}
```

### Composed with Child State Machines

Use `@ComposableStateMachine` (see State Machine Composition).

## Decorations

A decoration adds effects to a state machine's transitions, such as analytics or a trace, without the state machine knowing. Like a reducer, its `effects(for:)` is pure: it decides from the transition alone. Its `run(_:)` does the IO, as an effect.

```swift
struct FeatureAnalytics: StateMachineDecoration {
    enum Effect: Hashable, Sendable {
        case log(AnalyticsEvent)
    }

    let client: AnalyticsClient

    /// Pure: what this transition means for analytics.
    static func effects(for context: TransitionContext<Feature>) -> Set<Effect> {
        switch (context.oldState, context.event) {
        case (.loading, .ioResult(.loaded(.success))): [.log(.loadSucceeded)]
        default: []
        }
    }

    /// IO, on the main actor, in event order. Sends nothing back.
    func run(_ effect: Effect) {
        switch effect {
        case .log(let event): client.log(event)
        }
    }
}

let runtime: Runtime<Feature> = Runtimes<Feature>.make(initialState: Feature.State()) {
    Decorated(Feature(), decoration: FeatureAnalytics(client: client))
}
```

- **What it sees**: `TransitionContext` holds the `oldState`, the `event`, the transition's `changes`, and the computed `newState`. For a composed state machine, `oldState` already includes what its children did with the same event.
- **Defined transitions only**: an `.undefined` transition stays `.undefined` and gets no decoration effects. It's reported as usual, under the base's name; a trace that wants a line for it gets it from the error reporter.
- **Invisible to views and tests**: `Decorated` has the base's `State`, `Input` and `IOResult`, so `Runtime<Decorated<D>>` is `Runtime<Feature>`, and `Runtimes<Feature>.make` takes a `Decorated` in its closure. The feature's own tests keep testing `Feature`.
- **Effects**: `Decorated.IOEffect` is `.base(effect)` or `.decoration(effect)`. Base effects keep their cancel IDs. Decoration effects have none, so the base's cancels don't stop them. Reports and `effectName` name the effects they wrap.
- **Running**: `run(_:)` runs on the main actor after the transition is applied, in the order the events happened, so a trace's lines come out in order. It's synchronous: keep it short, and start a task for slow work (that task's order is its own).
- **Settings in the type**: `effects(for:)` is static, so it can't read the decoration's properties. Put settings such as a trace level in the type, for example as a generic parameter: `Trace<Feature, WithValues>`.
- **Two decorations**: `FeatureAnalytics(client: client).combined(with: Trace<Feature, NamesOnly>())`. Both see the same transitions.
- **Composition**: decorate each state machine at its own level. Decorate a child by providing it with `@NestedStateMachine`; its forwards keep naming the feature:

  ```swift
  @NestedState var map = MapFeature.State()
  // ...
  @NestedStateMachine
  var map: Decorated<MapAnalytics> {
      Decorated(MapFeature(), decoration: MapAnalytics(client: client))
  }
  ```

  A decorated composed state machine runs its children first, then its own decorated transition.
- **Testing**: test `effects(for:)` on its own, with a transition from the feature:

  ```swift
  guard case .defined(let changes) = Feature.reduce(state, event) else { return XCTFail() }
  let context = TransitionContext<Feature>(oldState: state, event: event, changes: changes)
  XCTAssertEqual(FeatureAnalytics.effects(for: context), [.log(.loadSucceeded)])
  ```

## Testing Strategy

### Pure Function Testing

```swift
func testStateTransitions() {
    // Synchronous, deterministic tests
    XCTAssertEqual(Feature.reduceInput(.idle, .load), .state(.loading).effect(.fetchData))
}
```

### IO Mocking

`runIOEffect` is an instance method, so inject the IO the feature uses and replace it in tests:

```swift
struct Feature: StateMachine {
    let fetch: @Sendable (Int) async throws -> String

    func runIOEffect(_ effect: IOEffect) -> IOResultStream {
        switch effect {
        case .fetch(let id):
            .single {
                do { return .fetched(.success(try await fetch(id))) }
                catch { return .fetched(.failure(error)) }
            }
        }
    }
}

// In tests
let store = TestStore(initialState: Feature.State()) { Feature(fetch: { _ in "stub" }) }
```

`@Dependency` works the same way. To test timing and cancellation, inject a `TestClock` and drive it from the test.

## Migration Patterns

### From TCA

```swift
// TCA Style
case .buttonTapped:
    state.isLoading = true
    return .run { send in
        do {
            let data = try await api.fetch()
            await send(.dataLoaded(data))
        } catch {
            await send(.loadFailed(error))
        }
    }

// TCA-SM Style
static func reduceInput(_ state: State, _ input: Input) -> Transition {
    case .buttonTapped:
        return .state(.loading).effect(.fetchData)
}

func runIOEffect(_ effect: IOEffect) -> IOResultStream {
    switch effect {
    case .fetchData:
        return AsyncStream { sender in
            Task {
                do {
                    let data = try await api.fetch()
                    sender.yield(.dataFetched(data))
                } catch {
                    sender.yield(.fetchFailed(error))
                }
                sender.finish()
            }
        }
    }
}
```

## Common Patterns

### Resource Validation

```swift
case .purchase:
    if state.points < cost {
        return .state(withVar(state, \.showInsufficientPointsAlert, true))
    } else {
        return .state(withVar(state, \.points, state.points - cost)).effect(.completePurchase)
    }
```

### Retry Logic

```swift
static func reduceIOResult(_ state: State, _ result: IOResult) -> Transition {
    switch (state, result) {
    case (.active(let count), .requestFailed(let error)):
        if count < 3 {
            return .state(.active(retryCount: count + 1)).effect(.retryRequest)
        } else {
            return .state(.failed(error, retryCount: count))
        }
    }
}
```

## Architectural Trade-offs

**Enforce Through Types**:

- Static methods prevent dependency access in pure functions
- The transition value prevents effect execution during state calculation, and its builders fix the order of cancels, state and effects at compile time
- IOResult wrapping makes error handling deterministic

**Concurrency Model**:

- The effects of one transition start together; sequences go through state, not effect combinators
- Cancellation is explicit: by cancel ID, before the state change
- Background operations tracked in State or instance variables

**When to Use**:

- Complex state machines with clear phases
- Business logic requiring high testability
- Systems where maintenance cost > initial development speed

**When to Avoid**:

- Simple UI-only features
- Prototypes requiring rapid iteration
- Features primarily about TCA child composition
