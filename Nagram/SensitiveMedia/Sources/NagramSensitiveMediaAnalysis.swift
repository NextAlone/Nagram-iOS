import AccountContext
import Foundation
import ImageIO
import NagramSettingsSignal
import SensitiveContentAnalysis
import SwiftSignalKit
import TelegramCore
import TinyThumbnail
import UIKit
import UniformTypeIdentifiers

public enum NagramSensitiveMediaState: Equatable {
    case unmasked
    case pending
    case sensitive
}

public var nagramSensitiveMediaAnalysisAvailable: Bool {
    if #available(iOS 17.0, *) {
        return SCSensitivityAnalyzer().analysisPolicy != .disabled
    }
    return false
}

@available(iOS 17.0, *)
private struct AnalysisKey {
    let path: String
    let persistent: Bool
    let namespace: String

    var directory: URL { URL(fileURLWithPath: path).deletingLastPathComponent() }
}

// A partial video has timestamps but no final verdict until a frame is flagged
// or the whole file is classified. Both inputs share this record.
private struct AnalysisRecord: Codable {
    var verdict: Bool?
    var sampledTimes: Set<Int64> = []
}

private final class AnalysisFile {
    let file: EngineTempBoxFile

    init(path: String, fileExtension: String) {
        self.file = EngineTempBox.shared.file(path: path, fileName: "media.\(fileExtension)")
    }

    deinit { EngineTempBox.shared.dispose(self.file) }
}

@available(iOS 17.0, *)
private enum AnalysisInput {
    case file(path: String, fileExtension: String, video: Bool)
    case bytes(Data, complete: Bool)
    case cachedVideo(NagramCachedVideoSnapshot, mimeType: String)

    func analyze(excluding sampledTimes: Set<Int64>, key: AnalysisKey) async throws -> (verdict: Bool?, sampledTimes: [Int64]) {
        let analyzer = SCSensitivityAnalyzer()
        guard analyzer.analysisPolicy != .disabled else { return (nil, []) }
        switch self {
        case let .cachedVideo(snapshot, mimeType):
            var sensitive = false
            let times = await nagramCachedVideoFrames(snapshot: snapshot, mimeType: mimeType, excluding: sampledTimes) { _, image in
                sensitive = try await analyzer.analyzeImage(image).isSensitive
                return sensitive
            }
            return (times.isEmpty ? nil : sensitive, times)
        case let .bytes(data, complete):
            let verdict = try await nagramContentVerdict(.bytes(data), directory: key.directory, namespace: key.namespace + (complete ? "-image" : "-prefix")) {
                let source = CGImageSourceCreateIncremental(nil)
                CGImageSourceUpdateData(source, data as CFData, complete)
                let options: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 1024
                ]
                guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
                return try await analyzer.analyzeImage(image).isSensitive
            }
            return (verdict, [])
        case let .file(path, fileExtension, video):
            // MediaBox names its files by resource ID. Give the framework a typed URL
            // for the duration of the scan, without leaving a second link in the cache.
            let file = AnalysisFile(path: path, fileExtension: fileExtension)
            let verdict = try await nagramContentVerdict(.file(file.file.path), directory: key.directory, namespace: key.namespace + (video ? "-video" : "-image")) {
                defer { withExtendedLifetime(file) {} }
                let url = URL(fileURLWithPath: file.file.path)
                if !video {
                    return try await analyzer.analyzeImage(at: url).isSensitive
                }
                let handler = analyzer.videoAnalysis(forFileAt: url)
                let progress = handler.progress
                return try await withTaskCancellationHandler {
                    try await handler.hasSensitiveContent().isSensitive
                } onCancel: {
                    progress.cancel()
                }
            }
            return (verdict, [])
        }
    }
}

// Chats, galleries and grids share one request for each resource. The worker queue
// serializes disk records and admits at most two classifier jobs at once.
@available(iOS 17.0, *)
private final class AnalysisQueue {
    static let shared = AnalysisQueue()

