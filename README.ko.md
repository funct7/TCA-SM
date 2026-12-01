# TCA-SM: The Composable Architecture를 위한 상태 머신(State Machine) 확장

[English](README.md)

## 개요 (Overview)

TCA-SM은 The Composable Architecture 내에서 타입 레벨 제약(type-level constraints)을 통해 **함수형 코어/명령형 셸(functional core/imperative shell)** 아키텍처를 강제합니다. 이는 순수한 상태 전이(pure state transitions)와 IO 이펙트(IO effects)를 물리적으로 분리하여, 아키텍처 위반을 단순히 권장하지 않는 수준을 넘어 불가능하게 만듭니다.

## 핵심 아키텍처 (Core Architecture)

### StateMachine 프로토콜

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

    // 기본값: 자식 없음. @ComposableStateMachine이 생성합니다.
    func reduceNested(into state: inout State, action: Action) -> Effect<Action>
}
```

**아키텍처 제약 사항 (Architectural Constraints)**:

- **정적(Static) reduce 메서드**: 순수성(purity)을 강제합니다. 의존성(dependency)이나 인스턴스 상태에 접근할 수 없습니다.
- **인스턴스(Instance) runIOEffect**: 사이드 이펙트(side effects)를 위한 의존성 주입(dependency injection)을 가능하게 합니다.
- **Transition 값**: 리듀서는 무엇이 일어나야 하는지 기술하고, `apply`가 이를 실행합니다. 상태 계산 중에는 이펙트가 실행되지 않습니다.
- **자식이 먼저**: 기본 `body`는 `reduceNested`(중첩된 자식들)를 먼저 실행하고, 자식들이 바꾼 상태에 상태 머신 자신의 전이를 실행합니다.

### 왜 정적 메서드 대 인스턴스 메서드인가 (Why Static vs Instance Methods)

```swift
struct MyFeature : StateMachine {
    @Dependency(\.locationManager) var locationManager  // runIOEffect에서 사용 가능
    let apiService: any APIService                      // runIOEffect에서 사용 가능

    // Static = 순수함(pure), 의존성 접근 불가
    static func reduceInput(_ state: State, _ input: Input) -> Transition { ... }

    // Instance = 사이드 이펙트를 위해 의존성 접근 가능
    func runIOEffect(_ ioEffect: IOEffect) -> IOResultStream {
        AsyncStream { sender in
            Task {
                _ = await apiService.fetchData()  // ✅ 인스턴스 프로퍼티 접근 가능
                sender.finish()
            }
        }
    }
}
```

## 액션 (Actions)

상태 머신의 `Action`은 항상 `StateMachineEvent<Input, IOResult>`이며, `@StateMachine`이 선언합니다:

```swift
@CasePathable
@dynamicMemberLookup
public enum StateMachineEvent<Input, IOResult> {
    case input(Input)        // 외부에서: 뷰 또는 부모
    case ioResult(IOResult)  // 상태 머신의 이펙트에서
}
```

`@CasePathable`이므로 `\.input`과 `\.ioResult`는 케이스 키 패스입니다. 런타임은 `\.input`으로 스코프하므로 입력만 받습니다.

## 전이 (Transitions)

리듀서는 `Transition`을 반환합니다. `.undefined`이거나, 적용할 변경 사항입니다. 변경 사항은 정해진 순서로 적용되며, 전이도 같은 순서로 작성합니다:

1. 주어진 취소 ID들을 **취소(cancel)**
2. **상태 교체**
3. **이펙트 시작** (모두 함께)

```swift
.identity                                            // 변경 없음
.undefined                                           // 일어날 수 없음; .identity처럼 적용됨
.state(next)
.effect(.fetch(id))
.effect(.toast(message), .fetch(id))                 // 여러 이펙트를 함께 시작
.state(next).effect(.fetch(id))
.cancel(.timer)
.cancel(.timer).state(next)
.cancel(.timer).effect(.fetch(id))
.cancel(.timer, .polling).state(next).effect(.fetch(id))
.cancel(isVisible ? .tooltip : nil).state(next)      // nil ID는 건너뜀
```

각 부분은 선택 사항이지만, 순서는 컴파일러가 고정합니다. 순서를 어기거나 같은 부분을 두 번 쓰면 이유를 알려주는 컴파일 에러가 납니다:

```swift
.effect(.fetch(id)).state(next)   // error: 'state' is unavailable: write .state(...) before .effect(...), and only once
.state(next).cancel(.timer)       // error: 'cancel' is unavailable: write .cancel(...) first: cancels run before the state change and effects
```

`State`가 `Equatable`이면 Transition도 `Equatable`입니다. 이펙트와 취소 ID는 집합(set)입니다. 동등성 비교에서 순서는 상관없으며, 한 전이의 이펙트들이 시작되는 순서는 정해져 있지 않습니다. 리듀서 테스트는 값 전체를 비교합니다:

```swift
XCTAssertEqual(Feature.reduceInput(.idle, .load), .state(.loading).effect(.fetchData))
```

### 취소 (Cancellation)

이펙트는 취소 ID를 선언하면 취소할 수 있게 됩니다. `IOEffect`는 `CancelableByID`를 준수합니다:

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

취소가 없는 기능은 `typealias CancelID = Never`를 선언하며, 그 `IOEffect`는 `cancelID`를 따로 구현하지 않아도 됩니다.

취소는 명시적입니다. 상태 변경만으로는 아무것도 취소되지 않습니다:

```swift
case (.loading, .search(let query)):
    // 진행 중인 검색을 취소한 뒤, 같은 ID로 새 검색을 시작
    .cancel(.search).state(.loading(query: query)).effect(.search(query))
