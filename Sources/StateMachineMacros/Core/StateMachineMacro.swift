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

        let actionTypealias: DeclSyntax = """
        \(raw: memberAccessPrefix(of: declaration, in: context))typealias Action = StateMachineEvent<Input, IOResult>
        """

        return [actionTypealias]
    }
}
