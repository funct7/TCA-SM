import SwiftSyntaxMacros
import SwiftSyntaxMacrosTestSupport
import XCTest

@testable import StateMachineMacros

final class NestedStateMacroTests: XCTestCase {
    private let _macros: [String: Macro.Type] = [
        "NestedState": NestedStateMacro.self,
    ]

    func testAnnotatedAndInitializedChildStatesAreRead() {
        assertMacroExpansion(
            """
            struct State {
                @NestedState var counter: CounterFeature.State // a trailing comment is not part of the type
                @NestedState var presets = App.PresetsFeature.State()
            }
            """,
            expandedSource: """
            struct State {
                var counter: CounterFeature.State // a trailing comment is not part of the type
                var presets = App.PresetsFeature.State()
            }
            """,
            macros: _macros
        )
    }

    func testOptionalChildStateIsAnError() {
        assertMacroExpansion(
            """
            struct State {
                @NestedState var counter: CounterFeature.State?
            }
            """,
            expandedSource: """
            struct State {
                var counter: CounterFeature.State?
            }
            """,
            diagnostics: [
                DiagnosticSpec(
                    message: "@NestedState on counter requires a child state of type FeatureName.State (got CounterFeature.State?)",
                    line: 2,
                    column: 5
                )
            ],
            macros: _macros
        )
    }

    func testArrayOfChildStatesIsAnError() {
        assertMacroExpansion(
            """
            struct State {
                @NestedState var counters: [CounterFeature.State]
            }
            """,
            expandedSource: """
            struct State {
                var counters: [CounterFeature.State]
            }
            """,
            diagnostics: [
                DiagnosticSpec(
                    message: "@NestedState on counters requires a child state of type FeatureName.State (got [CounterFeature.State])",
                    line: 2,
                    column: 5
                )
            ],
            macros: _macros
        )
    }

    func testInitializerThatDoesNotNameTheStateTypeIsAnError() {
        assertMacroExpansion(
            """
            struct State {
                @NestedState var counter = makeCounterState()
            }
            """,
            expandedSource: """
            struct State {
                var counter = makeCounterState()
            }
            """,
            diagnostics: [
                DiagnosticSpec(
                    message: "@NestedState on counter cannot read the child state's type from makeCounterState(); annotate it as FeatureName.State",
                    line: 2,
                    column: 5
                )
            ],
            macros: _macros
        )
    }

    func testNestedStateOnANonPropertyIsAnError() {
        assertMacroExpansion(
            """
            struct State {
                @NestedState func child() {}
            }
            """,
            expandedSource:
            """
            struct State {
                func child() {}
            }
            """,
            diagnostics: [
                DiagnosticSpec(message: "@NestedState can only be attached to a property", line: 2, column: 5)
            ],
            macros: _macros
        )
    }
}
