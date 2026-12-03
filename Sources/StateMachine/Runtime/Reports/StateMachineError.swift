import Foundation

/// A mistake a state machine made at runtime, such as an `undefined` transition.
///
/// It names only types and enum cases, never associated values: states, events and effects can hold
/// personal data.
public struct StateMachineError : Error, Equatable, Sendable {
    public enum Kind : Equatable, Sendable {
        /// The state machine returned `.undefined`. It was applied like `.identity`.
        case undefinedTransition
        /// One `.effect(…)` listed this effect more than once. It started once.
        case duplicateEffect(effect: String)
    }

    public let kind: Kind
    /// The state machine's type, e.g. `App.Feature`.
    public let feature: String
    /// The case of the state the event arrived in.
    public let state: String
    /// The event's kind and case, e.g. `input cancel`.
    public let event: String
}

public extension StateMachineError {
    /// An error with the given names, for example to test a reporter. The runtime makes its own.
    static func make(kind: Kind, feature: String, state: String, event: String) -> Self {
        Self(kind: kind, feature: feature, state: state, event: event)
    }
}

extension StateMachineError : CustomStringConvertible {
    public var description: String {
        switch kind {
        case .undefinedTransition:
            "Undefined transition in \(feature): state \(state), \(event)"
        case .duplicateEffect(let effect):
            "Duplicate effect in \(feature): state \(state), \(event), effect \(effect)"
        }
    }
}

/// Lets reporters that take an `NSError`, such as Crashlytics, group errors by kind and keep the case names.
extension StateMachineError : CustomNSError {
    public static var errorDomain: String { "StateMachine.StateMachineError" }

    public var errorCode: Int {
        switch kind {
        case .undefinedTransition: 1
        case .duplicateEffect: 2
        }
    }

    public var errorUserInfo: [String : Any] {
        var userInfo: [String : Any] = [
            NSLocalizedDescriptionKey: description,
            "feature": feature,
            "state": state,
            "event": event,
        ]
        if case .duplicateEffect(let effect) = kind {
            userInfo["effect"] = effect
        }
        return userInfo
    }
}
