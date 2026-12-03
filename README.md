# TCA-SM: State Machine Extension for The Composable Architecture

[한국어](README.ko.md)

## Overview

TCA-SM enforces functional core/imperative shell architecture through type-level constraints in The Composable Architecture. It physically separates pure state transitions from IO effects, making architectural violations impossible rather than merely discouraged.

## Requirements

- Swift 6.1 or later (Xcode 16.3 or later). The package builds in the Swift 6 language mode.
- iOS 16, macOS 13, tvOS 16 or watchOS 9 or later.
- The Composable Architecture 1.26.1 or later.
- swift-case-paths 1.7.1 or later.
- swift-syntax 600.0.0 up to, but not including, 605.0.0.

## Core Architecture

### StateMachine Protocol

```swift
protocol StateMachine : Reducer
where Action == StateMachineEvent<Input, IOResult>, IOEffect.CancelID == CancelID {
    associatedtype Input : Sendable
    associatedtype IOEffect : Sendable & Hashable & CancelableByID
    associatedtype IOResult : Sendable
    associatedtype CancelID : Hashable & Sendable

    typealias Transition = StateMachineTransition<State, IOEffect, CancelID>

    static func reduceInput(_ state: State, _ input: Input) -> Transition
    static func reduceIOResult(_ state: State, _ ioResult: IOResult) -> Transition
    func runIOEffect(_ ioEffect: IOEffect) -> IOEffectJob<IOResult>
}
```

**Architectural Constraints**:

- **Static reduce methods**: Enforce purity—no access to dependencies or instance state
- **Instance runIOEffect**: Enables dependency injection for side effects
- **IO jobs**: `runIOEffect` describes the work; the runtime starts it later, in the effect's own task (see IO Jobs)
- **Transition value**: Reducers describe what should happen; `apply` runs it. State calculation never executes effects

### Why Static vs Instance Methods

```swift
struct MyFeature : StateMachine {
    @Dependency(\.locationManager) var locationManager  // Available in runIOEffect
    let apiService: any APIService                      // Available in runIOEffect

    // Static = pure, no dependencies access
    static func reduceInput(_ state: State, _ input: Input) -> Transition { ... }

    // Instance = can access dependencies for side effects
    func runIOEffect(_ ioEffect: IOEffect) -> IOEffectJob<IOResult> {
        .value { .fetched(await apiService.fetchData()) }  // ✅ Can access instance properties
    }
}
```

### IO Jobs

`runIOEffect` returns an `IOEffectJob`: a description of the work, not the work itself. The runtime starts it when it runs the effect, in the effect's own task, after the transition's cancels. Nothing runs while a transition is applied, and cancelling the effect cancels that task.

| Job | The closure | Results |
|-----|-------------|---------|
| `.value { … }` | returns its result | one |
| `.stream { send in … }` | calls `await send(result)` for each | any number, until it returns or is cancelled |
| `.run { … }` | does its work | none |

```swift
func runIOEffect(_ ioEffect: IOEffect) -> IOEffectJob<IOResult> {
    switch ioEffect {
    case .fetch(let id):
        .value { .fetched(await TaskResult { try await api.fetch(id) }) }
    case .observeEvents:
        .stream { send in
            for await event in events { await send(.received(event)) }
        }
    case .log(let message):
        .run { await logger.log(message) }
    }
}
```

- Results sent after the effect is cancelled are dropped.
- A state machine without effects (`IOEffect == Never`) gets `runIOEffect` for free, and one without results (`IOResult == Never`) gets `reduceIOResult`.
- Start nothing in `runIOEffect` outside the job's closure: that code runs while the transition is applied.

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

Effects of different events start in no guaranteed order. Each effect runs in its own task, and Swift does not promise that tasks start in the order they were created. Inputs from user taps arrive in separate turns, so their effects start well apart. It matters when events come together: two sends in one main-actor turn, or results arriving at once, such as two effects that finish together or a stream that yields several results. An input that depends on an earlier input's effects having started, or having been cancelled, must be sent in a later turn.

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

None of them includes associated values, which can hold personal data. An enum with a custom description (`CustomStringConvertible`) gives its type name for a case without associated values, because Swift offers no other way to read that case's name.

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

