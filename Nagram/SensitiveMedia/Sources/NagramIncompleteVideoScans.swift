import Foundation

// Entries hold only confirmed negative samples. Overlapping scans merge their
// progress under the lock; a completed or evicted scan cannot be reopened by a late writer.
final class IncompleteVideoScans: @unchecked Sendable {
    static let shared = IncompleteVideoScans()

    private final class Entry {
        let id = UUID()
        var cleared = IndexSet()
    }

    private let lock = NSLock()
    private let entries = NSCache<NSString, Entry>()

    private init() { entries.countLimit = 128 }

    func resume(_ key: String) -> (id: UUID, cleared: IndexSet) {
        lock.lock()
        defer { lock.unlock() }
        let key = key as NSString
        if let entry = entries.object(forKey: key) { return (entry.id, entry.cleared) }
        let entry = Entry()
        entries.setObject(entry, forKey: key)
        return (entry.id, entry.cleared)
    }

    func finish(_ key: String, id: UUID, completed: Bool, cleared: IndexSet) {
        lock.lock()
        defer { lock.unlock() }
        let key = key as NSString
        guard let entry = entries.object(forKey: key), entry.id == id else { return }
        if completed {
            entries.removeObject(forKey: key)
        } else {
            entry.cleared.formUnion(cleared)
        }
    }
}
