import ComposableArchitecture

/// Collects reported issues instead of failing the test, so a test can check their messages.
struct IssueCollector: IssueReporter {
    let messages = LockIsolated<[String]>([])
    
    func reportIssue(
        _ message: @autoclosure () -> String?,
        severity: IssueSeverity,
        fileID: StaticString,
        filePath: StaticString,
        line: UInt,
        column: UInt
    ) {
        let message = message() ?? ""
        messages.withValue { $0.append(message) }
    }
}
