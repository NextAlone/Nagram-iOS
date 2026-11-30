import AccountContext
import SwiftSignalKit
import TelegramCore
import UIKit

/// Connects one reusable media surface to its current item's analysis and reveal state.
public final class NagramSensitiveMediaBinding {
    private let disposable = MetaDisposable()
    private let spoilerImageDisposable = MetaDisposable()
    private weak var context: AccountContext?
    private var identity: AnyHashable?
    private var media: EngineMedia?
    private var isThumbnail = false
    private var display: ((NagramSensitiveMediaCover) -> Void)?

    public private(set) var cover: NagramSensitiveMediaCover?
    public private(set) var state = NagramSensitiveMediaState.unmasked
    public var isCovered: Bool { self.cover?.isHidden == false }
    public var coverageChanged: (() -> Void)?

    public init() {
    }

    deinit {
        self.disposable.dispose()
        self.spoilerImageDisposable.dispose()
    }

    public func reset() {
        self.disposable.set(nil)
        self.context = nil
        self.identity = nil
        self.media = nil
        self.display = nil
        self.state = .unmasked
        self.removeCover()
    }

    public func update(
        context: AccountContext, identity: AnyHashable, media: EngineMedia?,
        isThumbnail: Bool = false, imageData: Signal<Data, NoError>? = nil,
        display: @escaping (NagramSensitiveMediaCover) -> Void
    ) {
        guard let media else {
            self.reset()
            return
        }
        if self.context === context, self.identity == identity, self.media == media {
            self.display = display
            if let cover = self.cover, self.isCovered {
                display(cover)
            }
            if self.isThumbnail == isThumbnail { return }
            // Attaching the inline player changes the evidence we request for this video.
            // Keep its cover and the user's reveal while switching subscriptions.
            self.disposable.set(nil)
        } else {
            self.reset()
        }
        self.context = context
        self.identity = identity
        self.media = media
        self.isThumbnail = isThumbnail
        self.display = display
        self.disposable.set((nagramSensitiveMediaState(context: context, media: media, isThumbnail: isThumbnail, imageData: imageData)
        |> deliverOnMainQueue).startStrict(next: { [weak self] state in
            guard let self else { return }
            self.state = state
            switch state {
            case .unmasked:
                self.removeCover()
            case .pending, .sensitive:
                let wasCovered = self.isCovered
                let isNew = self.cover == nil
                let cover = self.cover ?? NagramSensitiveMediaCover(frame: .zero)
                if isNew {
                    self.cover = cover
                    cover.languageCode = context.sharedContext.currentPresentationData.with { $0 }.strings.baseLanguageCode
                    cover.revealed = { [weak self] in self?.coverageChanged?() }
                }
                cover.update(state: state)
                if self.isCovered {
                    self.display?(cover)
                }
                if isNew && !cover.usesHostSpoiler {
                    self.spoilerImageDisposable.set(nagramSensitiveMediaSpoilerImage(context: context, media: media, imageData: imageData).startStrict(next: { [weak cover] image in
                        cover?.spoilerImage = image
                    }))
                }
                if self.isCovered != wasCovered {
                    self.coverageChanged?()
                }
            }
        }))
    }

    private func removeCover() {
        self.spoilerImageDisposable.set(nil)
        let wasCovered = self.isCovered
        self.cover?.removeFromSuperview()
        self.cover = nil
        if wasCovered {
            self.coverageChanged?()
        }
    }
}