```

같은 메인 액터 턴에 보낸 두 액션은 TCA의 타이밍 예외 상황입니다. 첫 액션이 이펙트를 시작하고 두 번째 액션이 그 ID를 취소해도 이펙트가 실행될 수 있습니다. TCA는 `.run` 이펙트의 취소 ID를 그 태스크가 시작될 때, 즉 턴이 끝난 뒤에 등록하지만, 취소는 즉시 실행되기 때문입니다. 순수 TCA도 똑같이 동작하며, `TestStore`에서는 `await store.send`가 매번 이펙트를 시작시키므로 드러나지 않습니다. 취소된 이펙트의 결과가 이렇게 도착할 수 있다면, `reduceIOResult`에서 상태를 확인해 더 이상 기다리지 않는 결과에는 `.identity`를 반환하십시오.

### 이펙트의 순차 실행 (Sequences of Effects)

한 전이의 이펙트들은 함께 시작합니다. `merge`/`concat` 조합기는 없습니다. 순차 실행은 다음 두 가지 중 하나로 작성합니다:

- **단계 사이에 판단이 없는 경우**: 하나의 `IOEffect` 케이스로 만들고, `runIOEffect`의 해당 분기에서 단계를 순서대로 수행합니다. 중간에 여러 `IOResult`를 내보낼 수 있으며, 하나의 단위로 취소됩니다.
- **단계 사이에 판단이 있는 경우**: 첫 단계의 결과를 `IOResult`로 반환하고, 그 시점의 상태를 바탕으로 `reduceIOResult`에서 다음 단계를 시작합니다.

### 보고 (Reports)

두 가지 실수는 런타임의 에러 리포터로 보고됩니다(런타임 참고):

| 실수 | 적용 방식 | 설명 예 |
|------|-----------|---------|
| `.undefined` 전이 | `.identity`처럼 적용 | `Undefined transition in App.Feature: state loading, input cancel` |
| 하나의 `.effect(...)`에 같은 이펙트를 두 번 나열 | 이펙트는 한 번만 시작 | `Duplicate effect in App.Feature: state idle, input refresh, effect fetch` |

각 보고는 `StateMachineError`이며, 실수의 종류(`kind`)와 `feature`, `state`, `event`(및 중복된 이펙트)의 케이스 이름을 담습니다. 연관 값(associated value)은 절대 담지 않습니다. 상태, 입력, 이펙트에는 개인정보가 들어 있을 수 있기 때문입니다. `CustomNSError`이기도 하므로(도메인 `StateMachine.StateMachineError`, 정의되지 않은 전이는 코드 1, 중복 이펙트는 코드 2, 케이스 이름은 `userInfo`에 담김), Crashlytics처럼 `NSError`를 받는 리포터는 종류별로 묶어 볼 수 있습니다.

`apply(_:for:to:)`가 리포터를 호출하는 이펙트로 보고하므로, 런타임에 적용되는 모든 전이는 직접 작성한 `body`에서도 검사됩니다. 전이를 만들거나, 리듀서 테스트처럼 `reduceInput`, `reduceIOResult`, `reduce(_:_:)`를 직접 호출하면 아무것도 보고되지 않으므로, 테스트에서 `== .undefined`를 단언할 수 있습니다.

전이는 중복된 이펙트를 `Changes.duplicateEffects`에 기록하며, 이 값은 동등성 비교에 포함됩니다. 리듀서가 `.fetch(id)`를 두 번 나열했다면 `.effect(.fetch(id))`를 기대하는 리듀서 테스트는 실패합니다.

### 케이스 이름 (Case Names)

보고는 값이 아니라 케이스 이름만 담습니다. 같은 이름을 로그와 트레이스에서 쓸 수 있도록 공개합니다:

| 함수 | 예 |
|------|----|
| `Feature.stateName(state)` | `loading`. 구조체 상태는 타입 이름 `State`를 돌려줍니다 |
| `Feature.eventName(event)` | `input cancel`, `ioResult loaded` |
| `Feature.effectName(effect)` | `fetch` |
| `Feature.cancelIDName(cancelID)` | `search` |
| `StateMachineNames.caseName(of: value)` | 모든 열거형 값. 예를 들어 합성된 상태의 필드: `StateMachineNames.caseName(of: state.mode)` |

어느 것도 연관 값을 담지 않습니다. 연관 값에는 개인정보가 있을 수 있기 때문입니다. 데코레이션된 상태 머신의 이펙트는 감싼 이펙트의 이름을 씁니다("데코레이션" 참고).

## 매크로 (Macros)

### @StateMachine 매크로

`@StateMachine` 매크로는 Action 타입 별칭(typealias)을 자동으로 생성합니다:

```swift
@StateMachine
struct MyFeature: StateMachine {
    struct State { ... }
    enum Input { ... }
    enum IOResult { ... }
    // 다음이 필요 없음: typealias Action = StateMachineEvent<Input, IOResult>
}
```

**생성된 코드**:
```swift
typealias Action = StateMachineEvent<Input, IOResult>
```

## 상태 머신 합성 (State Machine Composition)

### ComposableStateMachine 매크로

`@ComposableStateMachine` 매크로는 중첩된 액션 케이스 없이 자식 상태 머신들의 깔끔하고 평탄한(flat) 합성을 가능하게 합니다. 부모 `Input`/`IOResult` 케이스를 자식에게 자동으로 전달(forward)하면서 이펙트 전파를 보존하는 `NestedStateMachine` 리듀서를 생성합니다.

**주요 이점**:
- 평탄한 `Input` 열거형 - `.counter(.input(.incrementTapped))`와 같은 중첩 없음
- 자식에서 부모로의 자동 이펙트 전파
- `@Forward` 마커를 통한 타입 안전한 포워딩
- 깔끔한 뷰 코드: `store.send(.counterIncrement)`

**기본 사용법**:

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

        // 연관 값(Associated values)은 자동으로 전달됨
        @Forward(PresetsFeature.Input.saveButtonTapped)
        case presetsSave(count: Int, fact: String)
    }

    typealias CancelID = Never

    enum IOEffect: Sendable, Hashable, CancelableByID {
        case fetchData
    }

    enum IOResult: Sendable {
        case dataResult(TaskResult<String>)

        // 전체 열거형 포워딩 - 모든 자식 IOResult를 받음
        @Forward(PresetsFeature.IOResult.self)
        case presetsResult(PresetsFeature.IOResult)
    }

    static func reduceInput(_ state: State, _ input: Input) -> Transition {
        switch input {
        case .parentButtonTapped:
            .effect(.fetchData)
        case .counterIncrement, .counterDecrement:
            .identity  // CounterFeature로 자동 전달됨
        case .presetsLoad, .presetsSave:
            .identity  // PresetsFeature로 자동 전달됨
        }
    }

    static func reduceIOResult(_ state: State, _ ioResult: IOResult) -> Transition {
        switch ioResult {
        case .dataResult(.success(let data)):
            .state(withVar(state, \.parentData, data))
        case .dataResult(.failure):
            .identity
        case .presetsResult:
            .identity  // PresetsFeature로 자동 전달됨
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

예제는 패키지에 포함되지 않은 작은 헬퍼 `withVar`를 사용합니다. 값의 프로퍼티 하나를 바꾼 복사본을 반환합니다:

```swift
func withVar<Value, Field>(_ value: Value, _ keyPath: WritableKeyPath<Value, Field>, _ newValue: Field) -> Value {
    var copy = value
    copy[keyPath: keyPath] = newValue
    return copy
}
```

**뷰 사용법** - 깔끔하고 평탄한 API:

```swift
struct ParentView: View {
    let store: Runtime<ParentFeature>

