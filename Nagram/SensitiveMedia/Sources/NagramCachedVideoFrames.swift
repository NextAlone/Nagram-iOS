import AVFoundation
import Foundation
import UniformTypeIdentifiers

// MediaBox partial files may have holes. Give AVFoundation the real offsets and only
// serve bytes that MediaBox has recorded as downloaded in this snapshot.
private final class CachedVideoLoader: NSObject, AVAssetResourceLoaderDelegate {
    private let snapshot: NagramCachedVideoSnapshot
    private let file: FileHandle
    private let contentType: UTType

    init?(snapshot: NagramCachedVideoSnapshot, mimeType: String) {
        guard let file = FileHandle(forReadingAtPath: snapshot.path) else { return nil }
        self.snapshot = snapshot
        self.file = file
        if let type = UTType(mimeType: mimeType), type.conforms(to: .movie) {
            self.contentType = type
        } else {
            self.contentType = .mpeg4Movie
        }
    }

    func makeAsset() -> AVURLAsset {
        let url = URL(string: "nagram-cached-video://local/video")!.appendingPathExtension(self.contentType.preferredFilenameExtension ?? "mp4")
        let asset = AVURLAsset(url: url, options: [AVURLAssetReferenceRestrictionsKey: AVAssetReferenceRestrictions.forbidAll.rawValue])
        asset.resourceLoader.setDelegate(self, queue: DispatchQueue(label: "NagramSensitiveMedia.cachedVideo", qos: .utility))
        return asset
    }

    func resourceLoader(_ resourceLoader: AVAssetResourceLoader, shouldWaitForLoadingOfRequestedResource request: AVAssetResourceLoadingRequest) -> Bool {
        if let info = request.contentInformationRequest {
            info.contentType = self.contentType.identifier
            info.contentLength = self.snapshot.size
            info.isByteRangeAccessSupported = true
        }
        if let data = request.dataRequest {
            let offset = data.currentOffset
            let requestedEnd = data.requestedOffset.addingReportingOverflow(Int64(data.requestedLength))
            guard !requestedEnd.overflow, offset >= 0, offset <= self.snapshot.size else {
                request.finishLoading(with: URLError(.badServerResponse))
                return true
            }
            let end = data.requestsAllDataToEndOfResource ? self.snapshot.size : min(requestedEnd.partialValue, self.snapshot.size)
            if offset < end {
                guard let range = self.snapshot.ranges.first(where: { $0.contains(offset) }) else {
                    request.finishLoading(with: URLError(.resourceUnavailable))
                    return true
                }
                // The loader can request the entire movie while probing its header. Finish
                // each read after a bounded prefix. AVFoundation seeks again as necessary.
                let count = Int(min(512 * 1024, min(end, range.upperBound) - offset))
                do {
                    try self.file.seek(toOffset: UInt64(offset))
                    guard let bytes = try self.file.read(upToCount: count), bytes.count == count else {
                        throw URLError(.resourceUnavailable)
                    }
                    data.respond(with: bytes)
                } catch {
                    request.finishLoading(with: error)
                    return true
                }
            }
        }
        request.finishLoading()
        return true
    }
}

@available(iOS 16.0, *)
private func cachedFrameTimes(track: AVAssetTrack, ranges: [Range<Int64>]) -> [CMTime] {
    guard let cursor = track.makeSampleCursorAtFirstSampleInDecodeOrder() else { return [] }
    let lastIndex = cursor.stepInDecodeOrder(byCount: Int64(Int32.max))
    // Space the targets over the movie so a growing prefix of even a very long video
    // fits in the retained sampling history. Probe the opening seconds immediately.
    let duration = cursor.presentationTimeStamp.seconds
    let step = duration.isFinite ? max(2.0, ceil(duration / 192.0)) : 2.0
    var index = lastIndex
    func move(to position: Int64) {
        index += cursor.stepInDecodeOrder(byCount: position - index)
    }

    // In streamed MP4/MOV the samples for one track are stored in decode order.
    // Locate samples from their actual byte offsets, including variable-bitrate video.
    func firstSample(atOrAfter offset: Int64) -> Int64 {
        var low: Int64 = 0
        var high = lastIndex + 1
        while low < high {
            let mid = low + (high - low) / 2
            move(to: mid)
            if cursor.currentSampleStorageRange.offset < offset {
                low = mid + 1
            } else {
                high = mid
            }
        }
        return low
    }

    var times: [CMTime] = []
    // Include the prefix and favour the furthest cached intervals after a playback seek.
    let selected = ranges.prefix(1) + ranges.dropFirst().suffix(7).reversed()
    for range in selected {
        guard !Task.isCancelled else { break }
        let first = firstSample(atOrAfter: range.lowerBound)
        var last = firstSample(atOrAfter: range.upperBound) - 1
        guard first <= last else { continue }
        move(to: last)
        let storage = cursor.currentSampleStorageRange
        if storage.length <= 0 || storage.length > range.upperBound - storage.offset {
            last -= 1
        }
        guard first <= last else { continue }
        move(to: last)
        let end = cursor.presentationTimeStamp.seconds
        move(to: first)
        let start = cursor.presentationTimeStamp.seconds
        guard start.isFinite, end.isFinite, start >= 0, start <= end else { continue }

        // Anchor the sample times so that each extra block doesn't re-analyze nearly the
        // same frame. Include both ends and well-spaced points if a large range arrived.
        let lower = ceil(start / step) * step
        let upper = floor(end / step) * step
        var seconds = [start, 0.5, 1.0, 2.0, 4.0]
        if lower <= upper {
            seconds += [upper, lower, floor((lower + upper) / (2.0 * step)) * step, lower + step, upper - step]
        }
        for value in seconds where start <= value && value <= end {
            let time = CMTime(seconds: value, preferredTimescale: 600)
            if !times.contains(time) { times.append(time) }
        }
    }
    return times
}

