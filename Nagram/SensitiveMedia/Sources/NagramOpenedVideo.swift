import AccountContext
import Foundation
import SwiftSignalKit
import TelegramCore

private func videoPaths(context: AccountContext, media: EngineMedia?) -> Set<String> {
    var paths = Set<String>()
    func add(_ resource: EngineMediaResource) {
        paths.insert(context.engine.resources.resourcePath(resource: resource))
    }
    func addFile(_ file: TelegramMediaFile) {
        guard file.isVideo || file.mimeType.lowercased().hasPrefix("video/") else { return }
        add(EngineMediaResource(file.resource))
        for alternative in file.alternativeRepresentations where alternative.isVideo || alternative.mimeType.lowercased().hasPrefix("video/") {
            add(EngineMediaResource(alternative.resource))
        }
    }
    switch media {
    case let .file(file):
        addFile(file)
    case let .image(image):
        if let video = image.video { addFile(video) }
        for video in image.videoRepresentations { add(EngineMediaResource(video.resource)) }
    case let .webFile(file) where file.mimeType.lowercased().hasPrefix("video/"):
        add(EngineMediaResource(file.resource))
    default:
        break
    }
    return paths
}

/// Holds an opened player's resources so downloads from playback cannot start scans in its previews.
public final class NagramOpenedVideo {
    private static var players: [UUID: Set<String>] = [:]
    fileprivate static let paths = ValuePromise<Set<String>>([], ignoreRepeated: true)
    private let id = UUID()
    private weak var context: AccountContext?
    private var media: EngineMedia?

    public init() {
    }

    public static func containsVideo(context: AccountContext, media: EngineMedia) -> Bool {
        return !videoPaths(context: context, media: media).isEmpty
    }

    public func update(context: AccountContext, media: EngineMedia?) {
        guard self.context !== context || self.media != media else { return }
        self.context = context
        self.media = media
        let paths = videoPaths(context: context, media: media)
        Self.set(id: self.id, paths: paths)
    }

    private static func set(id: UUID, paths: Set<String>) {
        let value = paths.isEmpty ? nil : paths
        guard self.players[id] != value else { return }
        self.players[id] = value
        self.paths.set(self.players.values.reduce(into: Set<String>()) { $0.formUnion($1) })
    }

    deinit {
        let id = self.id
        Queue.mainQueue().async { NagramOpenedVideo.set(id: id, paths: []) }
    }
}

// A grid can flag its own cover or a generated frame before the file has a final verdict.
private final class SensitiveVideoPreviews {
    static let shared = SensitiveVideoPreviews()
    let results = NSCache<NSString, NSNumber>()
    let changes = ValuePipe<Set<String>>()

    init() { self.results.countLimit = 1024 }

    func record(paths: Set<String>, policy: String) {
        var added = Set<String>()
        for path in paths {
            let key = "\(policy):\(path)"
            if self.results.object(forKey: key as NSString) == nil {
                self.results.setObject(NSNumber(value: true), forKey: key as NSString)
                added.insert(key)
            }
        }
        if !added.isEmpty { self.changes.putNext(added) }
    }
}

func nagramOpenedVideoState(context: AccountContext, media: EngineMedia, policy: String, stored: Signal<NagramSensitiveMediaState, NoError>) -> Signal<NagramSensitiveMediaState, NoError> {
    let keys = Set(videoPaths(context: context, media: media).map { "\(policy):\($0)" })
    let previews = SensitiveVideoPreviews.shared
    if keys.contains(where: { previews.results.object(forKey: $0 as NSString) != nil }) {
        return .single(.sensitive)
    }
    let flagged = previews.changes.signal() |> filter { !$0.isDisjoint(with: keys) } |> map { _ in true }
    return combineLatest(queue: .mainQueue(), stored, .single(false) |> then(flagged))
        |> map { state, flagged in flagged ? .sensitive : state }
}

func nagramWhileVideoIsClosed(context: AccountContext, media: EngineMedia, policy: String, analyze: @escaping () -> Signal<NagramSensitiveMediaState, NoError>) -> Signal<NagramSensitiveMediaState, NoError> {
    let paths = videoPaths(context: context, media: media)
    guard !paths.isEmpty else { return analyze() }
    return deferred {
        var lastState = NagramSensitiveMediaState.pending
        return NagramOpenedVideo.paths.get()
        |> map { $0.isDisjoint(with: paths) }
        |> distinctUntilChanged
        |> mapToSignal { canAnalyze -> Signal<NagramSensitiveMediaState, NoError> in
            guard canAnalyze else { return .single(lastState) }
            return analyze() |> afterNext { state in
                lastState = state
                if state == .sensitive { SensitiveVideoPreviews.shared.record(paths: paths, policy: policy) }
            }
        }
    }
}
