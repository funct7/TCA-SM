import SwiftSyntaxMacros
import SwiftSyntaxMacrosTestSupport
import XCTest

@testable import StateMachineMacros

final class ComposableStateMachineMacroTests: XCTestCase {
    private let _macros: [String: Macro.Type] = [
        "ComposableStateMachine": ComposableStateMachineMacro.self,
        "Forward": ForwardMacro.self,
        "ForwardValue": ForwardValueMacro.self,
        "NestedState": NestedStateMacro.self,
        "NestedStateMachine": NestedStateMachineMacro.self,
    ]

    func testExistingInputAndIOResultForwardingExpansion() {
        assertMacroExpansion(
            """
            @ComposableStateMachine
            struct ParentFeature: StateMachine {
                struct State {
                    @NestedState var child = ChildFeature.State()
                }

                enum Input {
                    @Forward(ChildFeature.Input.setValue)
                    case setChildValue(value: Int)
                }

                enum IOResult {
                    @Forward(ChildFeature.IOResult.self)
                    case childResult(ChildFeature.IOResult)
                }
            }
            """,
            expandedSource:
            """
            struct ParentFeature: StateMachine {
                struct State {
                    var child = ChildFeature.State()
                }

                enum Input {
                    case setChildValue(value: Int)
                }

                enum IOResult {
                    case childResult(ChildFeature.IOResult)
                }

                @ReducerBuilder<State, Action>
                var body: some Reducer<State, Action> {
                    NestedStateMachine<Self, ChildFeature>(
                        state: \\.child,
                        toChildAction: { (action: Action) -> ChildFeature.Action? in
                            if case .input(.setChildValue(let value)) = action {
                                return .input(.setValue(value: value))
                            }
                            if case .ioResult(.childResult(let childResult)) = action {
                                return .ioResult(childResult)
                            }
                            return nil
                        },
                        fromChildIOResult: { @Sendable (childResult: ChildFeature.IOResult) -> IOResult in
                            .childResult(childResult)
                        },
                        child: {
                            ChildFeature()
                        }
                    )

                    Reduce { state, action in
                            handle(action, state: &state)
                        }
                }
            }
            """,
            macros: _macros
        )
    }

    func testWholeEnumInputForwardingExpansion() {
        assertMacroExpansion(
            """
            @ComposableStateMachine
            struct ParentFeature: StateMachine {
                struct State {
                    @NestedState var child = ChildFeature.State()
                }

                enum Input {
                    @Forward(ChildFeature.Input.self)
                    case child(ChildFeature.Input)
                }
            }
            """,
            expandedSource:
            """
            struct ParentFeature: StateMachine {
                struct State {
                    var child = ChildFeature.State()
                }

                enum Input {
                    case child(ChildFeature.Input)
                }

                @ReducerBuilder<State, Action>
                var body: some Reducer<State, Action> {
                    NestedStateMachine<Self, ChildFeature>(
                        state: \\.child,
                        toChildAction: { (action: Action) -> ChildFeature.Action? in
                            if case .input(.child(let childInput)) = action {
                                return .input(childInput)
                            }
                            return nil
                        },
                        fromChildIOResult: { @Sendable (childResult: ChildFeature.IOResult) -> IOResult in
                            // Every IOResult of ChildFeature must be forwarded with @Forward.
                        },
                        child: {
                            ChildFeature()
                        }
                    )

                    Reduce { state, action in
                            handle(action, state: &state)
                        }
                }
            }
            """,
            macros: _macros
        )
    }

    func testIndividualIOResultForwardingExpansion() {
        assertMacroExpansion(
            """
            @ComposableStateMachine
            struct ParentFeature: StateMachine {
                struct State {
                    @NestedState var child = ChildFeature.State()
                }

                enum IOResult {
                    @Forward(ChildFeature.IOResult.loaded)
                    case childLoaded(Int)
                }
            }
            """,
            expandedSource:
            """
            struct ParentFeature: StateMachine {
                struct State {
                    var child = ChildFeature.State()
                }

                enum IOResult {
                    case childLoaded(Int)
                }

                @ReducerBuilder<State, Action>
                var body: some Reducer<State, Action> {
                    NestedStateMachine<Self, ChildFeature>(
                        state: \\.child,
                        toChildAction: { (action: Action) -> ChildFeature.Action? in
                            if case .ioResult(.childLoaded(let v0)) = action {
                                return .ioResult(.loaded(v0))
                            }
                            return nil
                        },
                        fromChildIOResult: { @Sendable (childResult: ChildFeature.IOResult) -> IOResult in
                            // Every IOResult of ChildFeature must be forwarded with @Forward.
                            switch childResult {
                            case .loaded(let v0):
                                return .childLoaded(v0)
                            }
                        },
                        child: {
                            ChildFeature()
                        }
                    )

                    Reduce { state, action in
                            handle(action, state: &state)
                        }
                }
            }
            """,
            macros: _macros
        )
    }