func nagramCachedVideoFrames(snapshot: NagramCachedVideoSnapshot, mimeType: String, excluding: [NagramVideoSampleTime], inspect: (Int64, CGImage) async throws -> Bool?) async -> [NagramVideoSampleTime] {
    guard !Task.isCancelled, let loader = CachedVideoLoader(snapshot: snapshot, mimeType: mimeType) else { return [] }
    let asset = loader.makeAsset()
    let generator = AVAssetImageGenerator(asset: asset)
    generator.appliesPreferredTrackTransform = true
    generator.maximumSize = CGSize(width: 512, height: 512)
    generator.requestedTimeToleranceBefore = .zero
    generator.requestedTimeToleranceAfter = .zero
    defer { withExtendedLifetime(loader) {} }

    return await withTaskCancellationHandler {
        guard let track = try? await asset.loadTracks(withMediaType: .video).first else { return [] }
        var inspected: [NagramVideoSampleTime] = []
        var classifiedFrames = Set(excluding.map(\.actual))
        var attemptedRequests = Set(excluding.compactMap(\.requested))
        var attempts = 0
        let times: [CMTime]
        if #available(iOS 16.0, *) {
            times = cachedFrameTimes(track: track, ranges: snapshot.ranges)
        } else {
            // Without sample cursors, probe the opening and the middle of cached intervals.
            // Byte offsets only suggest a time. The loader still enforces actual byte coverage.
            var seconds = [0.0, 0.5, 1.0, 2.0, 4.0]
            if let duration = try? await asset.load(.duration).seconds, duration.isFinite, duration > 0 {
                let step = max(2.0, ceil(duration / 192.0))
                for range in snapshot.ranges.suffix(3).reversed() {
                    let middle = Double(range.lowerBound) + Double(range.count) / 2
                    seconds.append(floor(duration * (middle / Double(snapshot.size)) / step) * step)
                }
            }
            times = seconds.map { CMTime(seconds: $0, preferredTimescale: 600) }
        }
        for time in times {
            guard !Task.isCancelled, attempts < 8 else { break }
            let requested: Int64?
            if #available(iOS 16.0, *) {
                guard let cursor = track.makeSampleCursor(presentationTimeStamp: time) else { continue }
                let expected = cursor.presentationTimeStamp.convertScale(1000, method: .default).value
                guard !classifiedFrames.contains(expected) else { continue }
                requested = nil
            } else {
                // The generator may return a different PTS. Only a previously completed
                // request at this target can spare us decoding to discover the actual frame.
                let target = time.convertScale(1000, method: .default).value
                guard attemptedRequests.insert(target).inserted else { continue }
                requested = target
            }
            attempts += 1
            guard let frame = try? await nagramVideoFrame(generator, at: time), !Task.isCancelled else { continue }
            let actual = frame.actualTime.convertScale(1000, method: .default).value
            let sample = NagramVideoSampleTime(actual: actual, requested: requested)
            if classifiedFrames.contains(actual) {
                if requested != nil { inspected.append(sample) }
            } else if let sensitive = try? await inspect(actual, frame.image) {
                classifiedFrames.insert(actual)
                inspected.append(sample)
                if sensitive { break }
            }
        }
        return inspected
    } onCancel: {
        generator.cancelAllCGImageGeneration()
        asset.cancelLoading()
    }
}
