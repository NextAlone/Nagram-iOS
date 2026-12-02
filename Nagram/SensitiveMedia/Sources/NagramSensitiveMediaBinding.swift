import AccountContext
import SwiftSignalKit
import TelegramCore
import UIKit

public extension MediaResourceUserLocation {
    var sensitiveMediaPeerId: EnginePeer.Id? {
        if case let .peer(peerId) = self { return peerId }
        return nil
    }

    var allowsSensitiveMediaDiskCache: Bool {
        if case let .peer(peerId) = self { return peerId.namespace != Namespaces.Peer.SecretChat }
        return true
    }
}

public extension EngineMessage {
    var allowsSensitiveMediaDiskCache: Bool {
        self.id.peerId.namespace != Namespaces.Peer.SecretChat && !self._asMessage().isSelfExpiring
    }
}

/// Connects one reusable media surface to its current item's analysis and reveal state.
public final class NagramSensitiveMediaBinding {
    private let disposable = MetaDisposable()
    private let spoilerImageDisposable = MetaDisposable()
    private weak var context: AccountContext?
    private var peerId: EnginePeer.Id?
    private var surface: NagramSensitiveMediaSurface = .chat
    private var identity: AnyHashable?
    private var messageId: EngineMessage.Id?
    private var revealSession: NagramMediaRevealSession?
    private var openedVideo = false
    private var policy: String?
    private var media: EngineMedia?
    private var isThumbnail = false
    private var mediaDisplay: NagramSensitiveMediaDisplay = .photo(width: 1280)
    private var allowsPersistentCache = true
    private var display: ((NagramSensitiveMediaCover) -> Void)?

    public var userRevealed: Bool { self.cover?.userRevealed == true }
    public private(set) var cover: NagramSensitiveMediaCover?
    public private(set) var state = NagramSensitiveMediaState.unmasked
    // An opened video waits for its local verdict lookup before creating a player.
    public var isCovered: Bool { (self.state == .sensitive && self.cover?.isHidden == false) || (self.openedVideo && self.state == .pending) }
    public var coverageChanged: (() -> Void)?

    public init() {
    }

    deinit {
        self.disposable.dispose()
        self.spoilerImageDisposable.dispose()
    }

    public func reset() {
        let wasCovered = self.isCovered
        self.disposable.set(nil)
        self.context = nil
        self.peerId = nil
        self.identity = nil
        self.messageId = nil
        self.revealSession = nil
        self.policy = nil
        self.media = nil
        self.display = nil
        self.state = .unmasked
        self.removeCover()
        if wasCovered { self.coverageChanged?() }
    }

    public func update(
        context: AccountContext, peerId: EnginePeer.Id?, surface: NagramSensitiveMediaSurface = .chat, messageId: EngineMessage.Id? = nil, identity: AnyHashable, media: EngineMedia?,
        isThumbnail: Bool = false, display mediaDisplay: NagramSensitiveMediaDisplay = .photo(width: 1280),
        allowsPersistentCache: Bool = true, imageData: Signal<Data, NoError>? = nil,
        displayCover display: @escaping (NagramSensitiveMediaCover) -> Void
    ) {
        self.bind(context: context, peerId: peerId, surface: surface, messageId: messageId, identity: identity, media: media, isThumbnail: isThumbnail, display: mediaDisplay, allowsPersistentCache: allowsPersistentCache, imageData: imageData, openedVideo: false, displayCover: display)
    }

    public func updateOpenedVideo(context: AccountContext, peerId: EnginePeer.Id?, surface: NagramSensitiveMediaSurface, messageId: EngineMessage.Id?, media: EngineMedia?, allowsPersistentCache: Bool = true, displayCover: @escaping (NagramSensitiveMediaCover) -> Void) {
        self.bind(context: context, peerId: peerId, surface: surface, messageId: messageId, identity: AnyHashable(media?.id), media: media, isThumbnail: false, display: .photo(width: 1280), allowsPersistentCache: allowsPersistentCache, imageData: nil, openedVideo: true, displayCover: displayCover)
    }

