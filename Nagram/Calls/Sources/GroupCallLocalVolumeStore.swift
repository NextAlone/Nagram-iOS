import Foundation

public final class GroupCallLocalVolumeStore<PeerKey: Hashable> {
    public let localOnly: Bool
    private var volumes: [PeerKey: Int32] = [:]
    private var muted: Set<PeerKey> = []

    public init(localOnly: Bool) {
        self.localOnly = localOnly
    }

    public func hasOverride(for peerId: PeerKey) -> Bool {
        return self.volumes[peerId] != nil || self.muted.contains(peerId)
    }

    public func isMuted(_ peerId: PeerKey) -> Bool {
        return self.muted.contains(peerId)
    }

    public func volume(for peerId: PeerKey, serverVolume: Int32) -> Int32 {
        if self.muted.contains(peerId) {
            return 0
        }
        return self.volumes[peerId] ?? serverVolume
    }

    public func set(peerId: PeerKey, volume: Int32) {
        if volume <= 0 {
            self.muted.insert(peerId)
        } else {
            self.muted.remove(peerId)
            self.volumes[peerId] = volume
        }
    }

    public func unmute(_ peerId: PeerKey) {
        self.muted.remove(peerId)
    }

    public func reset(_ peerId: PeerKey) {
        self.muted.remove(peerId)
        self.volumes.removeValue(forKey: peerId)
    }

    public func blocksEdit(isSelf: Bool, mute: Bool?, volume: Int32?) -> Bool {
        return self.localOnly && !isSelf && (mute != nil || volume != nil)
    }
}
