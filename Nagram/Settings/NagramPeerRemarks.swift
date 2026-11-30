import Foundation

public extension Notification.Name {
    static let nagramPeerRemarksDidChange = Notification.Name("NagramPeerRemarksDidChange")
}

/// Only live values travel with a snapshot. A clock per installation records which
/// writes it has seen, so an old snapshot cannot bring a removed value back.
final class NagramPeerRemarkStore {
    static let shared = NagramPeerRemarkStore(defaults: NagramDemoMode.userDefaults, author: installationWriter(), redirectWriteDelay: 1.0)
    static let keyPrefix = "nagram.peerRemarkState."
    private static let redirectKeyPrefix = "nagram.peerRemarkRedirects."

    private struct Entry: Equatable {
        let name: String
        let modified: Double

        func newest(with other: Entry) -> Entry {
            if modified == other.modified { return name <= other.name ? self : other }
            return modified > other.modified ? self : other
        }
    }

    private struct Replica: Equatable {
        var clock: Double = 0
        var entries: [Int64: Entry] = [:]

        func merged(with other: Self) -> Self {
            var result = Self(clock: max(self.clock, other.clock))
            for (peer, entry) in entries {
                if entry.modified > other.clock {
                    result.entries[peer] = entry
                } else if let counterpart = other.entries[peer], counterpart.modified == entry.modified {
                    // Both sides still hold the entry, so neither has removed it.
                    result.entries[peer] = entry.newest(with: counterpart)
                }
            }
            for (peer, entry) in other.entries where entry.modified > clock {
                result.entries[peer] = entry
            }
            return result
        }
    }

    private struct Snapshot: Equatable {
        var replicas: [String: Replica] = [:]
        // A previously migrated destination keeps precedence over a late old-ID edit.
        var redirects: [Int64: Int64] = [:]
        var claimed: Set<Int64> = []

        func merged(with other: Self) -> Self {
            return Self(replicas: replicas.merging(other.replicas) { $0.merged(with: $1) }, redirects: redirects.merging(other.redirects) { local, _ in local }, claimed: claimed.union(other.claimed))
        }

        func visible(_ peer: Int64) -> Entry? {
            return replicas.values.compactMap { $0.entries[peer] }.reduce(nil) { $0?.newest(with: $1) ?? $1 }
        }

        func displayed(_ peer: Int64) -> Entry? {
            return displayed(peer, read: visible)
        }

        private func displayed(_ peer: Int64, read: (Int64) -> Entry?) -> Entry? {
            guard redirects[peer] == nil else { return nil }
            if let entry = read(peer) { return entry.name.isEmpty ? nil : entry }
            guard !claimed.contains(peer) else { return nil }
            var result: Entry?
            for (old, new) in redirects where new == peer {
                if let entry = read(old), !entry.name.isEmpty { result = result?.newest(with: entry) ?? entry }
            }
            return result
        }

        func remarks() -> [Int64: String] {
            var physical: [Int64: Entry] = [:]
            for replica in replicas.values {
                for (id, entry) in replica.entries {
                    physical[id] = physical[id]?.newest(with: entry) ?? entry
                }
            }
            var result = physical.compactMapValues { $0.name.isEmpty ? nil : $0.name }
            for old in redirects.keys { result.removeValue(forKey: old) }
            for new in Set(redirects.values) {
                result[new] = displayed(new, read: { physical[$0] })?.name
            }
            return result
        }

        mutating func clear(_ peer: Int64) {
            for author in replicas.keys {
                replicas[author]?.entries.removeValue(forKey: peer)
            }
        }

        var pendingDeletions: Set<Int64> {
            return Set(replicas.values.flatMap { $0.entries.compactMap { $0.value.name.isEmpty ? $0.key : nil } })
        }

        mutating func resolveDeletion(_ peer: Int64) {
            guard let deadline = replicas.values.compactMap({ $0.entries[peer] }).filter({ $0.name.isEmpty }).map(\.modified).max() else { return }
            for author in replicas.keys {
                if let entry = replicas[author]?.entries[peer], entry.modified <= deadline {
                    replicas[author]?.entries.removeValue(forKey: peer)
                }
            }
        }

        mutating func set(_ name: String, peer: Int64, author: String, pendingDeletion: Bool) {
            let previous = self.visible(peer)?.modified ?? 0
            let modified = max(Date().timeIntervalSinceReferenceDate, max(replicas[author]?.clock ?? 0, previous).nextUp)
            self.clear(peer)
            if !name.isEmpty || pendingDeletion {
                var replica = replicas[author] ?? Replica()
                replica.clock = modified
                replica.entries[peer] = Entry(name: name, modified: replica.clock)
                replicas[author] = replica
            }
        }

        init(replicas: [String: Replica] = [:], redirects: [Int64: Int64] = [:], claimed: Set<Int64> = []) {
            self.replicas = replicas
            self.redirects = redirects
            self.claimed = claimed
        }

