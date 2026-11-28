import NagramSettings
import SwiftSignalKit
import TelegramCore

public extension EnginePeer {
    /// A channel and its direct-message inbox share one personal name, even if
    /// the main channel object has not been loaded alongside the inbox.
    var nagramPeerRemarkId: Id? {
        switch self {
        case let .channel(channel):
            return channel.isMonoForum ? channel.linkedMonoforumId : channel.id
        case let .legacyGroup(group):
            return group.id
        default:
            return nil
        }
    }

    func nagramPeerRemark(in remarks: [Int64: String]) -> String? {
        return self.nagramPeerRemarkId.flatMap { remarks[$0.toInt64()] }
    }

    func nagramPeerRemark(accountPeerId: Id) -> String? {
        return self.nagramPeerRemarkId.flatMap {
            NagramSettings.shared.peerRemark(accountPeerId: accountPeerId.toInt64(), peerId: $0.toInt64())
        }
    }
}

public func nagramPeerRemarkSignal(engine: TelegramEngine, accountPeerId: EnginePeer.Id, peerId: EnginePeer.Id) -> Signal<String?, NoError> {
    return engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
    |> map { $0?.nagramPeerRemarkId }
    |> distinctUntilChanged
    |> mapToSignal { id -> Signal<String?, NoError> in
        guard let id else { return .single(nil) }
        return nagramPeerRemarkSignal(accountPeerId: accountPeerId.toInt64(), peerId: id.toInt64())
    }
}
