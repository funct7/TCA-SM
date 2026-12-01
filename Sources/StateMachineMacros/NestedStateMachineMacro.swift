import SwiftSyntax
import SwiftSyntaxMacros

/// Marks the parent property that provides a nested child state machine. `@ComposableStateMachine` reads it.
///
/// The property needs a type annotation: it is the child's type. Anything else is an error on the property.
public struct NestedStateMachineMacro: PeerMacro {
    public static func expansion(
        of node: AttributeSyntax,
        providingPeersOf declaration: some DeclSyntaxProtocol,
        in context: some MacroExpansionContext
    ) throws -> [DeclSyntax] {
        guard let varDecl = declaration.as(VariableDeclSyntax.self) else {
            throw MacroError.message("@NestedStateMachine can only be attached to a property")
        }
        _ = try NestedStateMachineProperty.read(varDecl)
        return []
    }
}

/// A `@NestedStateMachine` property: its name, which pairs it with a `@NestedState`, and the child's type.
struct NestedStateMachineProperty {
    let propertyName: String
    let childType: String

    static func read(_ varDecl: VariableDeclSyntax) throws -> NestedStateMachineProperty {
        guard varDecl.bindings.count == 1,
              let binding = varDecl.bindings.first,
              let identifier = binding.pattern.as(IdentifierPatternSyntax.self)
        else {
            throw MacroError.message("@NestedStateMachine requires a single property per declaration")
        }
        let propertyName = identifier.identifier.text
        guard let type = binding.typeAnnotation?.type else {
            throw MacroError.message("@NestedStateMachine on \(propertyName) requires a type annotation, such as \(propertyName): FeatureName")
        }
        return Self(propertyName: propertyName, childType: type.trimmedDescription)
    }
}