    func testIndividualIOResultReverseMappingsPrecedeWholeEnumCatchAll() {
        assertMacroExpansion(
            """
            @ComposableStateMachine
            struct ParentFeature: StateMachine {
                struct State {
                    @NestedState var child = ChildFeature.State()
                }

                enum IOResult {
                    @Forward(ChildFeature.IOResult.self)
                    case child(ChildFeature.IOResult)

                    @Forward(ChildFeature.IOResult.loaded)
                    case childLoaded(Int)
                }
            }
            """,
            expandedSource:
            """
            struct ParentFeature: StateMachine {
                struct State {
                    var child = ChildFeature.State()
                }

                enum IOResult {
                    case child(ChildFeature.IOResult)
                    case childLoaded(Int)
                }

                @ReducerBuilder<State, Action>
                var body: some Reducer<State, Action> {
                    NestedStateMachine<Self, ChildFeature>(
                        state: \\.child,
                        toChildAction: { (action: Action) -> ChildFeature.Action? in
                            if case .ioResult(.child(let childResult)) = action {
                                return .ioResult(childResult)
                            }
                            if case .ioResult(.childLoaded(let v0)) = action {
                                return .ioResult(.loaded(v0))
                            }
                            return nil
                        },
                        fromChildIOResult: { @Sendable (childResult: ChildFeature.IOResult) -> IOResult in
                            // Every IOResult of ChildFeature must be forwarded with @Forward.
                            switch childResult {
                            case .loaded(let v0):
                                return .childLoaded(v0)
                            case let result:
                                return .child(result)
                            }
                        },
                        child: {
                            ChildFeature()
                        }
                    )

                    Reduce { state, action in
                            handle(action, state: &state)
                        }
                }
            }
            """,
            macros: _macros
        )
    }

    func testValueForwardingExpansion() {
        assertMacroExpansion(
            """
            @ComposableStateMachine
            struct ParentFeature: StateMachine {
                struct State {
                    @NestedState var load = NumberFactLoader.State()
                }

                enum Input {
                    @ForwardValue(NumberFactLoader.Input.self)
                    case load(Int)
                }
            }
            """,
            expandedSource:
            """
            struct ParentFeature: StateMachine {
                struct State {
                    var load = NumberFactLoader.State()
                }

                enum Input {
                    case load(Int)
                }

                @ReducerBuilder<State, Action>
                var body: some Reducer<State, Action> {
                    NestedStateMachine<Self, NumberFactLoader>(
                        state: \\.load,
                        toChildAction: { (action: Action) -> NumberFactLoader.Action? in
                            if case .input(.load(let value)) = action {
                                return .input(value)
                            }
                            return nil
                        },
                        fromChildIOResult: { @Sendable (childResult: NumberFactLoader.IOResult) -> IOResult in
                            // Every IOResult of NumberFactLoader must be forwarded with @Forward.
                        },
                        child: {
                            NumberFactLoader()
                        }
                    )

                    Reduce { state, action in
                            handle(action, state: &state)
                        }
                }
            }
            """,
            macros: _macros
        )
    }

    func testValueForwardingTreatsUnderscoreLabelAsUnlabeled() {
        assertMacroExpansion(
            """
            @ComposableStateMachine
            struct ParentFeature: StateMachine {
                struct State {
                    @NestedState var load = NumberFactLoader.State()
                }

                enum Input {
                    @ForwardValue(NumberFactLoader.Input.self)
                    case load(_ value: Int)
                }
            }
            """,
            expandedSource:
            """
            struct ParentFeature: StateMachine {
                struct State {
                    var load = NumberFactLoader.State()
                }

                enum Input {
                    case load(_ value: Int)
                }

                @ReducerBuilder<State, Action>
                var body: some Reducer<State, Action> {
                    NestedStateMachine<Self, NumberFactLoader>(
                        state: \\.load,
                        toChildAction: { (action: Action) -> NumberFactLoader.Action? in
                            if case .input(.load(let value)) = action {
                                return .input(value)
                            }
                            return nil
                        },
                        fromChildIOResult: { @Sendable (childResult: NumberFactLoader.IOResult) -> IOResult in
                            // Every IOResult of NumberFactLoader must be forwarded with @Forward.
                        },
                        child: {
                            NumberFactLoader()
                        }
                    )

                    Reduce { state, action in
                            handle(action, state: &state)
                        }
                }
            }
            """,
            macros: _macros
        )
    }

    func testForwardValueRequiresOneAssociatedValue() {
        assertMacroExpansion(
            """
            @ComposableStateMachine
            struct ParentFeature: StateMachine {
                struct State {
                    @NestedState var load = NumberFactLoader.State()
                }

                enum Input {
                    @ForwardValue(NumberFactLoader.Input.self)
                    case load(Int, String)
                }
            }
            """,
            expandedSource:
            """
            struct ParentFeature: StateMachine {
                struct State {
                    var load = NumberFactLoader.State()
                }

                enum Input {
                    case load(Int, String)
                }
            }
            """,
            diagnostics: [
                DiagnosticSpec(
                    message: "@ForwardValue requires exactly one associated value on Input.load",
                    line: 1,
                    column: 1
                )
            ],
            macros: _macros
        )
    }

