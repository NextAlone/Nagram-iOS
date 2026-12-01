import AVFoundation
import Foundation

// Callers cancel the generator when their inspection task is cancelled.
func nagramVideoFrame(_ generator: AVAssetImageGenerator, at time: CMTime) async throws -> (image: CGImage, actualTime: CMTime) {
    try Task.checkCancellation()
    return try await withCheckedThrowingContinuation { continuation in
        generator.generateCGImagesAsynchronously(forTimes: [NSValue(time: time)]) { _, image, actualTime, result, error in
            if result == .succeeded, let image {
                continuation.resume(returning: (image, actualTime))
            } else if result == .cancelled {
                continuation.resume(throwing: CancellationError())
            } else {
                continuation.resume(throwing: error ?? AVError(.decodeFailed))
            }
        }
    }
}

// Entries hold only confirmed negative samples. Overlapping scans merge their
// progress under the lock; a completed or evicted scan cannot be reopened by a late writer.
private final class IncompleteVideoScans: @unchecked Sendable {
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

func nagramAnalyzeCoreMLVideo(at url: URL, resumeKey: String? = nil, classify: (CGImage) async throws -> Bool?) async throws -> Bool? {
    try Task.checkCancellation()
    guard url.isFileURL else { return nil }
    let asset = AVURLAsset(url: url, options: [AVURLAssetReferenceRestrictionsKey: AVAssetReferenceRestrictions.forbidAll.rawValue])
    let generator = AVAssetImageGenerator(asset: asset)
    generator.appliesPreferredTrackTransform = true
    generator.maximumSize = CGSize(width: 512, height: 512)
    generator.requestedTimeToleranceBefore = .zero
    generator.requestedTimeToleranceAfter = .zero

    return try await withTaskCancellationHandler {
        let track = try? await asset.loadTracks(withMediaType: .video).first
        let loadedRange = try? await track?.load(.timeRange)
        try Task.checkCancellation()
        guard let range = loadedRange else { return nil }
        let duration = range.duration.seconds
        guard range.start.isNumeric, duration.isFinite, duration > 0 else { return nil }

        // Inspect the center of each interval, about one frame per two seconds, across
        // the whole track. A short scene between samples can go undetected.
        let count = max(1, Int(min(192, ceil(duration / 2))))
        let planKey = resumeKey.map { "\($0)/\(range.start.value):\(range.start.timescale)/\(range.duration.value):\(range.duration.timescale)/\(count)" }
        let allSamples = IndexSet(integersIn: 0 ..< count)
        let checkpoint = planKey.map(IncompleteVideoScans.shared.resume)
        var pending = allSamples.subtracting(checkpoint?.cleared ?? [])
        var completed = false
        defer {
            if let planKey, let checkpoint {
                IncompleteVideoScans.shared.finish(planKey, id: checkpoint.id, completed: completed, cleared: allSamples.subtracting(pending))
            }
        }
        for _ in 0 ..< 2 {
            for index in pending {
                try Task.checkCancellation()
                let seconds = duration * ((Double(index) + 0.5) / Double(count))
                let time = CMTimeAdd(range.start, CMTime(seconds: seconds, preferredTimescale: 60000))
                guard let frame = try? await nagramVideoFrame(generator, at: time) else { continue }
                try Task.checkCancellation()
                let verdict = try? await classify(frame.image)
                try Task.checkCancellation()
                if verdict == true {
                    completed = true
                    return true
                }
                if verdict == false { pending.remove(index) }
            }
            try Task.checkCancellation()
            if pending.isEmpty {
                completed = true
                return false
            }
            // Give a few failed samples a second chance during the same visit.
            if pending.count > 8 { break }
        }
        try Task.checkCancellation()
        return nil
    } onCancel: {
        generator.cancelAllCGImageGeneration()
        asset.cancelLoading()
    }
}
