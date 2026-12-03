import ComposableArchitecture

public extension StateMachine {
    
    /// The state's case name, or its type name when the state is a struct. Case names only, never values.
    static func stateName(_ state: State) -> String {
        StateMachineNames.caseName(of: state)
    }
    
    /// The event's kind and case name, e.g. `input cancel`. Case names only, never values.
    static func eventName(_ event: Action) -> String {
        switch event {
        case .input(let input): "input \(StateMachineNames.caseName(of: input))"
        case .ioResult(let ioResult): "ioResult \(StateMachineNames.caseName(of: ioResult))"
        }
    }
    
    /// The effect's case name. Case names only, never values.
    static func effectName(_ effect: IOEffect) -> String {
        StateMachineNames.caseName(of: effect)
    }
    
    /// The cancel ID's case name. Case names only, never values.
    static func cancelIDName(_ cancelID: CancelID) -> String {
        StateMachineNames.caseName(of: cancelID)
    }
    
}