    func testForwardValueRequiresChildInputSelfTarget() {
        assertMacroExpansion(
            """
            @ComposableStateMachine
            struct ParentFeature: StateMachine {
                struct State {
                    @NestedState var load = NumberFactLoader.State()
                }

                enum Input {
                    @ForwardValue(NumberFactLoader.IOResult.self)
                    case load(Int)
                }
            }
            """,
            expandedSource:
            """
            struct ParentFeature: StateMachine {
                struct State {
                    var load = NumberFactLoader.State()
                }

                enum Input {
                    case load(Int)
                }
            }
            """,
            diagnostics: [
                DiagnosticSpec(
                    message: "@ForwardValue target must be in format FeatureName.Input.self (got: NumberFactLoader.IOResult.self)",
                    line: 1,
                    column: 1
                )
            ],
            macros: _macros
        )
    }

    func testWholeEnumForwardRequiresAssociatedValue() {
        assertMacroExpansion(
            """
            @ComposableStateMachine
            struct ParentFeature: StateMachine {
                struct State {
                    @NestedState var child = ChildFeature.State()
                }

                enum Input {
                    @Forward(ChildFeature.Input.self)
                    case child
                }
            }
            """,
            expandedSource:
            """
            struct ParentFeature: StateMachine {
                struct State {
                    var child = ChildFeature.State()
                }

                enum Input {
                    case child
                }
            }
            """,
            diagnostics: [
                DiagnosticSpec(
                    message: "Whole-enum @Forward on Input.child requires exactly one associated value of type ChildFeature.Input",
                    line: 1,
                    column: 1
                )
            ],
            macros: _macros
        )
    }

    func testWholeEnumForwardRequiresSingleAssociatedValue() {
        assertMacroExpansion(
            """
            @ComposableStateMachine
            struct ParentFeature: StateMachine {
                struct State {
                    @NestedState var child = ChildFeature.State()
                }

                enum IOResult {
                    @Forward(ChildFeature.IOResult.self)
                    case child(ChildFeature.IOResult, ChildFeature.IOResult)
                }
            }
            """,
            expandedSource:
            """
            struct ParentFeature: StateMachine {
                struct State {
                    var child = ChildFeature.State()
                }

                enum IOResult {
                    case child(ChildFeature.IOResult, ChildFeature.IOResult)
                }
            }
            """,
            diagnostics: [
                DiagnosticSpec(
                    message: "Whole-enum @Forward on IOResult.child requires exactly one associated value of type ChildFeature.IOResult",
                    line: 1,
                    column: 1
                )
            ],
            macros: _macros
        )
    }

    func testWholeEnumForwardRequiresMatchingAssociatedValueType() {
        assertMacroExpansion(
            """
            @ComposableStateMachine
            struct ParentFeature: StateMachine {
                struct State {
                    @NestedState var child = ChildFeature.State()
                }

                enum Input {
                    @Forward(ChildFeature.Input.self)
                    case child(String)
                }
            }
            """,
            expandedSource:
            """
            struct ParentFeature: StateMachine {
                struct State {
                    var child = ChildFeature.State()
                }

                enum Input {
                    case child(String)
                }
            }
            """,
            diagnostics: [
                DiagnosticSpec(
                    message: "Whole-enum @Forward on Input.child requires exactly one associated value of type ChildFeature.Input",
                    line: 1,
                    column: 1
                )
            ],
            macros: _macros
        )
    }

    func testForwardValueIOResultExpansion() {
        assertMacroExpansion(
            """
            @ComposableStateMachine
            struct ParentFeature: StateMachine {
                struct State {
                    @NestedState var load = NumberFactLoader.State()
                }

                enum IOResult {
                    @ForwardValue(NumberFactLoader.IOResult.self)
                    case loadResult(NumberFactLoader.IOResult)
                }
            }
            """,
            expandedSource:
            """
            struct ParentFeature: StateMachine {
                struct State {
                    var load = NumberFactLoader.State()
                }

                enum IOResult {
                    case loadResult(NumberFactLoader.IOResult)
                }

                @ReducerBuilder<State, Action>
                var body: some Reducer<State, Action> {
                    NestedStateMachine<Self, NumberFactLoader>(
                        state: \\.load,
                        toChildAction: { (action: Action) -> NumberFactLoader.Action? in
                            if case .ioResult(.loadResult(let value)) = action {
                                return .ioResult(value)
                            }
                            return nil
                        },
                        fromChildIOResult: { @Sendable (childResult: NumberFactLoader.IOResult) -> IOResult in
                            .loadResult(childResult)
                        },
                        child: {
                            NumberFactLoader()
                        }
                    )

                    Reduce { state, action in
                            handle(action, state: &state)
                        }
                }
            }
            """,
            macros: _macros
        )
    }

