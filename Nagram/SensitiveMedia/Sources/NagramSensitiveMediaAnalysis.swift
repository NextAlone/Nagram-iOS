import AccountContext
import CryptoKit
import DirectMediaImageCache
import Foundation
import ImageIO
import PhotoResources
import SwiftSignalKit
import TelegramCore
import TinyThumbnail
import UniformTypeIdentifiers

public enum NagramSensitiveMediaDisplay: Equatable {
    case photo(width: Int)
    case grid(width: Int, prefersVideoCover: Bool = true)
    case smallest
    case representation(id: EngineMediaResource.Id)
    case videoPoster(NagramSensitiveMediaVideoPoster)
}

public final class NagramSensitiveMediaVideoPoster: Equatable {
    fileprivate enum Frame: Equatable {
        case waiting
        case thumbnail
        case generated(String)
    }

    private let current = Promise<(EngineMediaResource.Id?, Frame)>((nil, .waiting))

    public init() {}

    public static func == (lhs: NagramSensitiveMediaVideoPoster, rhs: NagramSensitiveMediaVideoPoster) -> Bool { lhs === rhs }

    /// Each image signal gets its own generation, so a discarded renderer cannot change the current poster.
    public func observe(_ file: TelegramMediaFile) -> (String?) -> Void {
        let id = EngineMediaResource.Id(file.resource.id)
        let frame = ValuePromise<Frame>(.waiting, ignoreRepeated: true)
        self.current.set(frame.get() |> map { (id, $0) })
        return { path in
            if let path {
                frame.set(path.isEmpty ? .waiting : .generated(path))
            } else {
                frame.set(.thumbnail)
            }
        }
    }

    fileprivate func frame(for id: EngineMediaResource.Id) -> Signal<Frame, NoError> {
        return self.current.get() |> map { $0.0 == id ? $0.1 : .waiting } |> distinctUntilChanged
    }
}

private struct AnalysisKey {
    let path: String
    let reuse: NagramResourceVerdictReuse
    let namespace: String
    let detector: NagramSensitiveMediaDetector
    let didWrite: (URL) -> Void

    var directory: URL { URL(fileURLWithPath: path).deletingLastPathComponent() }
}

private final class AnalysisFile {
    let file: EngineTempBoxFile

    init(path: String, fileExtension: String) {
        self.file = EngineTempBox.shared.file(path: path, fileName: "media.\(fileExtension)")
    }

    deinit { EngineTempBox.shared.dispose(self.file) }
}

private struct AnalysisOutput {
    var verdict: Bool?
    var sampledTimes: [NagramVideoSampleTime] = []
    var failedFrames: Set<Int64> = []
}

private enum AnalysisInput {
    case file(path: String, fileExtension: String, video: Bool)
    case bytes(Data, complete: Bool)
    case cachedVideo(NagramCachedVideoSnapshot, mimeType: String)

    var isVideo: Bool {
        switch self {
        case let .file(_, _, video): return video
        case .bytes: return false
        case .cachedVideo: return true
        }
    }