        init(encoded: Any?) {
            guard let fields = encoded as? [String: Any] else { return }
            claimed = Set((fields["claimed"] as? [Int64]) ?? [])
            for (key, new) in fields["redirects"] as? [String: Int64] ?? [:] {
                if let old = Int64(key), old != new { redirects[old] = new }
            }
            for (author, values) in fields["replicas"] as? [String: [String: Any]] ?? [:] {
                guard let clock = values["clock"] as? Double, clock.isFinite else { continue }
                var replica = Replica(clock: clock)
                for (key, data) in values["entries"] as? [String: [String: Any]] ?? [:] {
                    if let id = Int64(key), let name = data["name"] as? String,
                       let modified = data["modified"] as? Double, modified.isFinite, modified <= clock {
                        replica.entries[id] = Entry(name: name, modified: modified)
                    }
                }
                replicas[author] = replica
            }
        }

        var encoded: [String: Any] {
            var records: [String: [String: Any]] = [:]
            for (author, replica) in replicas {
                let entries: [String: [String: Any]] = Dictionary(uniqueKeysWithValues: replica.entries.map {
                    (String($0.key), ["name": $0.value.name, "modified": $0.value.modified])
                })
                records[author] = ["clock": replica.clock, "entries": entries]
            }
            let mapping = Dictionary(uniqueKeysWithValues: redirects.map { (String($0.key), $0.value) })
            return ["replicas": records, "redirects": mapping, "claimed": Array(claimed)]
        }
    }

    private let defaults: UserDefaults
    private let author: String
    private let lock = NSLock()
    private var cached: [Int64: Snapshot] = [:]
    // Only server-confirmed redirects are persisted. A late iCloud import can
    // then migrate even when this device is offline.
    private var redirects: [Int64: [Int64: Int64]] = [:]
    private var checkedDestinations: [Int64: Set<Int64>] = [:]
    // The first dialog sync confirms many redirects in a row. They are written
    // together; one lost to a crash is confirmed again by the next peer update.
    private let redirectWriteDelay: TimeInterval
    private var redirectWritesScheduled: Set<Int64> = []