    func testDuplicateWholeEnumInputForwardEmitsDiagnostic() {
        assertMacroExpansion(
            """
            @ComposableStateMachine
            struct ParentFeature: StateMachine {
                struct State {
                    @NestedState var child = ChildFeature.State()
                }

                enum Input {
                    @Forward(ChildFeature.Input.self)
                    case childA(ChildFeature.Input)

                    @Forward(ChildFeature.Input.self)
                    case childB(ChildFeature.Input)
                }
            }
            """,
            expandedSource:
            """
            struct ParentFeature: StateMachine {
                struct State {
                    var child = ChildFeature.State()
                }

                enum Input {
                    case childA(ChildFeature.Input)
                    case childB(ChildFeature.Input)
                }
            }
            """,
            diagnostics: [
                DiagnosticSpec(
                    message: "Whole-target forwarding for ChildFeature.Input is already declared on Input.childA",
                    line: 1,
                    column: 1
                )
            ],
            macros: _macros
        )
    }

    func testDuplicateWholeValueIOResultForwardEmitsDiagnostic() {
        assertMacroExpansion(
            """
            @ComposableStateMachine
            struct ParentFeature: StateMachine {
                struct State {
                    @NestedState var load = NumberFactLoader.State()
                }

                enum IOResult {
                    @ForwardValue(NumberFactLoader.IOResult.self)
                    case loadA(NumberFactLoader.IOResult)

                    @ForwardValue(NumberFactLoader.IOResult.self)
                    case loadB(NumberFactLoader.IOResult)
                }
            }
            """,
            expandedSource:
            """
            struct ParentFeature: StateMachine {
                struct State {
                    var load = NumberFactLoader.State()
                }

                enum IOResult {
                    case loadA(NumberFactLoader.IOResult)
                    case loadB(NumberFactLoader.IOResult)
                }
            }
            """,
            diagnostics: [
                DiagnosticSpec(
                    message: "Whole-target forwarding for NumberFactLoader.IOResult is already declared on IOResult.loadA",
                    line: 1,
                    column: 1
                )
            ],
            macros: _macros
        )
    }

    func testNestedStateMachinePropertyProvidesTheChild() {
        assertMacroExpansion(
            """
            @ComposableStateMachine
            struct ParentFeature: StateMachine {
                struct State {
                    @NestedState var child = ChildFeature.State()
                }

                enum IOResult {
                    @Forward(ChildFeature.IOResult.self)
                    case childResult(ChildFeature.IOResult)
                }

                let service: Service

                @NestedStateMachine
                var child: ChildFeature { ChildFeature(service: service) }
            }
            """,
            expandedSource:
            """
            struct ParentFeature: StateMachine {
                struct State {
                    var child = ChildFeature.State()
                }

                enum IOResult {
                    case childResult(ChildFeature.IOResult)
                }

                let service: Service
                var child: ChildFeature { ChildFeature(service: service) }

                @ReducerBuilder<State, Action>
                var body: some Reducer<State, Action> {
                    NestedStateMachine<Self, ChildFeature>(
                        state: \\.child,
                        toChildAction: { (action: Action) -> ChildFeature.Action? in
                            if case .ioResult(.childResult(let childResult)) = action {
                                return .ioResult(childResult)
                            }
                            return nil
                        },
                        fromChildIOResult: { @Sendable (childResult: ChildFeature.IOResult) -> IOResult in
                            .childResult(childResult)
                        },
                        child: {
                            child
                        }
                    )

                    Reduce { state, action in
                            handle(action, state: &state)
                        }
                }
            }
            """,
            macros: _macros
        )
    }

    func testNestedStateMachinePropertyTypeIsTheChildType() {
        assertMacroExpansion(
            """
            @ComposableStateMachine
            struct ParentFeature: StateMachine {
                struct State {
                    @NestedState var child = ChildFeature.State()
                }

                enum IOResult {
                    @Forward(ChildFeature.IOResult.self)
                    case childResult(ChildFeature.IOResult)
                }

                @NestedStateMachine
                let child: Decorated<ChildFeature>
            }
            """,
            expandedSource:
            """
            struct ParentFeature: StateMachine {
                struct State {
                    var child = ChildFeature.State()
                }

                enum IOResult {
                    case childResult(ChildFeature.IOResult)
                }
                let child: Decorated<ChildFeature>

                @ReducerBuilder<State, Action>
                var body: some Reducer<State, Action> {
                    NestedStateMachine<Self, Decorated<ChildFeature>>(
                        state: \\.child,
                        toChildAction: { (action: Action) -> ChildFeature.Action? in
                            if case .ioResult(.childResult(let childResult)) = action {
                                return .ioResult(childResult)
                            }
                            return nil
                        },
                        fromChildIOResult: { @Sendable (childResult: ChildFeature.IOResult) -> IOResult in
                            .childResult(childResult)
                        },
                        child: {
                            child
                        }
                    )

                    Reduce { state, action in
                            handle(action, state: &state)
                        }
                }
            }
            """,
            macros: _macros
        )
    }