    func analyze(excluding sampledTimes: [NagramVideoSampleTime], key: AnalysisKey) async throws -> AnalysisOutput {
        try Task.checkCancellation()
        switch self {
        case let .cachedVideo(snapshot, mimeType):
            guard let classifier = try await key.detector.makeClassifier() else { return AnalysisOutput() }
            var result = AnalysisOutput()
            let times = await nagramCachedVideoFrames(snapshot: snapshot, mimeType: mimeType, excluding: sampledTimes) { time, image in
                do {
                    if let match = try await classifier.analyzeImage(image) {
                        result.verdict = match
                        return match
                    }
                } catch is NagramCoreMLAnalysisFailure {
                    result.failedFrames.insert(time)
                }
                return nil
            }
            try Task.checkCancellation()
            result.sampledTimes = times
            return result
        case let .bytes(data, complete):
            let verdict = try await nagramContentVerdict(.bytes(data), directory: key.directory, namespace: key.namespace + (complete ? "-image" : "-prefix"), allowsPersistentCache: key.reuse.allowsDisk, didWrite: key.didWrite) { _ in
                let source = CGImageSourceCreateIncremental(nil)
                CGImageSourceUpdateData(source, data as CFData, complete)
                let options: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 1024
                ]
                guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
                    if complete, case .coreML = key.detector { throw NagramCoreMLAnalysisFailure.invalidMedia }
                    return nil
                }
                guard let classifier = try await key.detector.makeClassifier() else { return nil }
                // Incomplete progressive scans can still be undecodable by the model.
                if !complete { return try? await classifier.analyzeImage(image) }
                return try await classifier.analyzeImage(image)
            }
            return AnalysisOutput(verdict: verdict)
        case let .file(path, fileExtension, video):
            // MediaBox names its files by resource ID. Give the framework a typed URL
            // for the duration of the scan, without leaving a second link in the cache.
            let file = AnalysisFile(path: path, fileExtension: fileExtension)
            let verdict = try await nagramContentVerdict(.file(file.file.path), directory: key.directory, namespace: key.namespace + (video ? "-video" : "-image"), allowsPersistentCache: key.reuse.allowsDisk, didWrite: key.didWrite) { contentKey in
                defer { withExtendedLifetime(file) {} }
                guard let classifier = try await key.detector.makeClassifier() else { return nil }
                let url = URL(fileURLWithPath: file.file.path)
                if video {
                    let resumeKey = contentKey ?? (key.reuse.memory ? key.path : nil)
                    return try await classifier.analyzeVideo(at: url, resumeKey: resumeKey)
                }
                return try await classifier.analyzeImage(at: url)
            }
            return AnalysisOutput(verdict: verdict)
        }
    }
}

// Chats, galleries and grids share one request for each resource. The worker queue
// serializes disk records and admits at most two classifier jobs at once.
private final class AnalysisQueue {
    static let shared = AnalysisQueue()

    private final class Request {
        let key: AnalysisKey
        var work = NagramAnalysisWork<AnalysisInput>()
        var samplesSinceSave = 0
        let subscribers = Bag<(NagramSensitiveMediaState, Bool) -> Void>()
        var lastState: NagramSensitiveMediaState?
        var failedFrames: Set<Int64> = []
        var fileFailed = false
        var task: Task<Void, Never>?
        var rangeSubscription: Disposable?
        var record: AnalysisRecord

        init(key: AnalysisKey, record: AnalysisRecord) {
            self.key = key
            self.record = record
        }
    }

    private let queue = Queue(name: "NagramSensitiveMedia.analysis", qos: .utility)
    private let results = NSCache<NSString, NSNumber>()
    private let verdictUpdates = ValuePipe<String>()
    private var requests: [String: Request] = [:]
    private var scheduler = NagramAnalysisScheduler<Request>()
    private final class SampledFrames {
        let record: AnalysisRecord
        init(_ record: AnalysisRecord) { self.record = record }
    }
    private let sampled = NSCache<NSString, SampledFrames>()

    private init() {
        self.results.countLimit = 1024
        self.sampled.countLimit = 256
    }

    func cachedResult(key: AnalysisKey) -> Bool? {
        key.reuse.memory ? self.results.object(forKey: key.path as NSString)?.boolValue : nil
    }

    // The gallery can read and observe completed preview work without enqueuing any analysis.
    func observeStoredVerdict(key: AnalysisKey) -> Signal<Bool?, NoError> {
        guard key.reuse.memory else { return .single(nil) }
        return deferred {
            var verdict = self.cachedResult(key: key)
            if verdict == nil, key.reuse.disk, let data = try? Data(contentsOf: URL(fileURLWithPath: key.path)) {
                verdict = (try? JSONDecoder().decode(AnalysisRecord.self, from: data))?.verdict
            }
            return .single(verdict) |> then(self.verdictUpdates.signal()
                |> filter { $0 == key.path }
                |> map { _ in self.cachedResult(key: key) })
        } |> runOn(self.queue)
    }