    // A restored iPhone must not reuse the original phone's writer identity.
    // Caches are local to the installation and excluded from device backups.
    private static func installationWriter() -> String {
        let id = UUID().uuidString
        guard let directory = try? FileManager.default.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true) else { return id }
        let file = directory.appendingPathComponent("nagram-peer-remark-writer")
        if let existing = try? String(contentsOf: file, encoding: .utf8), UUID(uuidString: existing) != nil { return existing }
        do {
            try Data(id.utf8).write(to: file, options: .withoutOverwriting)
            return id
        } catch {
            if let existing = try? String(contentsOf: file, encoding: .utf8), UUID(uuidString: existing) != nil { return existing }
            return id
        }
    }

    init(defaults: UserDefaults, author: String = UUID().uuidString, redirectWriteDelay: TimeInterval = 0.0) {
        self.defaults = defaults
        self.author = author
        self.redirectWriteDelay = redirectWriteDelay
    }

    static func accountId(forKey key: String) -> Int64? {
        guard key.hasPrefix(keyPrefix) else { return nil }
        return Int64(key.dropFirst(keyPrefix.count))
    }

    func remarks(account: Int64) -> [Int64: String] {
        lock.lock()
        defer { lock.unlock() }
        return snapshot(account: account).remarks()
    }

    func remark(account: Int64, peer: Int64) -> String? {
        lock.lock()
        defer { lock.unlock() }
        return snapshot(account: account).displayed(peer)?.name
    }

    private func snapshot(account: Int64) -> Snapshot {
        if let existing = cached[account] { return existing }
        let redirectKey = Self.redirectKeyPrefix + String(account)
        redirects[account] = Dictionary(uniqueKeysWithValues: (defaults.dictionary(forKey: redirectKey) ?? [:]).compactMap { key, value in
            guard let old = Int64(key), let new = value as? Int64 else { return nil }
            return (old, new)
        })
        let value = Snapshot(encoded: defaults.object(forKey: Self.keyPrefix + String(account)))
        cached[account] = value
        return value
    }

    private func persist(_ value: Snapshot, account: Int64) {
        cached[account] = value
        defaults.set(value.encoded, forKey: Self.keyPrefix + String(account))
    }

    func set(_ name: String?, account: Int64, peer: Int64, checkChannelMigration: Bool = false) -> Bool {
        let name = (name ?? "").components(separatedBy: .newlines).joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        lock.lock()
        defer { lock.unlock() }
        var value = snapshot(account: account)
        let peer = redirects[account]?[peer] ?? value.redirects[peer] ?? peer
        guard (value.displayed(peer)?.name ?? "") != name else { return false }
        let known = (redirects[account] ?? [:]).merging(value.redirects, uniquingKeysWith: { local, _ in local })
        let pending = name.isEmpty && checkChannelMigration && checkedDestinations[account]?.contains(peer) != true && !known.values.contains(peer)
        value.set(name, peer: peer, author: author, pendingDeletion: pending)
        for (old, new) in known where new == peer {
            value.redirects[old] = new
            value.claimed.insert(new)
            value.clear(old)
        }
        persist(value, account: account)
        return true
    }

    private func applyRedirect(from old: Int64, to new: Int64, value: inout Snapshot) {
        if value.visible(new) != nil {
            value.claimed.insert(new)
        }
        if value.visible(old) != nil || value.claimed.contains(new) { value.redirects[old] = new }
        if value.claimed.contains(new) {
            value.clear(old)
            value.resolveDeletion(new)
        }
    }

    func migrate(account: Int64, from old: Int64, to new: Int64) -> Bool {
        guard old != new else { return false }
        lock.lock()
        defer { lock.unlock() }
        let local = snapshot(account: account)
        guard redirects[account]?[old] != new else { return false }
        redirects[account, default: [:]][old] = new
        scheduleRedirectWrite(account: account)
        var value = local
        applyRedirect(from: old, to: new, value: &value)
        guard value != local else { return false }
        persist(value, account: account)
        return true
    }

    /// Called with the lock held.
    private func scheduleRedirectWrite(account: Int64) {
        guard redirectWriteDelay > 0.0 else {
            writeRedirects(account: account)
            return
        }
        guard redirectWritesScheduled.insert(account).inserted else { return }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + redirectWriteDelay) { [weak self] in
            guard let self else { return }
            self.lock.lock()
            defer { self.lock.unlock() }
            self.redirectWritesScheduled.remove(account)
            self.writeRedirects(account: account)
        }
    }

    private func writeRedirects(account: Int64) {
        let mapping = Dictionary(uniqueKeysWithValues: redirects[account, default: [:]].map { (String($0.key), $0.value) })
        defaults.set(mapping, forKey: Self.redirectKeyPrefix + String(account))
    }

    func pendingDeletions(account: Int64) -> Set<Int64> {
        lock.lock()
        defer { lock.unlock() }
        return snapshot(account: account).pendingDeletions
    }

    /// A full channel response positively identifies any old group or linked inbox.
    /// The mapping is recorded before the temporary deletion can be retired.
    func confirmDestination(account: Int64, peer: Int64) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        checkedDestinations[account, default: []].insert(peer)
        let local = snapshot(account: account)
        var value = local
        value.resolveDeletion(peer)
        guard value != local else { return false }
        persist(value, account: account)
        return true
    }

    func reconcile(account: Int64, read: () -> Any?, write: (Any) -> Void) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let local = snapshot(account: account)
        let remote = Snapshot(encoded: read())
        var merged = local.merged(with: remote)
        for (old, new) in (redirects[account] ?? [:]).merging(merged.redirects, uniquingKeysWith: { local, _ in local }) {
            if local.visible(new) != nil && merged.visible(new) == nil { merged.claimed.insert(new) }
            applyRedirect(from: old, to: new, value: &merged)
        }
        for peer in merged.pendingDeletions where checkedDestinations[account]?.contains(peer) == true { merged.resolveDeletion(peer) }
        if merged != remote { write(merged.encoded) }
        guard merged != local else { return false }
        persist(merged, account: account)
        return true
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

    func migratePeerRemark(accountPeerId: Int64, from oldPeerId: Int64, to newPeerId: Int64) {
        if NagramPeerRemarkStore.shared.migrate(account: accountPeerId, from: oldPeerId, to: newPeerId) {
            NagramSettingsCloudSync.shared.syncPeerRemarks(account: accountPeerId)
            NagramPeerRemarkStore.notify(account: accountPeerId)
        }
    }

    func pendingPeerRemarkDeletions(accountPeerId: Int64) -> Set<Int64> {
        return NagramPeerRemarkStore.shared.pendingDeletions(account: accountPeerId)
    }

    func confirmPeerRemarkDestination(accountPeerId: Int64, peerId: Int64) {
        if NagramPeerRemarkStore.shared.confirmDestination(account: accountPeerId, peer: peerId) {
            NagramSettingsCloudSync.shared.syncPeerRemarks(account: accountPeerId)
            NagramPeerRemarkStore.notify(account: accountPeerId)
        }
    }

    func setPeerRemark(_ remark: String?, accountPeerId: Int64, peerId: Int64, checkChannelMigration: Bool = false) {
        if NagramPeerRemarkStore.shared.set(remark, account: accountPeerId, peer: peerId, checkChannelMigration: checkChannelMigration) {
            NagramSettingsCloudSync.shared.syncPeerRemarks(account: accountPeerId)
            NagramPeerRemarkStore.notify(account: accountPeerId)
        }
    }
}