    func testNestedStateMachineWithoutMatchingNestedStateEmitsDiagnostic() {
        assertMacroExpansion(
            """
            @ComposableStateMachine
            struct ParentFeature: StateMachine {
                struct State {
                    @NestedState var child = ChildFeature.State()
                }

                @NestedStateMachine
                var other: ChildFeature { ChildFeature(service: service) }
            }
            """,
            expandedSource:
            """
            struct ParentFeature: StateMachine {
                struct State {
                    var child = ChildFeature.State()
                }
                var other: ChildFeature { ChildFeature(service: service) }
            }
            """,
            diagnostics: [
                DiagnosticSpec(
                    message: "@NestedStateMachine var other has no matching @NestedState var other in State",
                    line: 1,
                    column: 1
                )
            ],
            macros: _macros
        )
    }

    func testPlainReducerChildExpansion() {
        assertMacroExpansion(
            """
            @ComposableStateMachine
            struct MapScreen: StateMachine {
                struct State {
                    @NestedState var map = MapReducer.State()
                }

                @CasePathable
                enum Input {
                    @Forward(MapReducer.Action.self)
                    case map(MapReducer.Action)
                }

                enum IOResult {
                    @Forward(MapReducer.Action.self)
                    case map(MapReducer.Action)
                }
            }
            """,
            expandedSource:
            """
            struct MapScreen: StateMachine {
                struct State {
                    var map = MapReducer.State()
                }

                @CasePathable
                enum Input {
                    case map(MapReducer.Action)
                }

                enum IOResult {
                    case map(MapReducer.Action)
                }

                @ReducerBuilder<State, Action>
                var body: some Reducer<State, Action> {
                    NestedReducer<Self, MapReducer>(
                        state: \\.map,
                        toChildAction: { (action: Action) -> MapReducer.Action? in
                            if case .input(.map(let childAction)) = action {
                                return childAction
                            }
                            if case .ioResult(.map(let childAction)) = action {
                                return childAction
                            }
                            return nil
                        },
                        fromChildAction: { @Sendable (childAction: MapReducer.Action) -> IOResult in
                            .map(childAction)
                        },
                        child: {
                            MapReducer()
                        }
                    )

                    Reduce { state, action in
                            handle(action, state: &state)
                        }
                }
            }
            """,
            macros: _macros
        )
    }

    func testPlainReducerChildWithoutInputForwardExpansion() {
        assertMacroExpansion(
            """
            @ComposableStateMachine
            struct MapScreen: StateMachine {
                struct State {
                    @NestedState var map = MapReducer.State()
                }

                enum IOResult {
                    @Forward(MapReducer.Action.self)
                    case map(MapReducer.Action)
                }
            }
            """,
            expandedSource:
            """
            struct MapScreen: StateMachine {
                struct State {
                    var map = MapReducer.State()
                }

                enum IOResult {
                    case map(MapReducer.Action)
                }

                @ReducerBuilder<State, Action>
                var body: some Reducer<State, Action> {
                    NestedReducer<Self, MapReducer>(
                        state: \\.map,
                        toChildAction: { (action: Action) -> MapReducer.Action? in
                            if case .ioResult(.map(let childAction)) = action {
                                return childAction
                            }
                            return nil
                        },
                        fromChildAction: { @Sendable (childAction: MapReducer.Action) -> IOResult in
                            .map(childAction)
                        },
                        child: {
                            MapReducer()
                        }
                    )

                    Reduce { state, action in
                            handle(action, state: &state)
                        }
                }
            }
            """,
            macros: _macros
        )
    }

    func testPlainReducerChildRequiresIOResultForward() {
        assertMacroExpansion(
            """
            @ComposableStateMachine
            struct MapScreen: StateMachine {
                struct State {
                    @NestedState var map = MapReducer.State()
                }

                enum Input {
                    @Forward(MapReducer.Action.self)
                    case map(MapReducer.Action)
                }

            }
            """,
            expandedSource:
            """
            struct MapScreen: StateMachine {
                struct State {
                    var map = MapReducer.State()
                }

                enum Input {
                    case map(MapReducer.Action)
                }

            }
            """,
            diagnostics: [
                DiagnosticSpec(
                    message: "Plain reducer MapReducer needs an IOResult case with @Forward(MapReducer.Action.self) for the actions its effects send",
                    line: 1,
                    column: 1
                )
            ],
            macros: _macros
        )
    }

