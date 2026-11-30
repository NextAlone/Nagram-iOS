import CryptoKit
import Foundation

enum NagramAnalysisContent {
    case file(String)
    case bytes(Data)

    fileprivate func digest() throws -> String {
        var hash = SHA256()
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

func nagramContentVerdict(_ content: NagramAnalysisContent, directory: URL, namespace: String, analyze: @escaping () async throws -> Bool?) async throws -> Bool? {
    try Task.checkCancellation()
    let digest = try content.digest()
    // Keep files directly in the account's MediaBox cache so its normal cleanup
    // can remove them. The caller supplies the policy and input kind as namespace.
    let url = directory.appendingPathComponent("nagram-sensitive-content-\(namespace)-\(digest)")
    return try await ContentAnalysisRequests.shared.verdict(at: url, analyze: analyze)
}
