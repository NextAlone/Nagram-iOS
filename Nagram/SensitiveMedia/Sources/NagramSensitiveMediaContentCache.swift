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

    func verdict(at url: URL, analyze: @escaping () async throws -> Bool?) async throws -> Bool? {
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
                        try? Data([verdict ? 1 : 0]).write(to: url, options: .atomic)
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

func nagramContentVerdict(_ content: NagramAnalysisContent, directory: URL, namespace: String, allowsPersistentCache: Bool = true, analyze: @escaping () async throws -> Bool?) async throws -> Bool? {
    try Task.checkCancellation()
    guard allowsPersistentCache, let key = await ContentAnalysisRequests.shared.cacheKey() else {
        return try await analyze()
    }
    let tag = try content.cacheTag(using: key)
    let url = directory.appendingPathComponent("nagram-sensitive-verdict-\(namespace)-\(tag)")
    return try await ContentAnalysisRequests.shared.verdict(at: url, analyze: analyze)
}

let nagramSensitiveMediaCacheGeneration: String = {
    let os = ProcessInfo.processInfo.operatingSystemVersion
    return "v2-\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)"
}()

// Policies can change while analyses are running. Keep every policy for the
// current OS, and discard older generations even when analysis is disabled.
public func nagramRemoveLegacySensitiveMediaCache(in directory: URL) {
    let marker = directory.appendingPathComponent(".nagram-sensitive-cache-v2")
    let generation = Data(nagramSensitiveMediaCacheGeneration.utf8)
    guard (try? Data(contentsOf: marker)) != generation else { return }
    let files = FileManager.default
    guard let names = try? files.contentsOfDirectory(atPath: directory.path) else { return }
    let currentPrefix = nagramSensitiveMediaCacheGeneration + "-"
    for name in names {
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
        guard namespace.hasPrefix("v1-") || (namespace.hasPrefix("v2-") && !namespace.hasPrefix(currentPrefix)) else { continue }
        if unlink(directory.appendingPathComponent(name).path) != 0 && errno != ENOENT { return }
    }
    try? generation.write(to: marker, options: .atomic)
}