    func testPlainReducerChildCannotMixActionAndStateMachineForwards() {
        assertMacroExpansion(
            """
            @ComposableStateMachine
            struct MapScreen: StateMachine {
                struct State {
                    @NestedState var map = MapReducer.State()
                }

                enum Input {
                    @Forward(MapReducer.Input.zoom)
                    case zoom(Int)
                }

                enum IOResult {
                    @Forward(MapReducer.Action.self)
                    case map(MapReducer.Action)
                }

            }
            """,
            expandedSource:
            """
            struct MapScreen: StateMachine {
                struct State {
                    var map = MapReducer.State()
                }

                enum Input {
                    case zoom(Int)
                }

                enum IOResult {
                    case map(MapReducer.Action)
                }

            }
            """,
            diagnostics: [
                DiagnosticSpec(
                    message: "Forward either MapReducer.Action.self (a plain reducer) or MapReducer's Input and IOResult (a state machine), not both",
                    line: 1,
                    column: 1
                )
            ],
            macros: _macros
        )
    }

    func testForwardToASinglePlainReducerActionIsAnError() {
        assertMacroExpansion(
            """
            @ComposableStateMachine
            struct MapScreen: StateMachine {
                struct State {
                    @NestedState var map = MapReducer.State()
                }

                enum Input {
                    @Forward(MapReducer.Action.zoom)
                    case zoom(Int)
                }

                enum IOResult {
                    @Forward(MapReducer.Action.self)
                    case map(MapReducer.Action)
                }

            }
            """,
            expandedSource:
            """
            struct MapScreen: StateMachine {
                struct State {
                    var map = MapReducer.State()
                }

                enum Input {
                    case zoom(Int)
                }

                enum IOResult {
                    case map(MapReducer.Action)
                }

            }
            """,
            diagnostics: [
                DiagnosticSpec(
                    message: "@Forward on Input.zoom must forward a plain reducer's whole action: FeatureName.Action.self",
                    line: 1,
                    column: 1
                )
            ],
            macros: _macros
        )
    }

    func testPlainReducerChildCannotBeProvidedByNestedStateMachine() {
        assertMacroExpansion(
            """
            @ComposableStateMachine
            struct MapScreen: StateMachine {
                struct State {
                    @NestedState var map = MapReducer.State()
                }

                enum IOResult {
                    @Forward(MapReducer.Action.self)
                    case map(MapReducer.Action)
                }

                @NestedStateMachine
                var map: MapReducer { MapReducer() }

            }
            """,
            expandedSource:
            """
            struct MapScreen: StateMachine {
                struct State {
                    var map = MapReducer.State()
                }

                enum IOResult {
                    case map(MapReducer.Action)
                }
                var map: MapReducer { MapReducer() }

            }
            """,
            diagnostics: [
                DiagnosticSpec(
                    message: "@NestedStateMachine var map provides a state machine, but MapReducer is a plain reducer; it is created with MapReducer()",
                    line: 1,
                    column: 1
                )
            ],
            macros: _macros
        )
    }

    func testInputForwardMustTargetChildInput() {
        assertMacroExpansion(
            """
            @ComposableStateMachine
            struct ParentFeature: StateMachine {
                struct State {
                    @NestedState var child = ChildFeature.State()
                }

                enum Input {
                    @Forward(ChildFeature.IOResult.refresh)
                    case refresh
                }
            }
            """,
            expandedSource:
            """
            struct ParentFeature: StateMachine {
                struct State {
                    var child = ChildFeature.State()
                }

                enum Input {
                    case refresh
                }
            }
            """,
            diagnostics: [
                DiagnosticSpec(
                    message: "@Forward on Input.refresh must target the child's Input (got ChildFeature.IOResult.refresh)",
                    line: 1,
                    column: 1
                )
            ],
            macros: _macros
        )
    }

    func testIOResultForwardMustTargetChildIOResultOrInput() {
        assertMacroExpansion(
            """
            @ComposableStateMachine
            struct ParentFeature: StateMachine {
                struct State {
                    @NestedState var child = ChildFeature.State()
                }

                enum IOResult {
                    @Forward(ChildFeature.Event.done)
                    case child
                }
            }
            """,
            expandedSource:
            """
            struct ParentFeature: StateMachine {
                struct State {
                    var child = ChildFeature.State()
                }

                enum IOResult {
                    case child
                }
            }
            """,
            diagnostics: [
                DiagnosticSpec(
                    message: "@Forward on IOResult.child must target the child's IOResult or Input (got ChildFeature.Event.done)",
                    line: 1,
                    column: 1
                )
            ],
            macros: _macros
        )
    }

