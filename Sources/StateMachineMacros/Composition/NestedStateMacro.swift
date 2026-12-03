import SwiftSyntax
import SwiftSyntaxMacros

/// Marks a State property that holds a child state machine's state. `@ComposableStateMachine` reads it.
///
/// The property's type must be the child's state, `FeatureName.State`, either annotated or named by its
/// initializer (`FeatureName.State()`). Anything else is an error on the property.
public struct NestedStateMacro: PeerMacro {
    public static func expansion(
        of node: AttributeSyntax,
        providingPeersOf declaration: some DeclSyntaxProtocol,
        in context: some MacroExpansionContext
    ) throws -> [DeclSyntax] {
        guard let varDecl = declaration.as(VariableDeclSyntax.self) else {
            throw MacroError.message("@NestedState can only be attached to a property")
        }
        _ = try NestedStateProperty.read(varDecl)
        return []
    }
}

/// A `@NestedState` property: its name and the child state machine's type.
struct NestedStateProperty {
    let propertyName: String
    let featureName: String

    /// Reads each property a `@NestedState` declaration binds. Throws when a child state's type cannot be read.
    static func read(_ varDecl: VariableDeclSyntax) throws -> [NestedStateProperty] {
        try varDecl.bindings.compactMap { binding in
            guard let identifier = binding.pattern.as(IdentifierPatternSyntax.self) else { return nil }
            return try _read(binding, named: identifier.identifier.text)
        }
    }

    private static func _read(_ binding: PatternBindingSyntax, named propertyName: String) throws -> Self {
        if let type = binding.typeAnnotation?.type {
            let stateType = type.trimmedDescription
            guard let featureName = _featureName(ofStateType: stateType) else {
                throw MacroError.message("@NestedState on \(propertyName) requires a child state of type FeatureName.State (got \(stateType))")
            }
            return Self(propertyName: propertyName, featureName: featureName)
        }

        let initializer = binding.initializer?.value
        guard let stateType = initializer.flatMap(_stateType(initializedBy:)),
              let featureName = _featureName(ofStateType: stateType)
        else {
            let got = initializer.map { " from \($0.trimmedDescription)" } ?? ""
            throw MacroError.message("@NestedState on \(propertyName) cannot read the child state's type\(got); annotate it as FeatureName.State")
        }
        return Self(propertyName: propertyName, featureName: featureName)
    }

    /// `CounterFeature.State` → `CounterFeature`, `SomeModule.CounterFeature.State` → `SomeModule.CounterFeature`.
    private static func _featureName(ofStateType stateType: String) -> String? {
        guard stateType.hasSuffix(".State") else { return nil }
        return String(stateType.dropLast(".State".count))
    }

    /// The type an initializer names: `CounterFeature.State()` or `CounterFeature.State`.
    private static func _stateType(initializedBy expression: ExprSyntax) -> String? {
        if let call = expression.as(FunctionCallExprSyntax.self) {
            return call.calledExpression.trimmedDescription
        }
        if let memberAccess = expression.as(MemberAccessExprSyntax.self) {
            return memberAccess.trimmedDescription
        }
        return nil
    }
}
