import Foundation

public func nagramMatchingPeerRemarkIds(remarks: [Int64: String], query: String) -> Set<Int64> {
    let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !query.isEmpty else {
        return []
    }
    return Set(remarks.compactMap { peerId, remark in
        remark.localizedStandardContains(query) ? peerId : nil
    })
}