    func testForwardToATypeWithoutNestedStateEmitsDiagnostic() {
        assertMacroExpansion(
            """
            @ComposableStateMachine
            struct ParentFeature: StateMachine {
                struct State {
                    @NestedState var child = ChildFeature.State()
                }

                enum Input {
                    @Forward(ChildAlias.Input.load)
                    case loadChild
                }
            }
            """,
            expandedSource:
            """
            struct ParentFeature: StateMachine {
                struct State {
                    var child = ChildFeature.State()
                }

                enum Input {
                    case loadChild
                }
            }
            """,
            diagnostics: [
                DiagnosticSpec(
                    message: "@Forward on Input.loadChild targets ChildAlias, but State has no @NestedState of type ChildAlias.State. Name the child the same way in both, and declare State, Input and IOResult inside the parent, not in an extension",
                    line: 1,
                    column: 1
                )
            ],
            macros: _macros
        )
    }

    func testNestedStateWithoutForwardsEmitsDiagnostic() {
        assertMacroExpansion(
            """
            @ComposableStateMachine
            struct ParentFeature: StateMachine {
                struct State {
                    @NestedState var child = ChildFeature.State()
                    @NestedState var other = OtherFeature.State()
                }

                enum Input {
                    @Forward(ChildFeature.Input.load)
                    case loadChild
                }
            }
            """,
            expandedSource:
            """
            struct ParentFeature: StateMachine {
                struct State {
                    var child = ChildFeature.State()
                    var other = OtherFeature.State()
                }

                enum Input {
                    case loadChild
                }
            }
            """,
            diagnostics: [
                DiagnosticSpec(
                    message: "@NestedState var other has no @Forward to OtherFeature, so it would never run. Forward its inputs or results, or remove @NestedState",
                    line: 1,
                    column: 1
                )
            ],
            macros: _macros
        )
    }

    func testSameChildTypeNestedTwiceEmitsDiagnostic() {
        assertMacroExpansion(
            """
            @ComposableStateMachine
            struct ParentFeature: StateMachine {
                struct State {
                    @NestedState var pickup = ChildFeature.State()
                    @NestedState var dropoff = ChildFeature.State()
                }

                enum Input {
                    @Forward(ChildFeature.Input.load)
                    case loadPickup
                }
            }
            """,
            expandedSource:
            """
            struct ParentFeature: StateMachine {
                struct State {
                    var pickup = ChildFeature.State()
                    var dropoff = ChildFeature.State()
                }

                enum Input {
                    case loadPickup
                }
            }
            """,
            diagnostics: [
                DiagnosticSpec(
                    message: "ChildFeature is nested more than once (pickup, dropoff). Forwards are matched to a child by its type, so a child type can be nested only once",
                    line: 1,
                    column: 1
                )
            ],
            macros: _macros
        )
    }

    func testTwoForwardsOnOneCaseEmitsDiagnostic() {
        assertMacroExpansion(
            """
            @ComposableStateMachine
            struct ParentFeature: StateMachine {
                struct State {
                    @NestedState var child = ChildFeature.State()
                }

                enum Input {
                    @Forward(ChildFeature.Input.load)
                    @Forward(ChildFeature.Input.reload)
                    case loadChild
                }
            }
            """,
            expandedSource:
            """
            struct ParentFeature: StateMachine {
                struct State {
                    var child = ChildFeature.State()
                }

                enum Input {
                    case loadChild
                }
            }
            """,
            diagnostics: [
                DiagnosticSpec(
                    message: "Use one @Forward on Input.loadChild",
                    line: 1,
                    column: 1
                )
            ],
            macros: _macros
        )
    }

    func testActorIsAnError() {
        assertMacroExpansion(
            """
            @ComposableStateMachine
            actor ParentFeature {
            }
            """,
            expandedSource:
            """
            actor ParentFeature {
            }
            """,
            diagnostics: [
                DiagnosticSpec(
                    message: "@ComposableStateMachine can only be attached to a struct",
                    line: 1,
                    column: 1
                )
            ],
            macros: _macros
        )
    }

    func testIOResultForwardToChildInputExpansion() {
        assertMacroExpansion(
            """
            @ComposableStateMachine
            struct ParentFeature: StateMachine {
                struct State {
                    @NestedState var saved = SavedFeature.State()
                }

                enum IOResult {
                    @Forward(SavedFeature.Input.save)
                    case factsSubmitted([String])

                    @Forward(SavedFeature.IOResult.self)
                    case saved(SavedFeature.IOResult)
                }
            }
            """,
            expandedSource:
            """
            struct ParentFeature: StateMachine {
                struct State {
                    var saved = SavedFeature.State()
                }

                enum IOResult {
                    case factsSubmitted([String])
                    case saved(SavedFeature.IOResult)
                }

                @ReducerBuilder<State, Action>
                var body: some Reducer<State, Action> {
                    NestedStateMachine<Self, SavedFeature>(
                        state: \\.saved,
                        toChildAction: { (action: Action) -> SavedFeature.Action? in
                            if case .ioResult(.saved(let childResult)) = action {
                                return .ioResult(childResult)
                            }
                            if case .ioResult(.factsSubmitted(let v0)) = action {
                                return .input(.save(v0))
                            }
                            return nil
                        },
                        fromChildIOResult: { @Sendable (childResult: SavedFeature.IOResult) -> IOResult in
                            .saved(childResult)
                        },
                        child: {
                            SavedFeature()
                        }
                    )

                    Reduce { state, action in
                            handle(action, state: &state)
                        }
                }
            }
            """,
            macros: _macros
        )
    }

