import SwiftSyntax
import SwiftSyntaxMacros

/// Marker macro for Input and IOResult enum cases whose one associated value is a child's whole Input or IOResult.
/// The `@ComposableStateMachine` macro reads this attribute.
public struct ForwardValueMacro: PeerMacro {
    public static func expansion(
        of node: AttributeSyntax,
        providingPeersOf declaration: some DeclSyntaxProtocol,
        in context: some MacroExpansionContext
    ) throws -> [DeclSyntax] {
        // Marker only - no expansion needed
        return []
    }
}