    func hasAnalyzedFrames(key: AnalysisKey) -> Bool {
        key.reuse.memory && self.sampled.object(forKey: key.path as NSString) != nil
    }

    private func save(_ request: Request) {
        request.samplesSinceSave = 0
        if request.key.reuse.memory, let verdict = request.record.verdict {
            self.sampled.removeObject(forKey: request.key.path as NSString)
            self.results.setObject(NSNumber(value: verdict), forKey: request.key.path as NSString)
            self.verdictUpdates.putNext(request.key.path)
        }
        if request.key.reuse.disk, let data = try? JSONEncoder().encode(request.record) {
            nagramWriteSensitiveMediaCache(data, at: URL(fileURLWithPath: request.key.path), didWrite: request.key.didWrite)
        }
    }

    func check(key: AnalysisKey, whenAvailable input: Signal<AnalysisInput, NoError>, snapshots: Signal<AnalysisInput, NoError>? = nil) -> Signal<NagramSensitiveMediaState, NoError> {
        return Signal { subscriber in
            if let cached = self.cachedResult(key: key) {
                subscriber.putNext(NagramSensitiveMediaState(result: cached, canClear: true))
                subscriber.putCompletion()
                return EmptyDisposable
            }
            let request: Request
            if let existing = self.requests[key.path] {
                request = existing
            } else {
                var record = AnalysisRecord()
                if key.reuse.memory, let remembered = self.sampled.object(forKey: key.path as NSString) {
                    record = remembered.record
                } else if key.reuse.disk, let data = try? Data(contentsOf: URL(fileURLWithPath: key.path)),
                   let saved = try? JSONDecoder().decode(AnalysisRecord.self, from: data) {
                    if let verdict = saved.verdict {
                        self.results.setObject(NSNumber(value: verdict), forKey: key.path as NSString)
                        subscriber.putNext(NagramSensitiveMediaState(result: verdict, canClear: true))
                        subscriber.putCompletion()
                        return EmptyDisposable
                    }
                    record = saved
                }
                request = Request(key: key, record: record)
                self.requests[key.path] = request
            }
            let index = request.subscribers.add { verdict, final in
                subscriber.putNext(verdict)
                if final { subscriber.putCompletion() }
            }
            if let previous = request.lastState {
                subscriber.putNext(previous)
            } else if !request.record.sampledTimes.isEmpty {
                if key.reuse.memory { self.sampled.setObject(SampledFrames(request.record), forKey: key.path as NSString) }
                subscriber.putNext(.unmasked)
            }

            func enqueue(_ value: AnalysisInput, isSnapshot: Bool) {
                guard self.requests[key.path] === request else { return }
                let idle = request.task == nil && request.work.next == nil
                guard request.work.offer(value, isSnapshot: isSnapshot) else { return }
                if idle {
                    self.scheduler.enqueue(request)
                    self.startWaitingRequests()
                }
            }
            if let snapshots, request.rangeSubscription == nil {
                request.rangeSubscription = (snapshots |> deliverOn(self.queue)).start(next: { enqueue($0, isSnapshot: true) })
            }
            // Any subscriber can supply a full file or the corresponding image bytes.
            let source = (input |> take(1) |> deliverOn(self.queue)).start(next: { enqueue($0, isSnapshot: false) })
            return ActionDisposable {
                source.dispose()
                self.queue.async {
                    request.subscribers.remove(index)
                    if request.subscribers.isEmpty, self.requests[key.path] === request {
                        self.remove(request)
                        request.task?.cancel()
                    }
                }
            }
        }
        |> runOn(self.queue)
    }

