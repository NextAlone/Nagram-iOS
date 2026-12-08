import Foundation

public enum NagramChatListRowSize: String, CaseIterable {
    case compact
    case small
    case medium
    case standard

    public var allowsThreeLinePreview: Bool {
        return self == .medium || self == .standard
    }

    /// Keep both existing layouts exact and divide the distance between them into equal steps.
    public func interpolate(from standard: CGFloat, to compact: CGFloat) -> CGFloat {
        switch self {
        case .compact:
            return compact
        case .small:
            return compact + (standard - compact) / 3.0
        case .medium:
            return standard + (compact - standard) / 3.0
        case .standard:
            return standard
        }
    }
}
