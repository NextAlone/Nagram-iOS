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

func nagramAnalyzeCoreMLVideo(at url: URL, resumeKey: String? = nil, classify: (CGImage) async throws -> Bool?) async throws -> Bool? {
    try Task.checkCancellation()
    guard url.isFileURL else { throw AVError(.decodeFailed) }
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
        guard let range = loadedRange else { throw AVError(.decodeFailed) }
        let duration = range.duration.seconds
        guard range.start.isNumeric, duration.isFinite, duration > 0 else { throw AVError(.decodeFailed) }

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
        var lastError: Error?
        for _ in 0 ..< 2 {
            lastError = nil
            for index in pending {
                try Task.checkCancellation()
                let seconds = duration * ((Double(index) + 0.5) / Double(count))
                let time = CMTimeAdd(range.start, CMTime(seconds: seconds, preferredTimescale: 60000))
                let verdict: Bool?
                do {
                    let frame = try await nagramVideoFrame(generator, at: time)
                    try Task.checkCancellation()
                    verdict = try await classify(frame.image)
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    lastError = error
                    continue
                }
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
        if let lastError { throw lastError }
        return nil
    } onCancel: {
        generator.cancelAllCGImageGeneration()
        asset.cancelLoading()
    }
}
