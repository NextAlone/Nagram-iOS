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

func nagramAnalyzeCoreMLVideo(at url: URL, classify: (CGImage) async throws -> Bool?) async throws -> Bool? {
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
        var allClassified = true
        for index in 0 ..< count {
            try Task.checkCancellation()
            let seconds = duration * ((Double(index) + 0.5) / Double(count))
            let time = CMTimeAdd(range.start, CMTime(seconds: seconds, preferredTimescale: 60000))
            guard let frame = try? await nagramVideoFrame(generator, at: time) else {
                allClassified = false
                continue
            }
            try Task.checkCancellation()
            let verdict = try? await classify(frame.image)
            try Task.checkCancellation()
            if verdict == true { return true }
            if verdict == nil { allClassified = false }
        }
        try Task.checkCancellation()
        return allClassified ? false : nil
    } onCancel: {
        generator.cancelAllCGImageGeneration()
        asset.cancelLoading()
    }
}
