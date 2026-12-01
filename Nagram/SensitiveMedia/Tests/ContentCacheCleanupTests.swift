import Foundation

// swiftc Nagram/SensitiveMedia/Sources/NagramSensitiveMediaContentCache.swift Nagram/SensitiveMedia/Tests/ContentCacheCleanupTests.swift -o /tmp/nagram-cache-cleanup-tests
@main
private enum ContentCacheCleanupTests {
    static func main() throws {
        let files = FileManager.default
        let directory = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: directory) }

        let marker = directory.appendingPathComponent(".nagram-sensitive-cache-v2")
        // The previous migration wrote the OS generation without indexing current records.
        try Data(nagramSensitiveMediaCacheGeneration.utf8).write(to: marker)
        let current = nagramSensitiveMediaCacheGeneration
        let old = current + "0" // Shares a prefix, but has a different OS patch.
        let tag = String(repeating: "a", count: 64)
        let stale = [
            "nagram-sensitive-content-v1-\(tag)",
            "cloud:photo:nagram-sensitive-v1-image",
            "nagram-sensitive-verdict-\(old)-1-image-\(tag)",
            "cloud:photo:nagram-sensitive-\(old)-1-prefix-2048",
            "cloud:video:nagram-sensitive-\(old)-2-video"
        ]
        let retained = [
            "nagram-sensitive-verdict-\(current)-1-image-\(tag)",
            "nagram-sensitive-verdict-\(current)-2-video-\(tag)",
            "cloud:video:nagram-sensitive-\(current)-2-video",
            "cloud:thumbnail",
            "nagram-sensitive-verdict-\(old)-1-image-\(tag):thumbnail",
            "cloud:nagram-sensitive-v1-image:unrelated"
        ]
        for name in stale + retained {
            try Data([1]).write(to: directory.appendingPathComponent(name))
        }
        var refreshed = Set<String>()
        func prune(limit: Int = 8192, registerExisting: Bool = false) {
            refreshed.removeAll()
            nagramPruneSensitiveMediaCache(in: directory, limit: limit, registerExisting: registerExisting) { urls in
                refreshed.formUnion(urls.map(\.lastPathComponent))
            }
        }
        prune(registerExisting: true)
        precondition(refreshed == Set(stale + retained.prefix(3) + [marker.lastPathComponent]))
        let after = try files.contentsOfDirectory(atPath: directory.path)
        precondition(Set(after) == Set(retained))

        // Routine sweeps only report removed files.
        prune()
        precondition(refreshed.isEmpty)

        // Retry an interrupted OS migration.
        let oldFile = directory.appendingPathComponent(stale[0])
        try Data([0]).write(to: oldFile)
        prune()
        precondition(!files.fileExists(atPath: oldFile.path))
        let blocked = directory.appendingPathComponent(stale[1], isDirectory: true)
        try files.createDirectory(at: blocked, withIntermediateDirectories: false)
        prune()
        precondition(files.fileExists(atPath: blocked.path))
        precondition(!refreshed.contains(blocked.lastPathComponent))
        try files.removeItem(at: blocked)
        prune()
        let final = try files.contentsOfDirectory(atPath: directory.path)
        precondition(Set(final) == Set(after))
        // Cap only this account's detection files; order by last write, including partial snapshots.
        for (index, name) in retained.prefix(3).enumerated() {
            let url = directory.appendingPathComponent(name)
            try files.setAttributes([.modificationDate: Date(timeIntervalSince1970: Double(index + 1))], ofItemAtPath: url.path)
        }
        prune(limit: 2)
        precondition(refreshed == [retained[0]])
        let capped = try files.contentsOfDirectory(atPath: directory.path)
        precondition(Set(capped) == Set(after).subtracting([retained[0]]))
        prune(limit: 2)
        precondition(refreshed.isEmpty)
        print("PASS migration, index backfill, same-OS pruning, unrelated files and interrupted cleanup")
    }
}