    private func remove(_ request: Request) {
        self.requests.removeValue(forKey: request.key.path)
        self.scheduler.remove(request)
        if request.samplesSinceSave > 0 { self.save(request) }
        request.rangeSubscription?.dispose()
        request.rangeSubscription = nil
    }

    private func startWaitingRequests() {
        while let (request, isVideo) = self.scheduler.startNext(isVideo: { $0.work.next?.isVideo == true }) {
            let (input, isSnapshot) = request.work.take()
            let sampledTimes = request.record.sampledTimes
            request.task = Task.detached(priority: .utility) {
                let result: AnalysisOutput
                let failed: Bool
                do {
                    result = try await input.analyze(excluding: sampledTimes, key: request.key)
                    failed = false
                } catch {
                    result = AnalysisOutput()
                    failed = error is NagramCoreMLAnalysisFailure && !Task.isCancelled
                }
                self.queue.async {
                    self.scheduler.finished(isVideo: isVideo)
                    request.task = nil
                    if self.requests[request.key.path] === request {
                        switch request.record.accept(verdict: result.verdict, times: result.sampledTimes, isSnapshot: isSnapshot, observesRanges: request.rangeSubscription != nil) {
                        case let .finished(final):
                            if final != nil { self.save(request) }
                            self.remove(request)
                            let state = failed ? .failed : NagramSensitiveMediaState(result: final, canClear: true)
                            for notify in request.subscribers.copyItems() { notify(state, true) }
                        case let .continueSampling(firstClear, added):
                            if !isSnapshot {
                                request.fileFailed = failed
                                request.work.retryFile()
                            }
                            request.failedFrames.subtract(result.sampledTimes.map(\.actual))
                            request.failedFrames.formUnion(result.failedFrames)
                            request.samplesSinceSave += added
                            if firstClear || request.samplesSinceSave >= 24 { self.save(request) }
                            if added > 0, request.key.reuse.memory {
                                self.sampled.setObject(SampledFrames(request.record), forKey: request.key.path as NSString)
                            }
                            let hasFailure = failed || request.fileFailed || !request.failedFrames.isEmpty
                            if hasFailure || firstClear || request.lastState == .failed {
                                let state: NagramSensitiveMediaState = hasFailure ? .failed : (request.record.sampledTimes.isEmpty ? .pending : .unmasked)
                                if request.lastState != state {
                                    request.lastState = state
                                    for notify in request.subscribers.copyItems() { notify(state, false) }
                                }
                            }
                            if request.work.next != nil { self.scheduler.enqueue(request) }
                        }
                    }
                    self.startWaitingRequests()
                }
            }
        }
    }
}

