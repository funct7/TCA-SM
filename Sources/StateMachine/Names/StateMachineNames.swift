import Foundation

/// Names of state machine values for logs and reports: case names only, never values.
///
/// States, events and effects can hold personal data (phone numbers, addresses), which must never appear in a
/// log line or a report, so these names leave out every associated value.
public enum StateMachineNames {

    /// The case name of an enum value without its associated values, or the type name of any other value.
    ///
    /// A struct, such as a composed state machine's state, gives its type name. Name one of its fields instead,
    /// e.g. `StateMachineNames.caseName(of: state.mode)`.
    ///
    /// An enum with a custom description (`CustomStringConvertible` or `CustomDebugStringConvertible`) gives its type
    /// name for a case without associated values: Swift offers no other way to read that case's name, and the
    /// description may hold values. Its cases with associated values still give their case names.
    public static func caseName(of value: Any) -> String {
        let mirror = Mirror(reflecting: value)
        guard mirror.displayStyle == .enum else { return _typeName(of: value) }
        // A case with associated values has one child, labeled with the case name.
        if let label = mirror.children.first?.label { return label }
        // A case without associated values describes itself as its case name,
        // unless the type customizes its description.
        if value is CustomStringConvertible || value is CustomDebugStringConvertible { return _typeName(of: value) }
        return String(describing: value)
    }

    private static func _typeName(of value: Any) -> String {
        String(describing: type(of: value))
    }

}
