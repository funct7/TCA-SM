import SwiftCompilerPlugin
import SwiftSyntaxMacros

@main
struct StateMachinePlugin: CompilerPlugin {
    let providingMacros: [Macro.Type] = [
        // State machine composition macros
        ComposableStateMachineMacro.self,
        NestedStateMacro.self,
        NestedStateMachineMacro.self,
        ForwardMacro.self,
        ForwardValueMacro.self,
        // Core macro for Action typealias
        StateMachineMacro.self,
    ]
}

public enum MacroError: Error, CustomStringConvertible {
    case message(String)

    public var description: String {
        switch self {
        case .message(let message): return message
        }
    }
}
