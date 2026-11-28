import Foundation

public extension Notification.Name {
    static let nagramPeerRemarksDidChange = Notification.Name("NagramPeerRemarksDidChange")
}

/// Only live values travel with a snapshot. A clock per installation records which
/// writes it has seen, so an old snapshot cannot bring a removed value back.
final class NagramPeerRemarkStore {
    static let shared = NagramPeerRemarkStore(defaults: NagramDemoMode.userDefaults, author: installationWriter())
    static let keyPrefix = "nagram.peerRemarkState."
    static let legacyKeyPrefix = "nagram.peerRemarks."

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
                    // The original schema broke equal timestamp conflicts by name.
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
            var result = Self(replicas: replicas.merging(other.replicas) { $0.merged(with: $1) }, redirects: redirects.merging(other.redirects) { local, _ in local }, claimed: claimed.union(other.claimed))
            // A v1 client knows only wall-clock timestamps. Carry its deletion
            // into the observed history of all older v2 writes to this peer.
            for (writer, replica) in result.replicas {
                for (peer, entry) in replica.entries {
                    if let legacy = result.replicas[String(peer)], legacy.entries[peer] == nil, entry.modified <= legacy.clock {
                        result.replicas[writer]?.entries.removeValue(forKey: peer)
                    }
                }
            }
            return result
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
            let legacy = String(peer)
            let previous = max(self.visible(peer)?.modified ?? 0, replicas[legacy]?.clock ?? 0)
            let modified = max(Date().timeIntervalSinceReferenceDate, max(replicas[author]?.clock ?? 0, previous).nextUp)
            self.clear(peer)
            if replicas[legacy] != nil {
                replicas[legacy]?.clock = modified
            }
            if !name.isEmpty || pendingDeletion {
                var replica = replicas[author] ?? Replica()
                // Keep a new write above the legacy removal fence.
                replica.clock = modified.nextUp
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
            for (key, clock) in fields["legacyClocks"] as? [String: Double] ?? [:] where Int64(key) != nil && clock.isFinite {
                replicas[key] = Replica(clock: clock)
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

        init(legacy: Any?) {
            // Old records had no writer identity. Give each old peer a stable
            // writer so two different devices can independently import the same edit.
            for (key, fields) in legacy as? [String: [String: Any]] ?? [:] {
                guard let id = Int64(key), let name = fields["name"] as? String,
                      let modified = fields["modified"] as? Double, modified.isFinite else { continue }
                replicas[key] = Replica(clock: modified, entries: name.isEmpty ? [:] : [id: Entry(name: name, modified: modified)])
            }
        }

        var encoded: [String: Any] {
            var legacyClocks: [String: Double] = [:]
            var records: [String: [String: Any]] = [:]
            for (author, replica) in replicas {
                if replica.entries.isEmpty, Int64(author) != nil {
                    legacyClocks[author] = replica.clock
                    continue
                }
                let entries: [String: [String: Any]] = Dictionary(uniqueKeysWithValues: replica.entries.map {
                    (String($0.key), ["name": $0.value.name, "modified": $0.value.modified])
                })
                records[author] = ["clock": replica.clock, "entries": entries]
            }
            let mapping = Dictionary(uniqueKeysWithValues: redirects.map { (String($0.key), $0.value) })
            return ["replicas": records, "legacyClocks": legacyClocks, "redirects": mapping, "claimed": Array(claimed)]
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

    init(defaults: UserDefaults, author: String = UUID().uuidString) {
        self.defaults = defaults
        self.author = author
    }

    static func accountId(forKey key: String) -> Int64? {
        for prefix in [keyPrefix, legacyKeyPrefix] where key.hasPrefix(prefix) {
            return Int64(key.dropFirst(prefix.count))
        }
        return nil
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
        let redirectKey = "nagram.peerRemarkRedirects." + String(account)
        redirects[account] = Dictionary(uniqueKeysWithValues: (defaults.dictionary(forKey: redirectKey) ?? [:]).compactMap { key, value in
            guard let old = Int64(key), let new = value as? Int64 else { return nil }
            return (old, new)
        })
        let key = Self.keyPrefix + String(account)
        let legacyKey = Self.legacyKeyPrefix + String(account)
        var value = Snapshot(encoded: defaults.object(forKey: key))
        if let legacy = defaults.object(forKey: legacyKey) {
            value = value.merged(with: Snapshot(legacy: legacy))
            defaults.set(value.encoded, forKey: key)
            defaults.removeObject(forKey: legacyKey)
        }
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
        if value.visible(new) != nil || value.replicas[String(new)] != nil {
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
        let mapping = Dictionary(uniqueKeysWithValues: redirects[account, default: [:]].map { (String($0.key), $0.value) })
        defaults.set(mapping, forKey: "nagram.peerRemarkRedirects." + String(account))
        var value = local
        applyRedirect(from: old, to: new, value: &value)
        guard value != local else { return false }
        persist(value, account: account)
        return true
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

    func reconcile(account: Int64, legacy: Any? = nil, read: () -> Any?, write: (Any) -> Void) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let local = snapshot(account: account)
        let remote = Snapshot(encoded: read())
        var merged = local.merged(with: remote).merged(with: Snapshot(legacy: legacy))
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
