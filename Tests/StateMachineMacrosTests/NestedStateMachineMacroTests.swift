import SwiftSyntaxMacros
import SwiftSyntaxMacrosTestSupport
import XCTest

@testable import StateMachineMacros

final class NestedStateMachineMacroTests: XCTestCase {
    private let _macros: [String: Macro.Type] = [
        "NestedStateMachine": NestedStateMachineMacro.self,
    ]

    func testComputedAndStoredPropertiesAreRead() {
        assertMacroExpansion(
            """
            struct ParentFeature {
                @NestedStateMachine
                var counter: CounterFeature { CounterFeature(service: service) }
                @NestedStateMachine
                let presets: Decorated<PresetsFeature>
            }
            """,
            expandedSource: """
            struct ParentFeature {
                var counter: CounterFeature { CounterFeature(service: service) }
                let presets: Decorated<PresetsFeature>
            }
            """,
            macros: _macros
        )
    }

    func testPropertyWithoutTypeAnnotationIsAnError() {
        assertMacroExpansion(
            """
            struct ParentFeature {
                @NestedStateMachine
                let counter = CounterFeature(service: service)
            }
            """,
            expandedSource: """
            struct ParentFeature {
                let counter = CounterFeature(service: service)
            }
            """,
            diagnostics: [
                DiagnosticSpec(
                    message: "@NestedStateMachine on counter requires a type annotation, such as counter: FeatureName",
                    line: 2,
                    column: 5
                )
            ],
            macros: _macros
        )
    }

    func testFunctionIsAnError() {
        assertMacroExpansion(
            """
            struct ParentFeature {
                @NestedStateMachine
                func counter() -> CounterFeature { CounterFeature(service: service) }
            }
            """,
            expandedSource: """
            struct ParentFeature {
                func counter() -> CounterFeature { CounterFeature(service: service) }
            }
            """,
            diagnostics: [
                DiagnosticSpec(
                    message: "@NestedStateMachine can only be attached to a property",
                    line: 2,
                    column: 5
                )
            ],
            macros: _macros
        )
    }
}
