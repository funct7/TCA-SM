import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftSyntaxMacros

/// Generates `typealias Action = StateMachineEvent<Input, IOResult>` for StateMachine types.
public struct StateMachineMacro: MemberMacro {
    public static func expansion(
        of attribute: AttributeSyntax,
        providingMembersOf declaration: some DeclGroupSyntax,
        conformingTo protocols: [TypeSyntax],
        in context: some MacroExpansionContext
    ) throws -> [DeclSyntax] {
        // A state machine is a TCA Reducer, which an actor cannot be.
        guard declaration.is(StructDeclSyntax.self) else {
            throw MacroError.message("@StateMachine can only be attached to a struct")
        }

        // Get access modifier
        let accessPrefix = declaration._effectiveAccessPrefix

        // Generate the Action typealias
        let actionTypealias: DeclSyntax = """
        \(raw: accessPrefix)typealias Action = StateMachineEvent<Input, IOResult>
        """

        return [actionTypealias]
    }
}

private extension DeclGroupSyntax {
    var _effectiveAccessPrefix: String {
        for modifier in modifiers {
            let text = modifier.name.text
            if text == "public" || text == "package" {
                return text + " "
            }
        }
        return ""
    }
}
