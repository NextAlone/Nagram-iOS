import Foundation

public extension Notification.Name {
    static let nagramPeerRemarksDidChange = Notification.Name("NagramPeerRemarksDidChange")
}

/// One iCloud key per Telegram account. Merge individual edits so that devices
/// editing different chats offline cannot overwrite each other's changes.
final class NagramPeerRemarkStore {
    static let shared = NagramPeerRemarkStore(defaults: NagramDemoMode.userDefaults)
    static let keyPrefix = "nagram.peerRemarks."

    struct Entry: Equatable {
        let name: String
        let modified: Double

        func newest(with other: Self) -> Self {
            if self.modified == other.modified {
                // Deterministic even if two devices save at exactly the same instant.
                return self.name < other.name ? self : other
            }
            return self.modified > other.modified ? self : other
        }
    }

    private let defaults: UserDefaults
    private let lock = NSLock()
    private var cached: [Int64: [Int64: Entry]] = [:]

    init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    static func accountId(forKey key: String) -> Int64? {
        guard key.hasPrefix(keyPrefix) else { return nil }
        return Int64(key.dropFirst(keyPrefix.count))
    }

    func remarks(account: Int64) -> [Int64: String] {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.entries(account: account).compactMapValues { $0.name.isEmpty ? nil : $0.name }
    }

    func remark(account: Int64, peer: Int64) -> String? {
        self.lock.lock()
        defer { self.lock.unlock() }
        guard let name = self.entries(account: account)[peer]?.name, !name.isEmpty else { return nil }
        return name
    }

    func set(_ name: String?, account: Int64, peer: Int64) -> Bool {
        let name = (name ?? "").components(separatedBy: .newlines).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        self.lock.lock()
        defer { self.lock.unlock() }
        var entries = self.entries(account: account)
        guard (entries[peer]?.name ?? "") != name else { return false }
        let now = Date().timeIntervalSinceReferenceDate
        // Keep deletions as dated entries so an offline device cannot resurrect them.
        entries[peer] = Entry(name: name, modified: max(now, entries[peer]?.modified.nextUp ?? now))
        self.persist(entries, account: account)
        return true
    }

    /// Read and publish the snapshot while holding the same lock as local edits.
    /// A remote change can arrive on a different thread from the profile editor.
    func reconcile(account: Int64, read: () -> Any?, write: (Any) -> Void) -> Bool {
        self.lock.lock()
        defer { self.lock.unlock() }
        let local = self.entries(account: account)
        let remote = Self.decode(read())
        let merged = local.merging(remote) { $0.newest(with: $1) }
        if merged != remote {
            write(Self.encode(merged))
        }
        if merged != local {
            self.persist(merged, account: account)
            return true
        }
        return false
    }

    private func entries(account: Int64) -> [Int64: Entry] {
        if let entries = self.cached[account] { return entries }
        let entries = Self.decode(self.defaults.object(forKey: Self.keyPrefix + String(account)))
        self.cached[account] = entries
        return entries
    }

    private func persist(_ entries: [Int64: Entry], account: Int64) {
        self.cached[account] = entries
        self.defaults.set(Self.encode(entries), forKey: Self.keyPrefix + String(account))
    }

    private static func encode(_ entries: [Int64: Entry]) -> [String: [String: Any]] {
        return Dictionary(uniqueKeysWithValues: entries.map { id, entry in
            (String(id), ["name": entry.name, "modified": entry.modified])
        })
    }

    private static func decode(_ value: Any?) -> [Int64: Entry] {
        guard let records = value as? [String: [String: Any]] else { return [:] }
        var entries: [Int64: Entry] = [:]
        for (key, fields) in records {
            if let id = Int64(key), let name = fields["name"] as? String,
               let modified = fields["modified"] as? Double, modified.isFinite {
                entries[id] = Entry(name: name, modified: modified)
            }
        }
        return entries
    }

    static func notify(account: Int64) {
        NotificationCenter.default.post(name: .nagramPeerRemarksDidChange, object: nil, userInfo: ["accountPeerId": account])
    }
}

public extension NagramSettings {
    func peerRemarks(accountPeerId: Int64) -> [Int64: String] {
        return NagramPeerRemarkStore.shared.remarks(account: accountPeerId)
    }

    func peerRemark(accountPeerId: Int64, peerId: Int64) -> String? {
        return NagramPeerRemarkStore.shared.remark(account: accountPeerId, peer: peerId)
    }

    func setPeerRemark(_ remark: String?, accountPeerId: Int64, peerId: Int64) {
        if NagramPeerRemarkStore.shared.set(remark, account: accountPeerId, peer: peerId) {
            NagramSettingsCloudSync.shared.syncPeerRemarks(account: accountPeerId)
            NagramPeerRemarkStore.notify(account: accountPeerId)
        }
    }
}
