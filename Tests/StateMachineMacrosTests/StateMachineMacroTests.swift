import SwiftSyntaxMacros
import SwiftSyntaxMacrosTestSupport
import XCTest

@testable import StateMachineMacros

final class StateMachineMacroTests: XCTestCase {
    private let _macros: [String: Macro.Type] = [
        "StateMachine": StateMachineMacro.self,
    ]

    func testDeclaresTheAction() {
        assertMacroExpansion(
            """
            @StateMachine
            struct Feature: StateMachine {
                enum Input {}
            }
            """,
            expandedSource:
            """
            struct Feature: StateMachine {
                enum Input {}

                typealias Action = StateMachineEvent<Input, IOResult>
            }
            """,
            macros: _macros
        )
    }

    func testAPublicStateMachineHasAPublicAction() {
        assertMacroExpansion(
            """
            @StateMachine
            public struct Feature: StateMachine {
                public enum Input {}
            }
            """,
            expandedSource:
            """
            public struct Feature: StateMachine {
                public enum Input {}

                public typealias Action = StateMachineEvent<Input, IOResult>
            }
            """,
            macros: _macros
        )
    }

    func testAPackageStateMachineHasAPackageAction() {
        assertMacroExpansion(
            """
            @StateMachine
            package struct Feature: StateMachine {
                package enum Input {}
            }
            """,
            expandedSource:
            """
            package struct Feature: StateMachine {
                package enum Input {}

                package typealias Action = StateMachineEvent<Input, IOResult>
            }
            """,
            macros: _macros
        )
    }

    func testAStateMachineInAPublicExtensionHasAPublicAction() {
        assertMacroExpansion(
            """
            public extension Namespace {
                @StateMachine
                struct Feature: StateMachine {
                    enum Input {}
                }
            }
            """,
            expandedSource:
            """
            public extension Namespace {
                struct Feature: StateMachine {
                    enum Input {}

                    public typealias Action = StateMachineEvent<Input, IOResult>
                }
            }
            """,
            macros: _macros
        )
    }

    func testAStateMachineNestedInATypeOfAPublicExtensionIsInternal() {
        assertMacroExpansion(
            """
            public extension Namespace {
                struct Holder {
                    @StateMachine
                    struct Feature: StateMachine {
                        enum Input {}
                    }
                }
            }
            """,
            expandedSource:
            """
            public extension Namespace {
                struct Holder {
                    struct Feature: StateMachine {
                        enum Input {}

                        typealias Action = StateMachineEvent<Input, IOResult>
                    }
                }
            }
            """,
            macros: _macros
        )
    }

    func testAnActorIsAnError() {
        assertMacroExpansion(
            """
            @StateMachine
            actor Feature {
            }
            """,
            expandedSource:
            """
            actor Feature {
            }
            """,
            diagnostics: [
                DiagnosticSpec(message: "@StateMachine can only be attached to a struct", line: 1, column: 1)
            ],
            macros: _macros
        )
    }
}
