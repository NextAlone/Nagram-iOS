import CryptoKit
import Foundation
import Security

enum NagramAnalysisContent {
    case file(String)
    case bytes(Data)

    fileprivate func cacheTag(using key: SymmetricKey) throws -> String {
        var hash = HMAC<SHA256>(key: key)
        let chunkSize = 1024 * 1024
        switch self {
        case let .file(path):
            let file = try FileHandle(forReadingFrom: URL(fileURLWithPath: path))
            defer { try? file.close() }
            while true {
                try Task.checkCancellation()
                guard let chunk = try file.read(upToCount: chunkSize), !chunk.isEmpty else { break }
                hash.update(data: chunk)
            }
        case let .bytes(data):
            var start = data.startIndex
            while start < data.endIndex {
                try Task.checkCancellation()
                let end = start + min(chunkSize, data.endIndex - start)
                hash.update(data: data[start ..< end])
                start = end
            }
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

// Different Telegram resources can supply the same content at the same time.
// Give each caller its own cancellable wait on the single classifier invocation.
private actor ContentAnalysisRequests {
    static let shared = ContentAnalysisRequests()
    private var storedKey: SymmetricKey?

    func cacheKey() -> SymmetricKey? {
        if let storedKey { return storedKey }
        let item: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: (Bundle.main.bundleIdentifier ?? "Nagram") + ".sensitive-media-cache",
            kSecAttrAccount as String: "content-hmac",
            kSecAttrSynchronizable as String: false
        ]
        var query = item
        query[kSecReturnData as String] = true
        var value: CFTypeRef?
        var status = SecItemCopyMatching(query as CFDictionary, &value)
        if status == errSecItemNotFound {
            let key = SymmetricKey(size: .bits256)
            var attributes = item
            attributes[kSecValueData as String] = key.withUnsafeBytes { Data($0) }
            attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            status = SecItemAdd(attributes as CFDictionary, nil)
            if status == errSecSuccess {
                self.storedKey = key
                return key
            }
            // Another process may have created the key between lookup and insertion.
            guard status == errSecDuplicateItem else { return nil }
            status = SecItemCopyMatching(query as CFDictionary, &value)
        }
        guard status == errSecSuccess, let bytes = value as? Data, bytes.count == 32 else { return nil }
        let key = SymmetricKey(data: bytes)
        self.storedKey = key
        return key
    }

    private final class Request {
        var waiters: [UUID: CheckedContinuation<Bool?, Error>] = [:]
        var task: Task<Void, Never>?
    }
    private var requests: [URL: Request] = [:]

    func verdict(at url: URL, didWrite: @escaping (URL) -> Void, analyze: @escaping () async throws -> Bool?) async throws -> Bool? {
        try Task.checkCancellation()
        if let bytes = try? Data(contentsOf: url), bytes.count == 1, let flag = bytes.first, flag <= 1 {
            return flag == 1
        }
        let id = UUID()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                guard !Task.isCancelled else {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                if let existing = self.requests[url] {
                    existing.waiters[id] = continuation
                    return
                }
                let request = Request()
                request.waiters[id] = continuation
                self.requests[url] = request
                request.task = Task {
                    let result: Result<Bool?, Error>
                    do {
                        result = .success(try await analyze())
                    } catch {
                        result = .failure(error)
                    }
                    guard self.requests[url] === request else { return }
                    self.requests.removeValue(forKey: url)
                    if case let .success(verdict?) = result {
                        nagramWriteSensitiveMediaCache(Data([verdict ? 1 : 0]), at: url, didWrite: didWrite)
                    }
                    for waiter in request.waiters.values { waiter.resume(with: result) }
                }
            }
        } onCancel: {
            Task { await self.cancel(at: url, id: id) }
        }
    }

    private func cancel(at url: URL, id: UUID) {
        guard let request = requests[url], let waiter = request.waiters.removeValue(forKey: id) else { return }
        if request.waiters.isEmpty {
            requests.removeValue(forKey: url)
            request.task?.cancel()
        }
        waiter.resume(throwing: CancellationError())
    }
}

func nagramWriteSensitiveMediaCache(_ data: Data, at url: URL, didWrite: (URL) -> Void) {
    if (try? data.write(to: url, options: .atomic)) != nil {
        didWrite(url)
    }
}

func nagramContentVerdict(_ content: NagramAnalysisContent, directory: URL, namespace: String, allowsPersistentCache: Bool = true, didWrite: @escaping (URL) -> Void, analyze: @escaping (_ contentKey: String?) async throws -> Bool?) async throws -> Bool? {
    try Task.checkCancellation()
    guard allowsPersistentCache, let key = await ContentAnalysisRequests.shared.cacheKey() else {
        return try await analyze(nil)
    }
    let tag = try content.cacheTag(using: key)
    let url = directory.appendingPathComponent("nagram-sensitive-verdict-\(namespace)-\(tag)")
    return try await ContentAnalysisRequests.shared.verdict(at: url, didWrite: didWrite) { try await analyze(url.path) }
}

let nagramSensitiveMediaCacheGeneration: String = {
    let os = ProcessInfo.processInfo.operatingSystemVersion
    return "v2-\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)"
}()

// A verdict is cheap to recompute but even a one-byte file takes a directory entry.
private let cacheEntryLimit = 8192
private let cacheSweepInterval = 256
private let maintenanceQueue = DispatchQueue(label: "NagramSensitiveMedia.cacheMaintenance", qos: .utility)
private var writesUntilSweep: [URL: Int] = [:] // Only accessed on maintenanceQueue.

public func nagramMaintainSensitiveMediaCache(in directory: URL, refreshSizes: @escaping ([URL]) -> Void) {
    maintenanceQueue.async {
        let count = nagramPruneSensitiveMediaCache(in: directory, limit: cacheEntryLimit, registerExisting: true, refreshSizes: refreshSizes)
        writesUntilSweep[directory] = sweepInterval(afterKeeping: count)
    }
}

func nagramSensitiveMediaCacheDidWrite(at url: URL, refreshSizes: @escaping ([URL]) -> Void) {
    refreshSizes([url])
    maintenanceQueue.async {
        let directory = url.deletingLastPathComponent()
        let remaining = (writesUntilSweep[directory] ?? cacheSweepInterval) - 1
        if remaining > 0 {
            writesUntilSweep[directory] = remaining
        } else {
            let count = nagramPruneSensitiveMediaCache(in: directory, limit: cacheEntryLimit, registerExisting: false, refreshSizes: refreshSizes)
            writesUntilSweep[directory] = sweepInterval(afterKeeping: count)
        }
    }
}

private func sweepInterval(afterKeeping count: Int) -> Int {
    return max(cacheSweepInterval, cacheEntryLimit - count)
}

// Account startup also reconciles sizes after an interrupted write or an upgrade
// from a release that did not report cache sizes. Later sweeps only report removals.
@discardableResult
func nagramPruneSensitiveMediaCache(in directory: URL, limit: Int, registerExisting: Bool, refreshSizes: ([URL]) -> Void) -> Int {
    let files = FileManager.default
    guard let names = try? files.contentsOfDirectory(atPath: directory.path) else { return limit }
    let currentPrefix = nagramSensitiveMediaCacheGeneration + "-"
    var current: [URL] = []
    var removed: [URL] = []
    func remove(_ url: URL) {
        if unlink(url.path) == 0 || errno == ENOENT {
            removed.append(url)
        }
    }
    for name in names {
        if name == ".nagram-sensitive-cache-v2" {
            remove(directory.appendingPathComponent(name))
            continue
        }
        let namespace: Substring
        if let separator = name.lastIndex(of: ":") {
            let representation = name[name.index(after: separator)...]
            guard representation.hasPrefix("nagram-sensitive-") else { continue }
            namespace = representation.dropFirst("nagram-sensitive-".count)
        } else if name.hasPrefix("nagram-sensitive-verdict-") {
            namespace = name.dropFirst("nagram-sensitive-verdict-".count)
        } else if name.hasPrefix("nagram-sensitive-content-v1-") {
            namespace = name.dropFirst("nagram-sensitive-content-".count)
        } else {
            continue
        }
        let url = directory.appendingPathComponent(name)
        if namespace.hasPrefix(currentPrefix) {
            current.append(url)
        } else if namespace.hasPrefix("v1-") || namespace.hasPrefix("v2-") {
            remove(url)
        }
    }
    if current.count > limit {
        let dated = current.compactMap { url -> (url: URL, modified: Date)? in
            guard let modified = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate else { return nil }
            return (url, modified)
        }.sorted { lhs, rhs in
            if lhs.modified != rhs.modified { return lhs.modified < rhs.modified }
            return lhs.url.lastPathComponent < rhs.url.lastPathComponent
        }
        for entry in dated.prefix(current.count - limit) {
            remove(entry.url)
        }
    }
    // The index reads actual sizes on MediaBox's data queue, including racing rewrites.
    refreshSizes(registerExisting ? Array(Set(current + removed)) : removed)
    return min(current.count, limit)
}
