import Foundation

/// An effect that can be cancelled by an ID.
///
/// `apply(_:for:to:)` makes each effect with a non-nil `cancelID` cancellable by that ID.
public protocol CancelableByID {
    associatedtype CancelID : Hashable & Sendable
    var cancelID: CancelID? { get }
}

extension Never : CancelableByID {
    public typealias CancelID = Never
}

public extension CancelableByID where CancelID == Never {
    var cancelID: Never? { nil }
}
