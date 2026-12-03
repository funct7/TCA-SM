import SwiftSyntax
import SwiftSyntaxMacros

/// The access modifier for the members a macro adds to a declaration, with a trailing space, or "" for internal.
///
/// The declaration's own `public` or `package` counts. Without an access modifier of its own, a declaration in an
/// extension takes the extension's, as Swift does: `public extension Namespace { struct Feature }` is public.
func memberAccessPrefix(of declaration: some DeclGroupSyntax, in context: some MacroExpansionContext) -> String {
    if let own = _accessModifier(in: declaration.modifiers) {
        return _prefix(for: own)
    }
    // The innermost context that isn't the declaration itself.
    let enclosing = context.lexicalContext.first { !_isDeclaration($0, declaration) }
    guard let extensionDecl = enclosing?.as(ExtensionDeclSyntax.self),
          let inherited = _accessModifier(in: extensionDecl.modifiers) else { return "" }
    return _prefix(for: inherited)
}

private let _accessModifiers: Set<String> = ["open", "public", "package", "internal", "fileprivate", "private"]

private func _accessModifier(in modifiers: DeclModifierListSyntax) -> String? {
    modifiers.first { _accessModifiers.contains($0.name.text) }?.name.text
}

private func _prefix(for modifier: String) -> String {
    switch modifier {
    case "open", "public": "public "
    case "package": "package "
    default: ""
    }
}

/// Whether a lexical context is the declaration the macro is attached to. Macros that add members accept only structs.
private func _isDeclaration(_ context: Syntax, _ declaration: some DeclGroupSyntax) -> Bool {
    guard let contextStruct = context.as(StructDeclSyntax.self),
          let declarationStruct = declaration.as(StructDeclSyntax.self) else { return false }
    return contextStruct.name.text == declarationStruct.name.text
}