private func analyzeMedia(_ media: EngineMedia, resources: TelegramEngine.Resources, isThumbnail: Bool, display: NagramSensitiveMediaDisplay, allowsPersistentCache: Bool, imageData: Signal<Data, NoError>?, detector: NagramSensitiveMediaDetector, cachedVideoOnly: Bool = false) -> Signal<NagramSensitiveMediaState, NoError> {
    var checks: [Signal<NagramSensitiveMediaState, NoError>] = []
    var originalPhotoChecks = Set<Int>()
    var hasSensitiveResult = false
    let namespace = "\(nagramSensitiveMediaCacheGeneration)-\(detector.identifier)"

    // Some gallery and layer-only callers have no message. Treat all representations of
    // an encrypted file/photo alike, including ordinary-looking previews and tiny images.
    let hasSecretResource: Bool
    let stillPhoto: Bool
    let originalPhoto: EngineMediaResource.Id?
    switch media {
    case let .file(file):
        stillPhoto = !file.isVideo && file.mimeType.lowercased().hasPrefix("image/")
        originalPhoto = stillPhoto ? EngineMediaResource.Id(file.resource.id) : nil
        hasSecretResource = file.resource is SecretFileMediaResource
            || file.previewRepresentations.contains { $0.resource is SecretFileMediaResource }
            || file.videoCover?.representations.contains { $0.resource is SecretFileMediaResource } == true
    case let .image(image):
        stillPhoto = image.video == nil && image.videoRepresentations.isEmpty
        originalPhoto = stillPhoto ? largestImageRepresentation(image.representations).map { EngineMediaResource.Id($0.resource.id) } : nil
        hasSecretResource = image.representations.contains { $0.resource is SecretFileMediaResource }
            || image.video?.resource is SecretFileMediaResource
            || image.videoRepresentations.contains { $0.resource is SecretFileMediaResource }
    case let .webFile(file):
        stillPhoto = false
        originalPhoto = file.mimeType.lowercased().hasPrefix("image/") ? EngineMediaResource.Id(file.resource.id) : nil
        hasSecretResource = false
    default:
        stillPhoto = false
        originalPhoto = nil
        hasSecretResource = false
    }

    func key(for resource: EngineMediaResource?, evidence: String) -> AnalysisKey {
        let raw = resource?._asResource()
        // Telegram's cloud IDs identify immutable media. Mutable URLs and placeholder
        // or missing resources can only reuse a verdict through the actual content digest.
        let allowsDisk = allowsPersistentCache && !hasSecretResource && !(raw is SecretFileMediaResource)
        let stableId = raw is CloudDocumentMediaResource || raw is CloudPhotoSizeMediaResource
            || raw is CloudDocumentSizeMediaResource || raw is CloudFileMediaResource
            || (raw as? CloudPeerPhotoSizeMediaResource)?.photoId != nil
            || raw is LocalFileMediaResource || raw is SecretFileMediaResource
        let id = stableId ? resource?.id.stringRepresentation : nil
        let path = resources.cachedRepresentationPath(id: id ?? UUID().uuidString, representationId: "nagram-sensitive-\(namespace)-\(allowsDisk ? evidence : "ephemeral-" + evidence)", keepDuration: .general)
        return AnalysisKey(path: path, reuse: NagramResourceVerdictReuse(stable: stableId, allowsDisk: allowsDisk), namespace: namespace, detector: detector, didWrite: { url in
            nagramSensitiveMediaCacheDidWrite(at: url, refreshSizes: resources.refreshCachedRepresentationSizes(at:))
        })
    }

    func addCheck(_ input: Signal<AnalysisInput, NoError>, key: AnalysisKey, canClear: Bool, evidence: NagramImageEvidence = .complete, isOriginalPhoto: Bool = false, snapshots: Signal<AnalysisInput, NoError>? = nil) {
        if isOriginalPhoto { originalPhotoChecks.insert(checks.count) }
        let clears = canClear && evidence.canClear(stillPhoto: stillPhoto)
        func state(for result: Bool?) -> NagramSensitiveMediaState {
            NagramSensitiveMediaState(result: result, canClear: clears)
        }
        if cachedVideoOnly {
            checks.append(AnalysisQueue.shared.observeStoredVerdict(key: key) |> map(state(for:)))
            return
        }
        if let cached = AnalysisQueue.shared.cachedResult(key: key) {
            if cached { hasSensitiveResult = true }
            checks.append(.single(state(for: cached)))
            return
        }
        let verdict = AnalysisQueue.shared.check(key: key, whenAvailable: input, snapshots: snapshots)
            |> map { state in state == .unmasked && !clears ? NagramSensitiveMediaState.pending : state }
        let initial: NagramSensitiveMediaState = clears && AnalysisQueue.shared.hasAnalyzedFrames(key: key) ? .unmasked : .pending
        checks.append(.single(initial) |> then(verdict))
    }

    func addFile(_ resource: EngineMediaResource, size: Int64? = nil, mimeType: String, video: Bool, canClear: Bool) {
        let pathExtension = UTType(mimeType: mimeType)?.preferredFilenameExtension ?? (video ? "mp4" : "jpg")
        let input = resources.data(resource: resource)
        |> filter { $0.isComplete && $0.availableSize > 0 }
        |> map { data -> AnalysisInput in
            return .file(path: data.path, fileExtension: pathExtension, video: video)
        }
        let snapshots: Signal<AnalysisInput, NoError>?
        if video {
            snapshots = nagramCachedVideoSnapshots(resources: resources, resource: resource, size: size)
            |> map { .cachedVideo($0, mimeType: mimeType) }
        } else {
            snapshots = nil
        }
        addCheck(input, key: key(for: resource, evidence: video ? "video" : "image"), canClear: canClear, isOriginalPhoto: resource.id == originalPhoto, snapshots: snapshots)
    }

    func addPhotos(_ representations: [TelegramMediaImageRepresentation], image: TelegramMediaImage? = nil, canClear: Bool) {
        let representation: TelegramMediaImageRepresentation?
        let prefix: Int64?
        switch display {
        case let .grid(width, _):
            let selected = DirectMediaImageCache.displayRepresentation(width: width, representations: representations)
            representation = selected?.representation
            prefix = selected?.size
        case let .photo(width):
            let size = PixelDimensions(width: Int32(clamping: width), height: Int32(clamping: width))
            if let image {
                representation = largestRepresentationForPhoto(image, maxSize: size)
            } else {
                representation = largestImageRepresentation(representations)
            }
            prefix = representation.flatMap { representationFetchRangeForDisplayAtSize(representation: $0, dimension: width)?.upperBound }
        case let .representation(id):
            representation = representations.first { EngineMediaResource.Id($0.resource.id) == id }
            prefix = nil
        case .smallest, .videoPoster:
            representation = smallestImageRepresentation(representations)
            prefix = nil
        }
        guard let representation else { return }
        let resource = EngineMediaResource(representation.resource)
        addFile(resource, mimeType: "image/jpeg", video: false, canClear: canClear)
        if stillPhoto {
            // Chat can show the smallest thumbnail first, or an already downloaded original
            // in place of the display-sized resource. Observe each without starting a fetch.
            var observed = Set([resource.id])
            for other in [smallestImageRepresentation(representations), largestImageRepresentation(representations)] {
                guard let other else { continue }
                let otherResource = EngineMediaResource(other.resource)
                if observed.insert(otherResource.id).inserted {
                    addFile(otherResource, mimeType: "image/jpeg", video: false, canClear: canClear)
                }
            }
        }
        let sizes = representation.progressiveSizes
        guard sizes.count > 1, let first = sizes.first, let total = sizes.last else { return }
        func addPrefix(_ count: Int64) {
            guard count > 0, count <= total, count <= 16 * 1024 * 1024 else { return }
            let input = resources.rangeData(resource: resource, size: Int64(total), range: 0 ..< count)
            |> filter { data, complete in complete && data.count == count }
            |> map { data, _ in AnalysisInput.bytes(data, complete: false) }
            addCheck(input, key: key(for: resource, evidence: "prefix-\(count)"), canClear: canClear, evidence: .progressive(bytes: count, firstScan: Int64(first), displayBytes: prefix ?? .max))
        }
        if stillPhoto, prefix != Int64(first) {
            addPrefix(Int64(first))
        }
        guard let prefix, prefix != .max else { return }
        addPrefix(min(prefix, Int64(total)))
        // A grid requesting only scan zero may still have a better scan from another zoom
        // level. Observe the same resource without requesting any bytes from the network.
        if prefix == Int64(first), let sharper = sizes.first(where: { $0 > first }) {
            addPrefix(Int64(sharper))
        }
    }

    func addImageBytes(resource: EngineMediaResource?, tinyThumbnail: Data?, externalData: Signal<Data, NoError>?, canClear: Bool) {
        if let externalData {
            addCheck(externalData |> map { .bytes($0, complete: true) }, key: key(for: resource, evidence: "image"), canClear: canClear, isOriginalPhoto: originalPhoto != nil && resource?.id == originalPhoto)
        }
        if let tinyThumbnail, let data = decodeTinyThumbnail(data: tinyThumbnail) {
            addCheck(.single(.bytes(data, complete: true)), key: key(for: resource, evidence: "tiny"), canClear: canClear, evidence: .tiny)
        }
    }

    func addMediaFile(_ file: TelegramMediaFile, displaysPoster: Bool, includesFilePoster: Bool = true) {
        let mimeType = file.mimeType.lowercased()
        let video = file.isVideo || mimeType.hasPrefix("video/")
        guard video || mimeType.hasPrefix("image/") else { return }
        var cover = file.videoCover
        switch display {
        case .grid(_, prefersVideoCover: false), .smallest, .videoPoster:
            cover = nil
        case let .representation(id):
            if cover?.representations.contains(where: { EngineMediaResource.Id($0.resource.id) == id }) != true {
                cover = nil
            }
        default:
            break
        }
        // The grid can show an independently uploaded cover, and a Live Photo displays
        // its own still. A clean file/frame cannot vouch for a different poster.
        let hasPoster = !includesFilePoster || !(cover?.representations ?? file.previewRepresentations).isEmpty
        let needsPosterVerdict = !stillPhoto && displaysPoster && hasPoster
        let resource = EngineMediaResource(file.resource)
        addFile(resource, size: file.size, mimeType: mimeType, video: video, canClear: !needsPosterVerdict)
        if !video || isThumbnail {
            addImageBytes(resource: resource, tinyThumbnail: file.immediateThumbnailData, externalData: video ? nil : imageData, canClear: !video && !needsPosterVerdict)
        }
        for alternate in file.alternativeRepresentations where alternate.isVideo || alternate.mimeType.hasPrefix("video/") {
            addFile(EngineMediaResource(alternate.resource), size: alternate.size, mimeType: alternate.mimeType, video: true, canClear: !needsPosterVerdict)
        }
        guard includesFilePoster else { return }
        if let cover {
            addPhotos(cover.representations, image: cover, canClear: displaysPoster)
        } else {
            addPhotos(file.previewRepresentations, canClear: stillPhoto || displaysPoster)
        }
    }

    switch media {
    case let .image(image):
        let canClear = isThumbnail || (image.video == nil && image.videoRepresentations.isEmpty)
        addPhotos(image.representations, image: image, canClear: canClear)
        let original = largestImageRepresentation(image.representations).map { EngineMediaResource($0.resource) }
        addImageBytes(resource: original, tinyThumbnail: image.immediateThumbnailData, externalData: imageData, canClear: canClear)
        if let video = image.video {
            addMediaFile(video, displaysPoster: isThumbnail, includesFilePoster: false)
        }
        for video in image.videoRepresentations {
            addFile(EngineMediaResource(video.resource), mimeType: "video/mp4", video: true, canClear: !isThumbnail)
        }
    case let .file(file):
        addMediaFile(file, displaysPoster: isThumbnail)
    case let .webFile(file):
        let mimeType = file.mimeType.lowercased()
        if mimeType.hasPrefix("image/") || mimeType.hasPrefix("video/") {
            addFile(EngineMediaResource(file.resource), size: Int64(file.size), mimeType: mimeType, video: mimeType.hasPrefix("video/"), canClear: true)
            if mimeType.hasPrefix("image/") {
                addImageBytes(resource: EngineMediaResource(file.resource), tinyThumbnail: nil, externalData: imageData, canClear: true)
            }
        }
    default:
        break
    }

    if hasSensitiveResult && !stillPhoto { return .single(.sensitive) }
    guard !checks.isEmpty else {
        if cachedVideoOnly { return .single(.pending) }
        if case .image = media { return .single(.pending) }
        return .single(.unmasked)
    }
    let base = combineLatest(queue: .mainQueue(), checks)
        |> map { NagramSensitiveMediaState.combined($0, originalPhotos: originalPhotoChecks) }
    let result: Signal<NagramSensitiveMediaState, NoError>
    if !cachedVideoOnly, case let .videoPoster(poster) = display, case let .file(file) = media {
        let resource = EngineMediaResource(file.resource)
        let displayed = poster.frame(for: resource.id) |> mapToSignal { frame -> Signal<NagramSensitiveMediaState?, NoError> in
            switch frame {
            case .waiting: return .single(.pending)
            case .thumbnail: return .single(file.previewRepresentations.isEmpty ? .pending : nil)
            case let .generated(path):
                // Primary, reduced and scaled first frames can all have different pixels.
                let source = SHA256.hash(data: Data(URL(fileURLWithPath: path).lastPathComponent.utf8)).map { String(format: "%02x", $0) }.joined()
                let frameKey = key(for: resource, evidence: "rendered-" + source)
                let input = AnalysisInput.file(path: path, fileExtension: "jpg", video: false)
                let verdict = AnalysisQueue.shared.check(key: frameKey, whenAvailable: .single(input))
                return .single(.pending) |> then(verdict |> map { Optional($0) })
            }
        }
        result = combineLatest(queue: .mainQueue(), base, displayed) |> map { original, override in
            if original == .sensitive || override == .sensitive { return .sensitive }
            if original == .failed { return .failed }
            return override ?? original
        }
    } else {
        result = base
    }
    // A thumbnail verdict must not unsubscribe from the original before it finishes downloading.
    if stillPhoto {
        return hasSensitiveResult ? .single(.sensitive) |> then(result) : result
    }
    return result
    |> take(until: { SignalTakeAction(passthrough: true, complete: $0 == .sensitive) })
}