    private func bind(context: AccountContext, peerId: EnginePeer.Id?, surface: NagramSensitiveMediaSurface, messageId: EngineMessage.Id?, identity: AnyHashable, media: EngineMedia?, isThumbnail: Bool, display mediaDisplay: NagramSensitiveMediaDisplay, allowsPersistentCache: Bool, imageData: Signal<Data, NoError>?, openedVideo: Bool, displayCover display: @escaping (NagramSensitiveMediaCover) -> Void) {
        guard let media else {
            self.reset()
            return
        }
        if self.context === context, self.peerId == peerId, self.surface == surface, self.messageId == messageId, self.openedVideo == openedVideo, self.identity == identity, self.media == media, self.allowsPersistentCache == allowsPersistentCache {
            self.display = display
            if let cover = self.cover, !cover.isHidden {
                display(cover)
            }
            if self.isThumbnail == isThumbnail, self.mediaDisplay == mediaDisplay { return }
            // Keep the current cover and reveal state when the requested display size changes.
            self.disposable.set(nil)
        } else {
            self.reset()
        }
        self.context = context
        self.peerId = peerId
        self.surface = surface
        self.identity = identity
        self.messageId = messageId
        self.openedVideo = openedVideo
        self.media = media
        self.isThumbnail = isThumbnail
        self.mediaDisplay = mediaDisplay
        self.allowsPersistentCache = allowsPersistentCache
        self.display = display
        var receivedState = false
        self.disposable.set((nagramSensitiveMediaState(context: context, peerId: peerId, surface: surface, media: media, isThumbnail: isThumbnail, display: mediaDisplay, allowsPersistentCache: allowsPersistentCache, imageData: imageData, cachedVideoOnly: openedVideo, policyUpdated: { [weak self] policy in
            guard let self else { return }
            if let previous = self.policy, previous != policy, self.revealSession?.revealedPolicy == previous {
                self.revealSession?.revealedPolicy = nil
            }
            if policy == nil {
                self.revealSession = nil
            } else if self.revealSession == nil, messageId != nil {
                self.revealSession = NagramMediaRevealSession.session(context: context, messageId: messageId, media: media)
            }
            if self.policy != policy, self.userRevealed {
                self.cover?.forgetReveal()
                if let cover = self.cover, self.isCovered { self.display?(cover) }
                self.coverageChanged?()
            }
            self.policy = policy
        })
        |> deliverOnMainQueue).startStrict(next: { [weak self] state in
            guard let self else { return }
            receivedState = true
            self.apply(state: state, context: context, media: media, imageData: imageData)
        }))
        // A cold cache or unresolved chat category may deliver its first value asynchronously.
        if openedVideo && !receivedState {
            self.apply(state: .pending, context: context, media: media, imageData: imageData)
        }
    }

    private func apply(state: NagramSensitiveMediaState, context: AccountContext, media: EngineMedia, imageData: Signal<Data, NoError>?) {
        let wasCovered = self.isCovered
        let previousState = self.state
        self.state = state
        switch state {
        case .pending, .unmasked:
            self.removeCover()
        case .sensitive, .failed:
            if state != previousState { self.removeCover() }
            let isNew = self.cover == nil
            let cover = self.cover ?? NagramSensitiveMediaCover(frame: .zero)
            if isNew {
                self.cover = cover
                cover.languageCode = context.sharedContext.currentPresentationData.with { $0 }.strings.baseLanguageCode
                cover.revealed = { [weak self] in
                    guard let self else { return }
                    if let policy = self.policy {
                        self.revealSession?.revealedPolicy = policy
                    }
                    self.coverageChanged?()
                }
            }
            if state == .sensitive, let policy = self.policy, let session = self.revealSession {
                cover.restoreReveal(session.revealedPolicy == policy)
            }
            cover.update(state: state)
            if !cover.isHidden {
                self.display?(cover)
            }
            if isNew && state == .sensitive && !cover.usesHostSpoiler {
                self.spoilerImageDisposable.set(nagramSensitiveMediaSpoilerImage(context: context, media: media, imageData: imageData).startStrict(next: { [weak cover] image in
                    cover?.spoilerImage = image
                }))
            }
        }
        if self.isCovered != wasCovered { self.coverageChanged?() }
    }

    private func removeCover() {
        self.spoilerImageDisposable.set(nil)
        self.cover?.removeFromSuperview()
        self.cover = nil
    }
}

/// Keeps a playable video's verdict independent of the poster displayed while it loads.
public final class NagramSensitiveVideoPlayback {
    private let disposable = MetaDisposable()
    private weak var context: AccountContext?
    private var peerId: EnginePeer.Id?
    private var surface: NagramSensitiveMediaSurface = .chat
    private var media: EngineMedia?
    private var mediaDisplay: NagramSensitiveMediaDisplay = .photo(width: 1280)
    private var allowsPersistentCache = true
    public private(set) var allowsPlayback = true

    public init() {}

    deinit {
        self.disposable.dispose()
    }

    public func update(context: AccountContext, peerId: EnginePeer.Id?, surface: NagramSensitiveMediaSurface = .chat, media: EngineMedia?, display: NagramSensitiveMediaDisplay, allowsPersistentCache: Bool, changed: @escaping () -> Void) {
        guard self.context !== context || self.peerId != peerId || self.surface != surface || self.media != media || self.mediaDisplay != display || self.allowsPersistentCache != allowsPersistentCache else { return }
        self.disposable.set(nil)
        self.context = context
        self.peerId = peerId
        self.surface = surface
        self.media = media
        self.mediaDisplay = display
        self.allowsPersistentCache = allowsPersistentCache
        self.allowsPlayback = media == nil
        guard let media else { return }
        self.disposable.set((nagramSensitiveMediaState(context: context, peerId: peerId, surface: surface, media: media, display: display, allowsPersistentCache: allowsPersistentCache, policyUpdated: { [weak self] policy in
            guard policy != nil, let self, self.allowsPlayback else { return }
            self.allowsPlayback = false
            changed()
        })
        |> deliverOnMainQueue).startStrict(next: { [weak self] state in
            guard let self else { return }
            let allowed = state == .unmasked
            if self.allowsPlayback != allowed {
                self.allowsPlayback = allowed
                changed()
            }
        }))
    }
}
