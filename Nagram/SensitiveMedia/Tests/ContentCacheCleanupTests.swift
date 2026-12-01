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
        try Data().write(to: marker) // The previous migration used an empty marker.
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
        nagramRemoveLegacySensitiveMediaCache(in: directory)
        let after = try files.contentsOfDirectory(atPath: directory.path)
        precondition(Set(after) == Set(retained + [marker.lastPathComponent]))
        let stamp = try Data(contentsOf: marker)
        precondition(stamp == Data(current.utf8))

        // Repeat account setup without scanning, then retry an interrupted OS migration.
        let oldFile = directory.appendingPathComponent(stale[0])
        try Data([0]).write(to: oldFile)
        nagramRemoveLegacySensitiveMediaCache(in: directory)
        precondition(files.fileExists(atPath: oldFile.path))
        try Data(old.utf8).write(to: marker)
        let blocked = directory.appendingPathComponent(stale[1], isDirectory: true)
        try files.createDirectory(at: blocked, withIntermediateDirectories: false)
        nagramRemoveLegacySensitiveMediaCache(in: directory)
        let incompleteStamp = try Data(contentsOf: marker)
        precondition(incompleteStamp == Data(old.utf8))
        try files.removeItem(at: blocked)
        nagramRemoveLegacySensitiveMediaCache(in: directory)
        let final = try files.contentsOfDirectory(atPath: directory.path)
        let finalStamp = try Data(contentsOf: marker)
        precondition(Set(final) == Set(after) && finalStamp == stamp)
        print("PASS content and resource verdict cleanup, partial samples, live policies, unrelated files and migration retry")
    }
}