public func nagramSensitiveMediaState(context: AccountContext, peerId: EnginePeer.Id?, surface: NagramSensitiveMediaSurface = .chat, media: EngineMedia, isThumbnail: Bool = false, display: NagramSensitiveMediaDisplay = .photo(width: 1280), allowsPersistentCache: Bool = true, imageData: Signal<Data, NoError>? = nil, cachedVideoOnly: Bool = false, policyUpdated: ((String?) -> Void)? = nil) -> Signal<NagramSensitiveMediaState, NoError> {
    return NagramSensitiveMediaDetector.current.get()
    |> deliverOnMainQueue
    |> mapToSignal { detector -> Signal<NagramSensitiveMediaState, NoError> in
        guard let detector else {
            policyUpdated?(nil)
            return .single(.unmasked)
        }
        return NagramSensitiveMediaScopePolicy.shared.includes(context: context, peerId: peerId, surface: surface)
        |> mapToSignal { included -> Signal<NagramSensitiveMediaState, NoError> in
            policyUpdated?(included == false ? nil : detector.identifier)
            guard let included else { return .single(.pending) }
            guard included else { return .single(.unmasked) }
            if cachedVideoOnly {
                let stored = analyzeMedia(media, resources: context.engine.resources, isThumbnail: false, display: .photo(width: 1280), allowsPersistentCache: allowsPersistentCache, imageData: nil, detector: detector, cachedVideoOnly: true)
                // Wait for the cache read, then let an unchecked video open without starting a scan.
                let playback = nagramOpenedVideoState(context: context, media: media, policy: detector.identifier, stored: stored)
                    |> map { $0 == .pending ? NagramSensitiveMediaState.unmasked : $0 }
                return .single(.pending) |> then(playback)
            }
            return nagramWhileVideoIsClosed(context: context, media: media, policy: detector.identifier) {
                analyzeMedia(media, resources: context.engine.resources, isThumbnail: isThumbnail, display: display, allowsPersistentCache: allowsPersistentCache, imageData: imageData, detector: detector)
                    |> map { state in detector.modelLoadFailed && state == .pending ? .failed : state }
            }
        }
    }
    |> deliverOnMainQueue
    |> distinctUntilChanged
}