    func testBodyIsPublicInAPublicExtension() {
        assertMacroExpansion(
            """
            public extension Namespace {
                @ComposableStateMachine
                struct ParentFeature: StateMachine {
                    struct State {
                        @NestedState var child = ChildFeature.State()
                    }

                    enum Input {
                        @Forward(ChildFeature.Input.load)
                        case loadChild
                    }
                }
            }
            """,
            expandedSource:
            """
            public extension Namespace {
                struct ParentFeature: StateMachine {
                    struct State {
                        var child = ChildFeature.State()
                    }

                    enum Input {
                        case loadChild
                    }

                    @ReducerBuilder<State, Action>
                    public var body: some Reducer<State, Action> {
                        NestedStateMachine<Self, ChildFeature>(
                            state: \\.child,
                            toChildAction: { (action: Action) -> ChildFeature.Action? in
                                if case .input(.loadChild) = action {
                                    return .input(.load)
                                }
                                return nil
                            },
                            fromChildIOResult: { @Sendable (childResult: ChildFeature.IOResult) -> IOResult in
                                // Every IOResult of ChildFeature must be forwarded with @Forward.
                            },
                            child: {
                                ChildFeature()
                            }
                        )

                        Reduce { state, action in
                                handle(action, state: &state)
                            }
                    }
                }
            }
            """,
            macros: _macros
        )
    }

    func testModuleQualifiedForwardIsRead() {
        assertMacroExpansion(
            """
            @ComposableStateMachine
            struct ParentFeature: StateMachine {
                struct State {
                    @NestedState var child = ChildFeature.State()
                }

                enum Input {
                    @StateMachine.Forward(ChildFeature.Input.load)
                    case loadChild
                }
            }
            """,
            expandedSource:
            """
            struct ParentFeature: StateMachine {
                struct State {
                    var child = ChildFeature.State()
                }

                enum Input {
                    @StateMachine.Forward(ChildFeature.Input.load)
                    case loadChild
                }

                @ReducerBuilder<State, Action>
                var body: some Reducer<State, Action> {
                    NestedStateMachine<Self, ChildFeature>(
                        state: \\.child,
                        toChildAction: { (action: Action) -> ChildFeature.Action? in
                            if case .input(.loadChild) = action {
                                return .input(.load)
                            }
                            return nil
                        },
                        fromChildIOResult: { @Sendable (childResult: ChildFeature.IOResult) -> IOResult in
                            // Every IOResult of ChildFeature must be forwarded with @Forward.
                        },
                        child: {
                            ChildFeature()
                        }
                    )

                    Reduce { state, action in
                            handle(action, state: &state)
                        }
                }
            }
            """,
            macros: _macros
        )
    }

    func testForwardOnSeveralCasesIsAnError() {
        assertMacroExpansion(
            """
            @ComposableStateMachine
            struct ParentFeature: StateMachine {
                struct State {
                    @NestedState var child = ChildFeature.State()
                }

                enum Input {
                    @Forward(ChildFeature.Input.load)
                    case loadChild, reloadChild
                }
            }
            """,
            expandedSource:
            """
            struct ParentFeature: StateMachine {
                struct State {
                    var child = ChildFeature.State()
                }

                enum Input {
                    case loadChild, reloadChild
                }
            }
            """,
            diagnostics: [
                DiagnosticSpec(
                    message: "@Forward on Input.loadChild is attached to several cases (loadChild, reloadChild); declare each forwarded case on its own",
                    line: 1,
                    column: 1
                )
            ],
            macros: _macros
        )
    }

    func testTwoResultCasesForwardingOneChildResultIsAnError() {
        assertMacroExpansion(
            """
            @ComposableStateMachine
            struct ParentFeature: StateMachine {
                struct State {
                    @NestedState var child = ChildFeature.State()
                }

                enum IOResult {
                    @Forward(ChildFeature.IOResult.loaded)
                    case childLoaded(Int)

                    @Forward(ChildFeature.IOResult.loaded)
                    case childLoadedAgain(Int)
                }
            }
            """,
            expandedSource:
            """
            struct ParentFeature: StateMachine {
                struct State {
                    var child = ChildFeature.State()
                }

                enum IOResult {
                    case childLoaded(Int)
                    case childLoadedAgain(Int)
                }
            }
            """,
            diagnostics: [
                DiagnosticSpec(
                    message: "IOResult.childLoaded and IOResult.childLoadedAgain both forward ChildFeature.IOResult.loaded; each child result comes back through one parent case",
                    line: 1,
                    column: 1
                )
            ],
            macros: _macros
        )
    }
}
