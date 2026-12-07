import AVFoundation
import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers

private enum GifExportError: Error {
    case invalidVideo
    case cannotDecode
    case cannotWrite
}

/// Exports to an unused file URL. Call on a background queue.
func nagramExportGif(from source: URL, to destination: URL) throws {
    let temporary = destination.deletingLastPathComponent().appendingPathComponent("\(UUID().uuidString).gif")
    defer { try? FileManager.default.removeItem(at: temporary) }

    if let image = CGImageSourceCreateWithURL(source as CFURL, nil),
       CGImageSourceGetType(image) as String? == UTType.gif.identifier,
       CGImageSourceGetCount(image) > 0 {
        try FileManager.default.copyItem(at: source, to: temporary)
    } else {
        try encodeVideoAsGif(source: source, destination: temporary)
    }
    try FileManager.default.moveItem(at: temporary, to: destination)
}

private func encodeVideoAsGif(source: URL, destination: URL) throws {
    let asset = AVURLAsset(url: source)
    guard let track = asset.tracks(withMediaType: .video).first else {
        throw GifExportError.invalidVideo
    }
    let range = track.timeRange
    let seconds = range.duration.seconds
    let transform = track.preferredTransform
    let bounds = CGRect(origin: .zero, size: track.naturalSize).applying(transform)
    guard seconds.isFinite, seconds > 0, bounds.width.isFinite, bounds.width > 0, bounds.height.isFinite, bounds.height > 0 else {
        throw GifExportError.invalidVideo
    }

    // Spread the frame budget across the whole animation, including long clips.
    let sourceRate = Double(track.nominalFrameRate)
    let rate = sourceRate.isFinite && sourceRate > 0 ? min(20, sourceRate) : 20
    let frameCount = Int(min(240, max(1, (seconds * rate).rounded())))
    let frameSeconds = seconds / Double(frameCount)
    // GIF stores a frame delay as an unsigned 16-bit count of hundredths of a second.
    guard frameSeconds <= 655.35 else { throw GifExportError.invalidVideo }
    let scale = min(1, 512 / max(bounds.width, bounds.height))
    let size = CGSize(width: max(1, (bounds.width * scale).rounded()), height: max(1, (bounds.height * scale).rounded()))

    let interval = CMTime(seconds: frameSeconds, preferredTimescale: 600_000)
    guard interval > .zero else { throw GifExportError.invalidVideo }
    let composition = AVMutableVideoComposition()
    composition.renderSize = size
    composition.frameDuration = interval
    let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: track)
    layer.setTransform(transform
        .concatenating(CGAffineTransform(translationX: -bounds.minX, y: -bounds.minY))
        .concatenating(CGAffineTransform(scaleX: size.width / bounds.width, y: size.height / bounds.height)), at: range.start)
    let instruction = AVMutableVideoCompositionInstruction()
    instruction.timeRange = range
    instruction.layerInstructions = [layer]
    composition.instructions = [instruction]

    let reader = try AVAssetReader(asset: asset)
    reader.timeRange = range
    let output = AVAssetReaderVideoCompositionOutput(videoTracks: [track], videoSettings: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
    ])
    output.videoComposition = composition
    output.alwaysCopiesSampleData = false
    guard reader.canAdd(output) else { throw GifExportError.cannotDecode }
    reader.add(output)
    guard reader.startReading() else { throw reader.error ?? GifExportError.cannotDecode }
    defer { reader.cancelReading() }

    guard let gif = CGImageDestinationCreateWithURL(destination as CFURL, UTType.gif.identifier as CFString, frameCount, nil) else {
        throw GifExportError.cannotWrite
    }
    // A global palette makes ImageIO retain the entire animation to quantize it.
    CGImageDestinationSetProperties(gif, [kCGImagePropertyGIFDictionary: [
        kCGImagePropertyGIFLoopCount: 0,
        kCGImagePropertyGIFHasGlobalColorMap: false
    ]] as CFDictionary)
    let context = CIContext(options: [.cacheIntermediates: false])
    var nextSample = output.copyNextSampleBuffer()
    var currentImage: CGImage?
    for index in 0 ..< frameCount {
        try autoreleasepool {
            // A still frame or an empty edit can span several output times.
            let time = range.start + CMTimeMultiply(interval, multiplier: Int32(index))
            var latestSample: CMSampleBuffer?
            while let sample = nextSample, sample.presentationTimeStamp <= time || (currentImage == nil && latestSample == nil) {
                latestSample = sample
                nextSample = output.copyNextSampleBuffer()
            }
            if let sample = latestSample {
                guard let pixels = CMSampleBufferGetImageBuffer(sample) else { throw GifExportError.cannotDecode }
                let frame = CIImage(cvPixelBuffer: pixels)
                currentImage = context.createCGImage(frame, from: frame.extent)
            }
            guard let image = currentImage, reader.status != .failed else {
                throw reader.error ?? GifExportError.cannotDecode
            }
            // Round absolute times so GIF's 10 ms granularity does not accumulate drift.
            let start = (Double(index) * frameSeconds * 100).rounded()
            let end = (Double(index + 1) * frameSeconds * 100).rounded()
            let delay = max(1, end - start) / 100
            CGImageDestinationAddImage(gif, image, [
                kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: delay]
            ] as CFDictionary)
        }
    }
    guard CGImageDestinationFinalize(gif) else { throw GifExportError.cannotWrite }
}