    private final class Request {
        let key: AnalysisKey
        var file: AnalysisInput?
        var snapshot: AnalysisInput?
        var receivedFile = false
        let subscribers = Bag<(Bool?, Bool) -> Void>()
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
    private var requests: [String: Request] = [:]
    private var waiting: [Request] = []
    private var running = 0

    private init() {
        self.results.countLimit = 1024
    }

    func cachedResult(key: AnalysisKey) -> Bool? {
        self.results.object(forKey: key.path as NSString)?.boolValue
    }

    private func save(_ request: Request) {
        if let verdict = request.record.verdict {
            self.results.setObject(NSNumber(value: verdict), forKey: request.key.path as NSString)
        }
        if request.key.persistent, let data = try? JSONEncoder().encode(request.record) {
            try? data.write(to: URL(fileURLWithPath: request.key.path), options: .atomic)
        }
    }

    func check(key: AnalysisKey, whenAvailable input: Signal<AnalysisInput, NoError>, snapshots: Signal<AnalysisInput, NoError>? = nil) -> Signal<Bool?, NoError> {
        return Signal { subscriber in
            if let cached = self.cachedResult(key: key) {
                subscriber.putNext(cached)
                subscriber.putCompletion()
                return EmptyDisposable
            }
            let request: Request
            if let existing = self.requests[key.path] {
                request = existing
            } else {
                var record = AnalysisRecord()
                if key.persistent, let data = try? Data(contentsOf: URL(fileURLWithPath: key.path)),
                   let saved = try? JSONDecoder().decode(AnalysisRecord.self, from: data) {
                    if let verdict = saved.verdict {
                        self.results.setObject(NSNumber(value: verdict), forKey: key.path as NSString)
                        subscriber.putNext(verdict)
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
            if !request.record.sampledTimes.isEmpty { subscriber.putNext(false) }

            func enqueue(_ value: AnalysisInput, isSnapshot: Bool) {
                guard self.requests[key.path] === request else { return }
                let idle = request.task == nil && request.file == nil && request.snapshot == nil
                if isSnapshot {
                    request.snapshot = value
                } else {
                    guard !request.receivedFile else { return }
                    request.receivedFile = true
                    request.file = value
                }
                if idle {
                    self.waiting.append(request)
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
        self.waiting.removeAll(where: { $0 === request })
        request.rangeSubscription?.dispose()
        request.rangeSubscription = nil
    }

    private func startWaitingRequests() {
        while self.running < 2, !self.waiting.isEmpty {
            let request = self.waiting.removeFirst()
            guard let input = request.file ?? request.snapshot else { continue }
            let isSnapshot = request.file == nil
            if isSnapshot { request.snapshot = nil } else { request.file = nil }
            let sampledTimes = request.record.sampledTimes
            self.running += 1
            request.task = Task.detached(priority: .utility) {
                let result = try? await input.analyze(excluding: sampledTimes, key: request.key)
                self.queue.async {
                    self.running -= 1
                    request.task = nil
                    if self.requests[request.key.path] === request {
                        let verdict = result?.verdict
                        if let verdict, !isSnapshot || verdict {
                            request.record = AnalysisRecord(verdict: verdict)
                            self.save(request)
                            self.remove(request)
                            for notify in request.subscribers.copyItems() { notify(verdict, true) }
                        } else if request.rangeSubscription == nil {
                            self.remove(request)
                            for notify in request.subscribers.copyItems() { notify(nil, true) }
                        } else {
                            if !isSnapshot { request.receivedFile = false }
                            if let times = result?.sampledTimes, !times.isEmpty {
                                let firstClear = request.record.sampledTimes.isEmpty
                                request.record.sampledTimes.formUnion(times)
                                self.save(request)
                                if firstClear {
                                    for notify in request.subscribers.copyItems() { notify(false, false) }
                                }
                            }
                            if request.file != nil || request.snapshot != nil { self.waiting.append(request) }
                        }
                    }
                    self.startWaitingRequests()
                }
            }
        }
    }
}

@available(iOS 17.0, *)
private func analyzeMedia(_ media: EngineMedia, resources: TelegramEngine.Resources, isThumbnail: Bool, imageData: Signal<Data, NoError>?, policy: Int) -> Signal<NagramSensitiveMediaState, NoError> {
    var checks: [Signal<NagramSensitiveMediaState, NoError>] = []
    var hasSensitiveResult = false
    let os = ProcessInfo.processInfo.operatingSystemVersion
    let namespace = "v1-\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)-\(policy)"

    func key(for resource: EngineMediaResource, evidence: String) -> AnalysisKey {
        let raw = resource._asResource()
        // Telegram's cloud IDs identify immutable media. Mutable URLs and placeholder
        // resources can only reuse a verdict after checking the actual content digest.
        let persistent = raw is CloudDocumentMediaResource || raw is CloudPhotoSizeMediaResource
            || raw is CloudDocumentSizeMediaResource || raw is CloudFileMediaResource
            || (raw as? CloudPeerPhotoSizeMediaResource)?.photoId != nil
            || raw is LocalFileMediaResource || raw is SecretFileMediaResource
        let id = persistent ? resource.id.stringRepresentation : UUID().uuidString
        let path = resources.cachedRepresentationPath(id: id, representationId: "nagram-sensitive-\(namespace)-\(evidence)", keepDuration: .general)
        return AnalysisKey(path: path, persistent: persistent, namespace: namespace)
    }

    func addCheck(_ input: Signal<AnalysisInput, NoError>, key: AnalysisKey, canClear: Bool, snapshots: Signal<AnalysisInput, NoError>? = nil) {
        func state(for result: Bool?) -> NagramSensitiveMediaState {
            switch result {
            case true?: return .sensitive
            case false? where canClear: return .unmasked
            default: return .pending
            }
        }
        if let cached = AnalysisQueue.shared.cachedResult(key: key) {
            if cached { hasSensitiveResult = true }
            checks.append(.single(state(for: cached)))
            return
        }
        let verdict = AnalysisQueue.shared.check(key: key, whenAvailable: input, snapshots: snapshots) |> map(state(for:))
        checks.append(.single(.pending) |> then(verdict))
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
        addCheck(input, key: key(for: resource, evidence: video ? "video" : "image"), canClear: canClear, snapshots: snapshots)
    }

    func addPhotos(_ representations: [TelegramMediaImageRepresentation], canClear: Bool) {
        let largest = largestImageRepresentation(representations)
        for representation in representations {
            let resource = EngineMediaResource(representation.resource)
            let usableSize = isThumbnail || representation === largest || max(representation.dimensions.width, representation.dimensions.height) >= 200
            addFile(resource, mimeType: "image/jpeg", video: false, canClear: canClear && usableSize)

            // Telegram often fetches only the display-quality prefix of a progressive JPEG.
            let sizes = representation.progressiveSizes
            if sizes.count > 1, let total = sizes.last {
                // The media grid fetches scans 0/2/4 at its different zoom levels.
                let indices = isThumbnail ? [0, min(2, sizes.count - 1)] : [min(3, sizes.count - 1)]
                for index in indices {
                    let prefix = Int64(sizes[index])
                    guard prefix > 0, prefix <= total, prefix <= 16 * 1024 * 1024 else { continue }
                    let input = resources.rangeData(resource: resource, size: Int64(total), range: 0 ..< prefix)
                    |> filter { data, complete in complete && data.count == prefix }
                    |> map { data, _ in AnalysisInput.bytes(data, complete: false) }
                    addCheck(input, key: key(for: resource, evidence: "prefix-\(prefix)"), canClear: canClear && usableSize)
                }
            }
        }
    }

    func addImageBytes(resource: EngineMediaResource, tinyThumbnail: Data?, externalData: Signal<Data, NoError>?, canClear: Bool) {
        if let externalData {
            addCheck(externalData |> map { .bytes($0, complete: true) }, key: key(for: resource, evidence: "image"), canClear: canClear)
        }
        if isThumbnail, let tinyThumbnail, let data = decodeTinyThumbnail(data: tinyThumbnail) {
            addCheck(.single(.bytes(data, complete: true)), key: key(for: resource, evidence: "tiny"), canClear: true)
        }
    }

    func addMediaFile(_ file: TelegramMediaFile) {
        let mimeType = file.mimeType.lowercased()
        let video = file.isVideo || mimeType.hasPrefix("video/")
        guard video || mimeType.hasPrefix("image/") else { return }
        let resource = EngineMediaResource(file.resource)
        addFile(resource, size: file.size, mimeType: mimeType, video: video, canClear: true)
        if !video || isThumbnail {
            addImageBytes(resource: resource, tinyThumbnail: file.immediateThumbnailData, externalData: video ? nil : imageData, canClear: !video)
        }
        for alternate in file.alternativeRepresentations where alternate.isVideo || alternate.mimeType.hasPrefix("video/") {
            addFile(EngineMediaResource(alternate.resource), size: alternate.size, mimeType: alternate.mimeType, video: true, canClear: true)
        }
        // A flagged poster protects a remote video. A clean poster cannot clear its unseen frames.
        addPhotos(file.previewRepresentations, canClear: isThumbnail)
        if let cover = file.videoCover {
            addPhotos(cover.representations, canClear: isThumbnail)
        }
    }

    switch media {
    case let .image(image):
        let canClear = isThumbnail || (image.video == nil && image.videoRepresentations.isEmpty)
        addPhotos(image.representations, canClear: canClear)
        if let largest = largestImageRepresentation(image.representations) {
            addImageBytes(resource: EngineMediaResource(largest.resource), tinyThumbnail: image.immediateThumbnailData, externalData: imageData, canClear: canClear)
        }
        if let video = image.video {
            addMediaFile(video)
        }
        for video in image.videoRepresentations {
            addFile(EngineMediaResource(video.resource), mimeType: "video/mp4", video: true, canClear: true)
        }
    case let .file(file):
        addMediaFile(file)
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

    if hasSensitiveResult { return .single(.sensitive) }
    guard !checks.isEmpty else { return .single(.unmasked) }
    return combineLatest(queue: .mainQueue(), checks)
    |> map { states in
        if states.contains(.sensitive) { return .sensitive }
        if states.contains(.unmasked) { return .unmasked }
        return .pending
    }
    |> take(until: { SignalTakeAction(passthrough: true, complete: $0 == .sensitive) })
}

@available(iOS 17.0, *)
private final class SensitiveMediaPolicy {
    static let shared = SensitiveMediaPolicy()
    let current = ValuePromise<Int>(SCSensitivityAnalyzer().analysisPolicy.rawValue, ignoreRepeated: true)
    private var observer: NSObjectProtocol?

    private init() {
        self.observer = NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            self?.current.set(SCSensitivityAnalyzer().analysisPolicy.rawValue)
        }
    }
}

public func nagramSensitiveMediaState(context: AccountContext, media: EngineMedia, isThumbnail: Bool = false, imageData: Signal<Data, NoError>? = nil) -> Signal<NagramSensitiveMediaState, NoError> {
    guard #available(iOS 17.0, *) else { return .single(.unmasked) }
    return combineLatest(queue: .mainQueue(), nagramMaskSensitiveMediaSignal(), SensitiveMediaPolicy.shared.current.get())
    |> mapToSignal { enabled, policy -> Signal<NagramSensitiveMediaState, NoError> in
        guard enabled, policy != SCSensitivityAnalysisPolicy.disabled.rawValue else { return .single(.unmasked) }
        return nagramWhileVideoIsClosed(context: context, media: media) {
            analyzeMedia(media, resources: context.engine.resources, isThumbnail: isThumbnail, imageData: imageData, policy: policy)
        }
    }
    |> deliverOnMainQueue
    |> distinctUntilChanged
}
