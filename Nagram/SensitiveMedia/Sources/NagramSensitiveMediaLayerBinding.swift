import AccountContext
import SwiftSignalKit
import TelegramCore
import UIKit

/// Adds a cover to media rendered in a layer, preserving its existing tap and fetch controls.
public final class NagramSensitiveMediaLayerBinding {
    private weak var context: AccountContext?
    private weak var host: CALayer?
    private var isThumbnail = true
    private var media: EngineMedia?
    private let disposable = MetaDisposable()
    private let spoilerImageDisposable = MetaDisposable()
    private var cover: NagramSensitiveMediaCoverLayer?

    public var isCovered: Bool { self.cover != nil }
    public var badgeInsets: UIEdgeInsets = .zero {
        didSet { self.cover?.badgeInsets = self.badgeInsets }
    }

    public init() {
    }

    deinit {
        self.disposable.dispose()
        self.spoilerImageDisposable.dispose()
    }

    public func reset() {
        self.disposable.set(nil)
        self.spoilerImageDisposable.set(nil)
        self.context = nil
        self.host = nil
        self.media = nil
        self.cover?.removeFromSuperlayer()
        self.cover = nil
    }

    public func update(context: AccountContext, media: EngineMedia?, host: CALayer, isThumbnail: Bool = true, imageData: Signal<Data, NoError>? = nil) {
        guard let media else {
            self.reset()
            return
        }
        guard self.context !== context || self.media != media || self.host !== host || self.isThumbnail != isThumbnail else {
            return
        }
        self.reset()
        self.context = context
        self.host = host
        self.isThumbnail = isThumbnail
        self.media = media
        self.disposable.set((nagramSensitiveMediaState(context: context, media: media, isThumbnail: isThumbnail, imageData: imageData)
        |> deliverOnMainQueue).startStrict(next: { [weak self, weak host] state in
            guard let self, let host else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            defer { CATransaction.commit() }
            switch state {
            case .unmasked:
                self.spoilerImageDisposable.set(nil)
                self.cover?.removeFromSuperlayer()
                self.cover = nil
            case .pending, .sensitive:
                let cover: NagramSensitiveMediaCoverLayer
                if let current = self.cover {
                    cover = current
                } else {
                    cover = NagramSensitiveMediaCoverLayer()
                    // Keep image crossfades below the protection layer.
                    cover.zPosition = 1.0
                    cover.badgeInsets = self.badgeInsets
                    host.addSublayer(cover)
                    self.cover = cover
                    self.spoilerImageDisposable.set(nagramSensitiveMediaSpoilerImage(context: context, media: media, imageData: imageData).startStrict(next: { [weak cover] image in
                        cover?.spoilerImage = image
                    }))
                }
                cover.frame = host.bounds
                cover.update(state: state)
            }
        }))
    }

    public func layout(in bounds: CGRect) {
        guard let cover, cover.frame != bounds else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        cover.frame = bounds
        CATransaction.commit()
    }
}
