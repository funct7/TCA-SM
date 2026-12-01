import Foundation
import ComposableArchitecture

/// A state machine's action: an `Input` from outside, or an `IOResult` from one of its effects.
///
/// `@CasePathable`, so `\.input` and `\.ioResult` are case key paths, as `Runtimes.make` uses to accept only inputs.
@CasePathable
@dynamicMemberLookup
public enum StateMachineEvent<Input, IOResult>
where Input : Sendable, IOResult : Sendable {
    case input(Input)
    case ioResult(IOResult)
}

extension StateMachineEvent : Sendable { }
