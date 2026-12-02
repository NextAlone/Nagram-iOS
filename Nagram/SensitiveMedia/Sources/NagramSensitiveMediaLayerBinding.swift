import AccountContext
import Display
import SwiftSignalKit
import TelegramCore
import UIKit

public extension NagramSensitiveMediaDisplay {
    // mediaGridMessagePhoto requests the largest non-progressive photo for tiny previews.
    static func mediaGridThumbnail(_ media: EngineMedia?, width: Int = 127, videoPoster: NagramSensitiveMediaVideoPoster? = nil) -> Self {
        if case let .file(file)? = media, file.isVideo, let videoPoster { return .videoPoster(videoPoster) }
        guard case let .image(image)? = media else { return .smallest }
        if width < 40, progressiveImageRepresentation(image.representations) == nil, let largest = largestImageRepresentation(image.representations) {
            return .representation(id: EngineMediaResource.Id(largest.resource.id))
        }
        return .photo(width: width)
    }

    // chatMessagePhotoThumbnail scales this representation to create its cached thumbnail.
    static func messageThumbnail(_ media: EngineMedia?, videoPoster: NagramSensitiveMediaVideoPoster? = nil) -> Self {
        if case let .file(file)? = media, file.isVideo, let videoPoster { return .videoPoster(videoPoster) }
        if case let .image(image)? = media, let representation = image.representationForDisplayAtSize(PixelDimensions(width: 1280, height: 1280)) {
            return .representation(id: EngineMediaResource.Id(representation.resource.id))
        }
        return .smallest
    }
}

/// Adds a cover to media rendered in a layer, preserving its existing tap and fetch controls.
public final class NagramSensitiveMediaLayerBinding {
    private weak var context: AccountContext?
    private var peerId: EnginePeer.Id?
    private var surface: NagramSensitiveMediaSurface = .chat
    private weak var host: CALayer?
    private var isThumbnail = true
    private var mediaDisplay: NagramSensitiveMediaDisplay = .photo(width: 1280)
    private var allowsPersistentCache = true
    private var media: EngineMedia?
    private let disposable = MetaDisposable()
    private let spoilerImageDisposable = MetaDisposable()
    private var cover: NagramSensitiveMediaCoverLayer?
    private let belowHostControls: Bool

    public var isCovered: Bool { self.cover?.isMasking == true }
    public var badgeInsets: UIEdgeInsets = .zero {
        didSet {
            if self.badgeInsets != oldValue { self.cover?.badgeInsets = self.badgeInsets }
        }
    }
    public var cornerRadius: CGFloat = 0.0 {
        didSet {
            guard let cover = self.cover, cover.cornerRadius != self.cornerRadius else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            cover.cornerRadius = self.cornerRadius
            CATransaction.commit()
        }
    }

    public init(belowHostControls: Bool = false) {
        self.belowHostControls = belowHostControls
    }

    deinit {
        self.disposable.dispose()
        self.spoilerImageDisposable.dispose()
    }

    public func reset() {
        self.disposable.set(nil)
        self.spoilerImageDisposable.set(nil)
        self.context = nil
        self.peerId = nil
        self.host = nil
        self.media = nil
        self.cover?.removeFromSuperlayer()
        self.cover = nil
    }

    public func update(context: AccountContext, peerId: EnginePeer.Id?, surface: NagramSensitiveMediaSurface = .chat, media: EngineMedia?, host: CALayer, isThumbnail: Bool = true, display: NagramSensitiveMediaDisplay = .photo(width: 1280), allowsPersistentCache: Bool = true, imageData: Signal<Data, NoError>? = nil) {
        guard let media else {
            self.reset()
            return
        }
        guard self.context !== context || self.peerId != peerId || self.surface != surface || self.media != media || self.host !== host || self.isThumbnail != isThumbnail || self.mediaDisplay != display || self.allowsPersistentCache != allowsPersistentCache else {
            return
        }
        self.reset()
        self.context = context
        self.peerId = peerId
        self.surface = surface
        self.host = host
        self.isThumbnail = isThumbnail
        self.mediaDisplay = display
        self.allowsPersistentCache = allowsPersistentCache
        self.media = media
        self.disposable.set((nagramSensitiveMediaState(context: context, peerId: peerId, surface: surface, media: media, isThumbnail: isThumbnail, display: display, allowsPersistentCache: allowsPersistentCache, imageData: imageData)
        |> deliverOnMainQueue).startStrict(next: { [weak self, weak host] state in
            guard let self, let host else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            defer { CATransaction.commit() }
            switch state {
            case .pending, .unmasked:
                self.spoilerImageDisposable.set(nil)
                self.cover?.removeFromSuperlayer()
                self.cover = nil
            case .sensitive, .failed:
                let cover: NagramSensitiveMediaCoverLayer
                if let current = self.cover {
                    cover = current
                } else {
                    cover = NagramSensitiveMediaCoverLayer()
                    cover.cornerRadius = self.cornerRadius
                    cover.badgeInsets = self.badgeInsets
                    if self.belowHostControls {
                        // TransformImageNode draws its image in the host's contents.
                        host.insertSublayer(cover, at: 0)
                    } else {
                        cover.zPosition = 1.0
                        host.addSublayer(cover)
                    }
                    self.cover = cover
                }
                if state == .sensitive && !cover.isMasking {
                    self.spoilerImageDisposable.set(nagramSensitiveMediaSpoilerImage(context: context, media: media, imageData: imageData).startStrict(next: { [weak cover] image in
                        cover?.spoilerImage = image
                    }))
                } else if state == .failed && cover.isMasking {
                    self.spoilerImageDisposable.set(nil)
                    cover.spoilerImage = nil
                }
                cover.frame = host.bounds
                cover.update(state: state, languageCode: context.sharedContext.currentPresentationData.with { $0 }.strings.baseLanguageCode)
            }
        }))
    }

    public func layout(in bounds: CGRect, badgeInsets: UIEdgeInsets? = nil, transition: ContainedViewLayoutTransition = .immediate) {
        let insets = badgeInsets ?? self.badgeInsets
        let insetsChanged = self.badgeInsets != insets
        self.badgeInsets = insets
        guard let cover, cover.frame != bounds || insetsChanged else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        cover.frame = bounds
        cover.layoutBadge(transition: transition)
        CATransaction.commit()
    }
}