The generated members, here and from `@ComposableStateMachine`, take the struct's access: its own `public` or `package`, or, without a modifier of its own, that of the extension it is declared in (`public extension Namespace { @StateMachine struct Feature … }` is public).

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
    func runIOEffect(_ ioEffect: IOEffect) -> IOEffectJob<IOResult> {
        switch ioEffect {
        case .fetchData:
            .value { .dataResult(.success("data")) }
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
1. **body** - `NestedStateMachine` reducers for each child feature, followed by the parent's own `Reduce`, which uses the library's `reduce` and `apply`
2. **Effect mapping** - Child effects are automatically mapped to parent IOResults

```swift
// Generated by @ComposableStateMachine
@ReducerBuilder<State, Action>
var body: some Reducer<State, Action> {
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

    Reduce { state, action in
        handle(action, state: &state)
    }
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

`@ComposableStateMachine` generates a `NestedReducer` for the child. Without the macro, write it in `body`, before the parent's own `Reduce`:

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

### Macro Orthogonality

The macros are independent. Each generates different members:

| Macro | Purpose | Generates | Can Use Alone |
|-------|---------|-----------|---------------|
| `@StateMachine` | Action typealias | `Action` | ✅ Yes |
| `@ComposableStateMachine` | State machine composition (nesting children) | `body` | ✅ Yes |

**Nested children with parent effects**: write the parent's `runIOEffect` by hand, as in the example above.

```swift
@StateMachine                // Generates Action typealias
@ComposableStateMachine      // Generates body (child reducers + parent Reduce)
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

func runIOEffect(_ effect: IOEffect) -> IOEffectJob<IOResult> {
    switch effect {
    case let .authenticate(username, password):
        // Pure IO: execute the request and surface the outcome, no branching
        .value {
            do { return .loginResponse(.success(try await api.login(username, password))) }
            catch { return .loginResponse(.failure(.network(error))) }
        }
    case let .fetchProfile(token):
        .value {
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
func runIOEffect(_ effect: IOEffect) throws -> IOEffectJob<IOResult>  // ❌
```

### 5. Decision Logic in Reducers

```swift
// Wrong: Logic in IO
func runIOEffect(_ effect: IOEffect) -> IOEffectJob<IOResult> {
    switch effect {
    case .fetchData(let useCache):
        .stream { send in
            if useCache && cache.hasData {  // ❌ Decision in IO
                await send(.dataFetched(cache.data))
            }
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
let runtime = Runtimes.make(Feature(), initialState: Feature.State())  // a Runtime<Feature>

runtime.send(.numberFactButtonTapped)  // an Input, not .input(...)
```

- `Runtime<SM>` is `Store<SM.State, SM.Input>`, and `Runtimes.make` creates one. `SM` is inferred from the state machine you pass.
- The state machine is an `@autoclosure`: it is built inside the prepared dependencies (`withDependencies:`), as TCA's `Store` builds its reducer.
- `make` takes the state machine itself, not a reducer wrapping it. To trace transitions, use a decoration (see Decorations).
- `Runtimes` is `@MainActor`, like `Store`.

Mistakes (see Reports) go to the runtime's error reporter. Pass your own to `make`. Every state machine in the runtime, nested children included, reports to it:

```swift
struct CrashlyticsErrorReporter: StateMachineErrorReporter {
    func report(_ error: StateMachineError) async {
        Crashlytics.crashlytics().record(error: error)
    }
}

let runtime = Runtimes.make(
    Feature(),
    initialState: Feature.State(),
    errorReporter: .combined(.runtimeWarning, CrashlyticsErrorReporter())
)
```

- `.runtimeWarning`, the default, reports with `reportIssue` (from Point-Free's IssueReporting, re-exported by TCA): a purple runtime warning in Xcode, a failure in tests, and a fault-level log otherwise.
- `.combined(...)` reports to each of its reporters in order.
- A `Store` or `TestStore` built without `Runtimes.make` uses `.runtimeWarning`, so in a test a mistake is a failure. It has no decorations.

### Standard Body Implementation

```swift
var body: some Reducer<State, Action> {
    Reduce { state, action in
        handle(action, state: &state)
    }
}
```

### Composed with Child State Machines

Use `@ComposableStateMachine` (see State Machine Composition).

## Decorations

A decoration adds effects to a state machine's transitions, such as analytics or a trace, without the state machine knowing. Like a reducer, its `effects(for:)` is pure: it decides from the transition alone. Its `run(_:)` does the IO, as an ordinary effect. Decorations belong to a runtime:

```swift
struct FeatureAnalytics: StateMachineDecoration {
    enum DecorationEffect: Hashable, Sendable {
        case log(AnalyticsEvent)
    }

    let client: AnalyticsClient

    /// Pure: what this transition means for analytics.
    static func effects(for context: TransitionContext<Feature>) -> Set<DecorationEffect> {
        switch (context.oldState, context.event) {
        case (.loading, .ioResult(.loaded(.success))): [.log(.loadSucceeded)]
        default: []
        }
    }

    /// IO, as an ordinary effect. Sends nothing back.
    func run(_ effect: DecorationEffect) async {
        switch effect {
        case .log(let event): client.log(event)
        }
    }
}

let runtime = Runtimes.make(
    Feature(),
    initialState: Feature.State(),
    decorations: [FeatureAnalytics(client: client), MapAnalytics(client: client)]
)
```

- **Where they apply**: each decoration applies to every state machine of its `Base` type in the runtime, nested children included. `apply` asks the runtime's decorations for each defined transition, the same way it reports mistakes. A decoration whose `Base` never runs in the runtime does nothing.
- **What it sees**: `TransitionContext` holds the `oldState`, the `event`, the transition's `changes`, and the computed `newState`. For a composed state machine, `oldState` already includes what its children did with the same event; each child's own transitions go to the child's decorations.
- **Defined transitions only**: an `.undefined` transition gets no decoration effects. It's reported as usual; a trace that wants a line for it gets it from the error reporter.
- **Invisible to views and tests**: the state machine doesn't change, so its views and its own tests stay as they are. A `Store` or `TestStore` built without `Runtimes.make` has no decorations.
- **Effects**: decoration effects have no cancel ID, so the state machine's cancels don't stop them. They send nothing back.
- **Running**: `run(_:)` is an ordinary effect. It runs after the transition is applied, off the main actor, and may do I/O. Like any effects of different events, the decoration effects of events that come together may start in either order (see Cancellation), so a trace's lines can swap in a burst.
- **Settings in the type**: `effects(for:)` is static, so it can't read the decoration's properties. Put settings such as a trace level in the type, for example as a generic parameter: `Trace<Feature, WithValues>`.
- **Testing**: test `effects(for:)` on its own, with a transition from the state machine:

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

    func runIOEffect(_ effect: IOEffect) -> IOEffectJob<IOResult> {
        switch effect {
        case .fetch(let id):
            .value {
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

func runIOEffect(_ effect: IOEffect) -> IOEffectJob<IOResult> {
    switch effect {
    case .fetchData:
        .value {
            do { return .dataFetched(try await api.fetch()) }
            catch { return .fetchFailed(error) }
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