    var body: some View {
        Form {
            // 중첩된 액션 케이스 없음!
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

### 마커 (Markers)

**@NestedState** - 자식 기능의 상태를 포함하는 State 프로퍼티를 표시:

```swift
struct State {
    @NestedState var counter: CounterFeature.State
    @NestedState var presets: PresetsFeature.State
}
```

이니셜라이저와 함께 타입 추론 작동:
```swift
@NestedState var counter = CounterFeature.State()  // ✅ 추론됨
@NestedState var counter: CounterFeature.State    // ✅ 명시적
```

타입은 자식의 상태인 `FeatureName.State`여야 합니다. 옵셔널이나 배열 자식 상태(`CounterFeature.State?`, `[CounterFeature.State]`), 또는 타입을 드러내지 않는 이니셜라이저(`= makeCounterState()`)는 중첩할 수 없으므로 해당 프로퍼티에서 컴파일 에러가 납니다.

**@NestedStateMachine** - 자식 상태 머신을 제공하는 부모 프로퍼티를 표시합니다. 같은 이름의 `@NestedState` 프로퍼티와 짝을 이룹니다. 자식이 이니셜라이저로 서비스를 받을 때 사용합니다:

```swift
struct State {
    @NestedState var presets = PresetsFeature.State()
}

let appStorage: AppStorageClient

@NestedStateMachine
var presets: PresetsFeature { PresetsFeature(appStorage: appStorage) }
```

- 이 프로퍼티가 없는 자식은 `Child()`로 생성됩니다.
- 프로퍼티의 타입이 자식의 타입입니다. 기능의 `State`, `Action`, `IOResult`를 그대로 갖는다면 기능을 감싸는 상태 머신이어도 됩니다.
- 같은 이름의 `@NestedState`가 없는 `@NestedStateMachine` 프로퍼티는 컴파일 에러입니다.

**@Forward** - 자식에게 전달할 Input/IOResult 케이스를 표시합니다.

입력 포워딩은 선택 사항입니다. 부모는 노출하고 싶은 자식 입력만 전달합니다. 결과 포워딩은 그렇지 않습니다. 자식의 모든 `IOResult` 케이스를 케이스별로, 또는 하나의 전체 열거형 포워딩(`@Forward(Child.IOResult.self)`)으로 전달해야 하며, 그렇지 않으면 부모가 컴파일되지 않습니다.

```swift
enum Input {
    // 연관 값 없음
    @Forward(CounterFeature.Input.incrementTapped)
    case counterIncrement

    // 연관 값 있음 - 레이블 보존됨
    @Forward(PresetsFeature.Input.saveButtonTapped)
    case presetsSave(count: Int, fact: String)
}

enum IOResult {
    // 전체 열거형 포워딩 - 모든 자식 IOResult를 받음
    @Forward(PresetsFeature.IOResult.self)
    case presetsResult(PresetsFeature.IOResult)
}
```

`IOResult` 케이스는 자식의 `Input`으로도 전달할 수 있습니다. 그러면 부모 자신의 이펙트가 낸 결과가 자식에게 Input으로 들어갑니다. 부모는 자식에게 액션을 보낼 수 없으므로, 이것이 부모가 중첩된 상태 머신에게 명령하는 방법입니다. 이런 케이스는 자식의 결과가 아니므로 자식 결과 전달에는 포함되지 않습니다.

```swift
enum IOResult {
    // 이 기능 자신의 IO 결과를 PresetsFeature의 `saveButtonTapped` 입력으로 전달
    @Forward(PresetsFeature.Input.saveButtonTapped)
    case presetPicked(count: Int, fact: String)
}
```

### 생성된 코드 (Generated Code)

매크로가 생성하는 것:
1. **reduceNested** - 각 자식 기능에 대한 `NestedStateMachine` 리듀서를 담은 private 프로퍼티 `_nestedReducers`를 실행합니다. 기본 `body`가 이를 먼저 실행하고, 자식들이 바꾼 상태에 부모 자신의 전이를 실행합니다
2. **이펙트 매핑** - 자식 이펙트가 부모 IOResult로 자동 매핑됨

```swift
// @ComposableStateMachine이 생성함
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
        },  // 비어 있음: CounterFeature는 IOResult가 없음 (IOResult == Never)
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

케이스 단위 전달이 있으면 `fromChildIOResult`는 `default` 없는 `switch`입니다. 부모가 전달하지 않는 자식 `IOResult` 케이스가 있으면 `switch must be exhaustive` 컴파일 에러가 나며, 누락된 케이스가 함께 표시됩니다. 열거형 전체 전달은 모든 결과를 받습니다. 단독으로 쓰면 식 하나가 되고, 케이스 단위 전달과 함께 쓰면 `switch`의 마지막 케이스가 됩니다. 결과가 없는 자식(`IOResult == Never`)은 빈 클로저가 됩니다. 자식에게 결과가 있는데 하나도 전달하지 않으면 그 빈 클로저가 컴파일되지 않습니다(`missing return`).

`@NestedStateMachine` 프로퍼티가 제공하는 자식은 `child: { presets }`로 생성되며, 프로퍼티의 타입이 자식의 타입이 됩니다.

### NestedStateMachine 리듀서

`NestedStateMachine`은 TCA의 `Scope` + CasePaths 패턴 없이 합성을 가능하게 하는 런타임 컴포넌트입니다:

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
        // TCA의 Scope와 같은 방식으로 자식의 body 전체를 실행
        let childEffect = child()._reduce(into: &state[keyPath: statePath], action: childAction)
        // 상태 머신의 이펙트는 IOResult만 보내며, 각각 부모 IOResult로 돌아감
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

**주요 속성**:
- **양방향 매핑**: `toChildAction`은 부모 액션을 자식에게 전달하고, `fromChildIOResult`는 자식의 각 IOResult를 부모 IOResult로 매핑합니다.
- **양쪽 모두 상태 머신**: `NestedStateMachine<Parent, Child>`는 부모와 자식 상태 머신 타입을 받으므로, 결과는 IOResult에서 IOResult로 매핑됩니다.
- **이펙트 전파**: 자식 이펙트(IOResults)가 부모에게 자동으로 전파됩니다.
- **자식의 body 전체가 실행됨**: 자식 자신의 중첩된 자식들, `_printChanges()` 같은 래퍼, 그리고 자식의 `undefined` 보고가 모두 동작합니다.
- **케이스 패스 불필요**: TCA의 리플렉션 기반 라우팅 대신 일반 switch 문을 사용합니다.
- **자식의 모든 결과는 돌아와야 함**: 자식의 `IOResult`는 자식이 시작한 이펙트에 대한 응답이므로, 부모를 거쳐 자식의 `reduceIOResult`에 도달해야 합니다. `@ComposableStateMachine`에서는 자식의 `IOResult` 케이스를 모두 전달하지 않는 부모는 컴파일되지 않습니다(`switch must be exhaustive`, 누락된 케이스 표시). 결과가 없는 자식(`IOResult == Never`)은 전달이 필요 없습니다. `fromChildIOResult`는 자식의 모든 IOResult에 대해 부모 IOResult를 반환하므로, 직접 작성한 `NestedStateMachine`도 결과를 버릴 수 없습니다.
- **자식의 이펙트는 IOResult만 보냄**: 이펙트가 보내는 액션은 IOResult이므로, 이펙트에서 `Input`을 보내는 중첩된 자식은 자식과 케이스를 알려주는 메시지와 함께 앱을 중단시킵니다. 이는 직접 작성한 `body`에서만 일어날 수 있습니다. 예를 들어 일반 TCA 리듀서를 Input 케이스에 대한 `Scope`로 조합한 경우이며, 대신 `NestedReducer`로 조합하십시오("일반 TCA 리듀서 자식" 참고).

### 일반 TCA 리듀서 자식 (Plain TCA Reducer Children)

`NestedReducer`는 `.delegate(…)` 액션을 가진 지도 뷰 리듀서 같은 일반 TCA 리듀서를 상태 머신의 자식으로 실행합니다. 자식 액션이 부모에서 어디에 속하는지는 케이스가 아니라 출처로 정해집니다:

- 뷰가 보내거나 부모가 전달해 자식에게 들어가는 액션은 부모의 `Input`입니다.
- 자식의 이펙트가 보내는 액션은 부모의 `IOResult`입니다. 상태 머신 자식의 결과와 같은 경로로 다시 자식에게 들어갑니다.

따라서 뷰가 보낸 `.delegate(…)`는 Input이고, 이펙트에서 `.send(.delegate(…))`로 보낸 것은 IOResult입니다. 부모는 자식의 상태를 `@NestedState`로 표시하고, Input과 IOResult 각각의 케이스에서 자식의 `Action` 전체를 전달합니다:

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
        case map(MapReducer.Action)      // 자식에게 들어가는 액션
    }

    enum IOResult {
        @Forward(MapReducer.Action.self)
        case map(MapReducer.Action)      // 자식의 이펙트가 보내는 액션
    }

    static func reduceInput(_ state: State, _ input: Input) -> Transition {
        switch input {
        case .map(.delegate(.poiTapped(let id))): .state(withVar(state, \.selectedPOI, id))
        case .map: .identity             // 나머지는 자식이 처리
        }
    }
}
```

`@ComposableStateMachine`은 자식을 위한 `NestedReducer`를 생성합니다. 매크로 없이 쓰려면 `reduceNested`에 나열합니다("매크로 없이 합성하기" 참고):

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

- `IOResult` 전달은 필수입니다. 자식의 이펙트가 보내는 액션이 도착하는 곳이기 때문입니다. `Input` 전달은 선택입니다.
- 자식의 `Action` 전체(`MapReducer.Action.self`)만 전달할 수 있습니다. 이렇게 전달된 자식은 일반 리듀서이므로 상태 머신으로 함께 전달할 수 없고, `@NestedStateMachine` 프로퍼티가 아니라 `MapReducer()`로 생성됩니다.
- 뷰는 `runtime.scope(state: \.map, action: \.map)`으로 런타임을 통해 자식을 구동합니다. 그래서 `Input`은 `@CasePathable`입니다.
- 부모는 자식에게 액션을 보낼 수 없습니다. 자식에게 명령하려면 전이에서 자식의 상태를 바꾸거나, 결과가 `.map(command)`인 이펙트를 시작합니다. 그 결과는 IOResult이므로 자식에게 들어갑니다.
- `Input`과 `IOResult`가 `Sendable`이어야 하므로 자식의 `Action`도 `Sendable`이어야 합니다.

### 매크로 없이 합성하기 (Composing Without the Macro)

자식들로 `reduceNested`를 구현합니다. 기본 `body`가 이를 먼저 실행하고, 그다음 부모 자신의 전이를 실행합니다:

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

자식들을 `Reduce { handle(action, state: &state) }`보다 앞에 나열한 직접 작성한 `body`도 동작하지만, 데코레이션할 수 없습니다. `Decorated`는 base의 `body`가 아니라 `reduceNested`를 실행하기 때문입니다.

### 매크로 직교성 (Macro Orthogonality)

매크로들은 서로 독립적입니다. 각각 다른 멤버를 생성합니다:

| 매크로 | 목적 | 생성하는 것 | 단독 사용 가능 |
|-------|---------|-----------|---------------|
| `@StateMachine` | Action 타입 별칭 | `Action` | ✅ 예 |
| `@ComposableStateMachine` | 상태 머신 합성 (자식 중첩) | `reduceNested`, `_nestedReducers` | ✅ 예 |

**부모 이펙트가 있는 중첩 자식**: 위 예제처럼 부모의 `runIOEffect`를 직접 작성합니다.

```swift
@StateMachine                // Action 타입 별칭 생성
@ComposableStateMachine      // reduceNested 생성 (자식 리듀서)
struct Feature: StateMachine {
    // ... @NestedState로 중첩된 자식들
    enum IOEffect { case fetchData }
    // ... runIOEffect가 IOEffect를 switch로 분기
}
```

**부모 이펙트가 없는 중첩 자식**:

```swift
@StateMachine
@ComposableStateMachine
struct Feature: StateMachine {
    typealias IOEffect = Never  // 부모 이펙트 없음
    // ... 중첩된 자식들이 부모로 전달
}
```

## 주요 설계 원칙 (Key Design Principles)

### 1. 이펙트 추상화 (Effect Abstraction)

구현 세부 사항을 의미론적 경계 뒤로 추상화합니다. IO 러너(runners)는 의사결정 없이 사이드 이펙트를 수행하고 결과를 `IOResult` 값으로 표출합니다:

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
        // 순수 IO: 요청을 실행하고 결과를 표출, 분기 없음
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

로그인에 성공했을 때만 프로필을 가져오는 것은 판단이므로 `reduceIOResult`에 속합니다. `.loginResponse(.success(token))`은 `.state(...).effect(.fetchProfile(token))`을 반환합니다. "이펙트의 순차 실행"을 참고하십시오.

### 2. 명시적 취소 (Explicit Cancellation)

상태를 벗어나도 그 상태의 이펙트는 취소되지 않습니다. 상태를 벗어나는 전이가 무엇을 취소할지 명시합니다:

```swift
static func reduceInput(_ state: State, _ input: Input) -> Transition {
    switch (state, input) {
    case (.loading, .search(let newQuery)):
        // 새 검색을 시작하기 전에 이전 검색을 취소
        .cancel(.search).state(.loading(query: newQuery)).effect(.search(newQuery))
    }
}
```

### 3. 상태 단계로서의 다중 스텝 작업 (Multi-Step Operations as State Phases)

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

### 4. 결정론적 에러 처리 (Deterministic Error Handling)

모든 에러는 IOResult를 통해 흐릅니다:

```swift
enum IOResult {
    case dataLoaded(Result<Data, NetworkError>)
    case userSaved(Result<Void, DatabaseError>)
}

// 절대 금지:
func runIOEffect(_ effect: IOEffect) throws -> IOResultStream  // ❌
```

### 5. 리듀서 내의 의사결정 로직 (Decision Logic in Reducers)

```swift
// 틀림: IO 내에 로직 존재
func runIOEffect(_ effect: IOEffect) -> IOResultStream {
    switch effect {
    case .fetchData(let useCache):
        // if useCache && cache.hasData {  // ❌ IO 내의 의사결정
        //     yield .dataFetched(cache.data)
        // }
        return AsyncStream { sender in
            sender.finish()
        }
    }
}

// 맞음: 리듀서 내에 로직 존재
static func reduceInput(_ state: State, _ input: Input) -> Transition {
    case .load:
        if state.cacheValid {
            return .state(.loaded(state.cachedData))  // ✅ 순수한 의사결정
        } else {
            return .state(.loading).effect(.fetchFreshData)
        }
}
```

## 통합 패턴 (Integration Patterns)

### 런타임 (Runtime)

런타임은 `Input`만 받는 `Store`입니다. 뷰는 입력을 보내고, `IOResult`는 상태 머신 내부에 머뭅니다.

```swift
let runtime: Runtime<Feature> = Runtimes<Feature>.make(initialState: Feature.State()) {
    Feature()._printChanges()  // 상태 머신 자체, 또는 이를 감싸는 어떤 리듀서든 가능
}

runtime.send(.numberFactButtonTapped)  // .input(...)이 아닌 Input
```

- `Runtime<SM>`은 `Store<SM.State, SM.Input>`이며, `Runtimes<SM>.make`가 이를 만듭니다.
- `Runtimes`는 `Store`와 마찬가지로 `@MainActor`입니다.

실수(보고 참고)는 런타임의 에러 리포터로 갑니다. `make`에 직접 만든 리포터를 넘기면, 중첩된 자식을 포함해 런타임 안의 모든 상태 머신이 그 리포터로 보고합니다:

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

- 기본값인 `.runtimeWarning`은 `reportIssue`(Point-Free의 IssueReporting, TCA가 재수출)로 보고합니다. Xcode에서는 보라색 런타임 경고, 테스트에서는 실패, 그 외에는 fault 레벨 로그로 나타납니다.
- `.combined(...)`는 각 리포터에 순서대로 보고합니다.
- `Runtimes.make` 없이 만든 `Store`나 `TestStore`는 `.runtimeWarning`을 사용하므로, 테스트에서 실수는 실패가 됩니다.

### 표준 Body 구현 (Standard Body Implementation)

라이브러리의 기본 `body`:

```swift
var body: some Reducer<State, Action> {
    Reduce { state, action in
        let nested = reduceNested(into: &state, action: action)  // 자식이 먼저
        let own = handle(action, state: &state)
        return .merge(nested, own)
    }
}
```

### 자식 상태 머신과 조합 (Composed with Child State Machines)

`@ComposableStateMachine`을 사용하십시오("상태 머신 합성" 참고).

## 데코레이션 (Decorations)

데코레이션은 상태 머신이 모르게, 분석(analytics)이나 트레이스 같은 이펙트를 상태 머신의 전이에 더합니다. 리듀서처럼 `effects(for:)`는 순수 함수이며 전이만 보고 결정합니다. IO는 `run(_:)`이 이펙트로 수행합니다.

```swift
struct FeatureAnalytics: StateMachineDecoration {
    enum Effect: Hashable, Sendable {
        case log(AnalyticsEvent)
    }

    let client: AnalyticsClient

    /// 순수 함수: 이 전이가 분석에서 무엇을 뜻하는지.
    static func effects(for context: TransitionContext<Feature>) -> Set<Effect> {
        switch (context.oldState, context.event) {
        case (.loading, .ioResult(.loaded(.success))): [.log(.loadSucceeded)]
        default: []
        }
    }

    /// IO. 메인 액터에서 이벤트 순서대로 실행됩니다. 아무것도 돌려보내지 않습니다.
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

- **보는 것**: `TransitionContext`는 `oldState`, `event`, 전이의 `changes`, 그리고 계산된 `newState`를 담습니다. 합성된 상태 머신에서 `oldState`에는 같은 이벤트로 자식들이 한 일이 이미 반영되어 있습니다.
- **정의된 전이만**: `.undefined` 전이는 `.undefined`로 남고 데코레이션 이펙트를 받지 않습니다. 평소처럼 base의 이름으로 보고되며, 그 전이에 대한 트레이스 줄은 에러 리포터에서 만듭니다.
- **뷰와 테스트에는 보이지 않음**: `Decorated`는 base의 `State`, `Input`, `IOResult`를 그대로 가지므로 `Runtime<Decorated<D>>`는 `Runtime<Feature>`이고, `Runtimes<Feature>.make`의 클로저에 `Decorated`를 넣을 수 있습니다. 기능 자체의 테스트는 계속 `Feature`를 테스트합니다.
- **이펙트**: `Decorated.IOEffect`는 `.base(effect)` 또는 `.decoration(effect)`입니다. base 이펙트는 자신의 취소 ID를 유지합니다. 데코레이션 이펙트에는 취소 ID가 없으므로 base의 취소로 멈추지 않습니다. 보고와 `effectName`은 감싼 이펙트의 이름을 씁니다.
- **실행**: `run(_:)`은 전이가 적용된 뒤 메인 액터에서, 이벤트가 일어난 순서대로 실행되므로 트레이스의 줄이 순서대로 나옵니다. 동기 함수이므로 짧게 유지하고, 느린 작업은 태스크를 시작하십시오(그 태스크의 순서는 따로 정해집니다).
- **설정은 타입에**: `effects(for:)`는 정적 함수라 데코레이션의 프로퍼티를 읽을 수 없습니다. 트레이스 레벨 같은 설정은 타입에 둡니다. 예를 들어 제네릭 매개변수로: `Trace<Feature, WithValues>`.
- **데코레이션 두 개**: `FeatureAnalytics(client: client).combined(with: Trace<Feature, NamesOnly>())`. 둘 다 같은 전이를 봅니다.
- **합성**: 각 상태 머신을 자기 수준에서 데코레이션합니다. 자식은 `@NestedStateMachine`으로 제공해 데코레이션하며, 전달(forward)은 계속 기능을 가리킵니다:

  ```swift
  @NestedState var map = MapFeature.State()
  // ...
  @NestedStateMachine
  var map: Decorated<MapAnalytics> {
      Decorated(MapFeature(), decoration: MapAnalytics(client: client))
  }
  ```

  데코레이션된 합성 상태 머신은 자식들을 먼저 실행하고, 그다음 자신의 데코레이션된 전이를 실행합니다.
- **테스트**: `effects(for:)`를 기능의 전이로 따로 테스트합니다:

  ```swift
  guard case .defined(let changes) = Feature.reduce(state, event) else { return XCTFail() }
  let context = TransitionContext<Feature>(oldState: state, event: event, changes: changes)
  XCTAssertEqual(FeatureAnalytics.effects(for: context), [.log(.loadSucceeded)])
  ```

## 테스트 전략 (Testing Strategy)

### 순수 함수 테스트 (Pure Function Testing)

```swift
func testStateTransitions() {
    // 동기적이고 결정론적인 테스트
    XCTAssertEqual(Feature.reduceInput(.idle, .load), .state(.loading).effect(.fetchData))
}
```

### IO 모킹 (IO Mocking)

`runIOEffect`는 인스턴스 메서드이므로, 기능이 사용하는 IO를 주입하고 테스트에서 교체합니다:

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

// 테스트에서
let store = TestStore(initialState: Feature.State()) { Feature(fetch: { _ in "stub" }) }
```

`@Dependency`도 같은 방식으로 동작합니다. 타이밍과 취소를 테스트하려면 `TestClock`을 주입하고 테스트에서 구동하십시오.

## 마이그레이션 패턴 (Migration Patterns)

### TCA 방식에서 (From TCA)

```swift
// TCA 스타일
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

// TCA-SM 스타일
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

## 일반적인 패턴 (Common Patterns)

### 리소스 유효성 검사 (Resource Validation)

```swift
case .purchase:
    if state.points < cost {
        return .state(withVar(state, \.showInsufficientPointsAlert, true))
    } else {
        return .state(withVar(state, \.points, state.points - cost)).effect(.completePurchase)
    }
```

### 재시도 로직 (Retry Logic)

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

## 아키텍처 트레이드오프 (Architectural Trade-offs)

**타입을 통한 강제 (Enforce Through Types)**:

- 정적 메서드는 순수 함수 내에서 의존성 접근을 방지합니다.
- Transition 값은 상태 계산 중 이펙트 실행을 방지하며, 그 빌더는 취소, 상태, 이펙트의 순서를 컴파일 타임에 고정합니다.
- IOResult 래핑은 에러 처리를 결정론적으로 만듭니다.

**동시성 모델 (Concurrency Model)**:

- 한 전이의 이펙트들은 함께 시작합니다. 순차 실행은 이펙트 조합기가 아닌 상태를 통해 구성합니다.
- 취소는 명시적입니다. 취소 ID로, 상태 변경 전에 취소합니다.
- 백그라운드 작업은 State 또는 인스턴스 변수에서 추적됩니다.

**사용해야 할 때 (When to Use)**:

- 명확한 단계가 있는 복잡한 상태 머신.
- 높은 테스트 용이성이 요구되는 비즈니스 로직.
- 유지보수 비용이 초기 개발 속도보다 더 중요한 시스템.

**피해야 할 때 (When to Avoid)**:

- 단순한 UI 전용 기능.
- 빠른 반복이 필요한 프로토타입.
- 주로 TCA 자식 조합(child composition)에 관한 기능.
