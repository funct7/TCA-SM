import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftSyntaxMacros
import Foundation

/// Generates `body` with `NestedStateMachine` reducers for state machine composition.
///
/// Reads:
/// - `@NestedState` markers on State properties to discover child state paths
/// - `@NestedStateMachine` markers on parent properties that provide child instances
/// - `@Forward` markers on Input/IOResult enum cases to discover action mappings
public struct ComposableStateMachineMacro: MemberMacro {
    public static func expansion(
        of attribute: AttributeSyntax,
        providingMembersOf declaration: some DeclGroupSyntax,
        conformingTo protocols: [TypeSyntax],
        in context: some MacroExpansionContext
    ) throws -> [DeclSyntax] {
        let analyzer = try CompositionAnalyzer.analyze(declaration: declaration, in: context)
        return analyzer.makeGeneratedMembers()
    }
}
