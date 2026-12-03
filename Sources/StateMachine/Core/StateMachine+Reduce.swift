import ComposableArchitecture

public extension StateMachine {
    
    /// The transition for an action, from `reduceInput` or `reduceIOResult`. Pure: it reports nothing, so it can be
    /// called as a query, as reducer tests do.
    static func reduce(_ state: State, _ action: Action) -> Transition {
        switch action {
        case .input(let input): reduceInput(state, input)
        case .ioResult(let ioResult): reduceIOResult(state, ioResult)
        }
    }
    
}

public extension StateMachine where IOResult == Never {
    
    static func reduceIOResult(_ state: State, _ ioResult: Never) -> Transition { }

}
