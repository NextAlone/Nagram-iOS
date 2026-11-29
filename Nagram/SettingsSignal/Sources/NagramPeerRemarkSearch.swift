import NagramSettings
import SwiftSignalKit

public func nagramMatchingPeerRemarkIdsSignal(accountPeerId: Int64, query: String) -> Signal<Set<Int64>, NoError> {
    return nagramPeerRemarksSignal(accountPeerId: accountPeerId)
    |> map { nagramMatchingPeerRemarkIds(remarks: $0, query: query) }
    |> distinctUntilChanged
}
