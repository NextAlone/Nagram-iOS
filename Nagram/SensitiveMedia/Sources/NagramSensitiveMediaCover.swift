import Display
import InvisibleInkDustNode
import NagramStrings
import SensitiveContentAnalysis
import UIKit

public final class NagramSensitiveMediaCoverLayer: CALayer {
    private var dustLayer: MediaDustLayer?
    public var spoilerImage: UIImage? {
        didSet {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            self.dustLayer?.contents = self.spoilerImage?.cgImage
            CATransaction.commit()
        }
    }
    fileprivate var usesHostSpoiler = false {
        didSet {
            if self.usesHostSpoiler != oldValue {
                self.updateSpoiler()
            }
        }
    }
    private let badge = CALayer()
    public var badgeInsets: UIEdgeInsets = .zero {
        didSet { if self.badgeInsets != oldValue { self.setNeedsLayout() } }
    }

    public override init() {
        super.init()
        self.masksToBounds = true
        self.isHidden = true
        self.badge.contents = NagramSensitiveMediaBadge.image
        self.addSublayer(self.badge)
    }

    public override init(layer: Any) {
        super.init(layer: layer)
    }

    public required init?(coder: NSCoder) {
        return nil
    }

    public func update(state: NagramSensitiveMediaState) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        self.isHidden = state == .unmasked
        self.updateSpoiler()
        self.badge.isHidden = state != .sensitive
        CATransaction.commit()
    }

    private func updateSpoiler() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        // Cover the full bounds even before the thumbnail arrives or the dust layer lays out.
        self.backgroundColor = self.usesHostSpoiler ? nil : UIColor(white: 0.14, alpha: 1).cgColor
        guard !self.isHidden, !self.usesHostSpoiler else {
            self.dustLayer?.removeFromSuperlayer()
            self.dustLayer = nil
            return
        }
        guard self.dustLayer == nil else { return }
        let dustLayer = MediaDustLayer()
        dustLayer.masksToBounds = true
        dustLayer.contents = self.spoilerImage?.cgImage
        self.insertSublayer(dustLayer, at: 0)
        self.dustLayer = dustLayer
        self.setNeedsLayout()
    }

    public override func layoutSublayers() {
        super.layoutSublayers()
        guard !self.bounds.isEmpty else { return }
        if let dustLayer = self.dustLayer, dustLayer.frame != self.bounds {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            dustLayer.frame = self.bounds
            dustLayer.updateLayout(size: self.bounds.size)
            CATransaction.commit()
        }
        self.layoutBadge(transition: .immediate)
    }

    func layoutBadge(transition: ContainedViewLayoutTransition) {
        let size = NagramSensitiveMediaBadge.size
        let availableWidth = self.bounds.width - self.badgeInsets.left - self.badgeInsets.right
        // Leave room for the trailing margin and rounding on narrow, cropped thumbnails.
        let scale = min(1, max(0, floor(availableWidth) - 2) / (size.width + 6), self.bounds.height / 28)
        let width = ceil(size.width * scale)
        let height = ceil(size.height * scale)
        let margin = ceil(6 * scale)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let frame = CGRect(x: max(self.badgeInsets.left, self.bounds.width - self.badgeInsets.right - margin - width), y: self.badgeInsets.top + margin, width: width, height: height)
        let badgeTransition: ContainedViewLayoutTransition = self.badge.bounds.isEmpty ? .immediate : transition
        badgeTransition.updateFrame(layer: self.badge, frame: frame)
        CATransaction.commit()
    }
}

// Chat's tap/double-tap recognizer yields to buttons so their touch-up action can finish.
public final class NagramSensitiveMediaCover: UIButton {
    public var spoilerImage: UIImage? {
        get { self.maskLayer.spoilerImage }
        set { self.maskLayer.spoilerImage = newValue }
    }
    /// The chat bubble already supplies its own blurred image and interactive media dust.
    public var usesHostSpoiler: Bool {
        get { self.maskLayer.usesHostSpoiler }
        set { self.maskLayer.usesHostSpoiler = newValue }
    }
    public var revealed: (() -> Void)?
    public private(set) var revealPoint: CGPoint?
    public var allowsPendingReveal = false {
        didSet { if self.allowsPendingReveal != oldValue { self.applyState() } }
    }
    public var revealsPendingOnMediaTap = false {
        didSet { if self.revealsPendingOnMediaTap != oldValue { self.applyState() } }
    }
    public var languageCode = "en" {
        didSet { if self.languageCode != oldValue { self.applyState() } }
    }
    public var badgeInsets: UIEdgeInsets {
        get { self.maskLayer.badgeInsets }
        set { self.maskLayer.badgeInsets = newValue }
    }
    private let maskLayer = NagramSensitiveMediaCoverLayer()
    private var chatMask: (corners: ImageCorners, size: CGSize, image: UIImage)?
    private let uncheckedLabel = UILabel()
    private var analysisState = NagramSensitiveMediaState.unmasked
    private(set) var revealedState: NagramSensitiveMediaState?

    public override init(frame: CGRect) {
        super.init(frame: frame)
        self.clipsToBounds = true
        self.layer.addSublayer(self.maskLayer)
        self.uncheckedLabel.font = .preferredFont(forTextStyle: .subheadline)
        self.uncheckedLabel.textColor = .white
        self.uncheckedLabel.backgroundColor = UIColor(white: 0.27, alpha: 1)
        self.uncheckedLabel.textAlignment = .center
        self.uncheckedLabel.adjustsFontSizeToFitWidth = true
        self.uncheckedLabel.layer.cornerRadius = 8
        self.uncheckedLabel.clipsToBounds = true
        self.addSubview(self.uncheckedLabel)
        self.accessibilityTraits = .button
        self.addTarget(self, action: #selector(self.reveal(_:for:)), for: .touchUpInside)
        self.applyState()
    }

    public required init?(coder: NSCoder) {
        return nil
    }

    /// Use the same alpha silhouette as the chat image, including its tail and transparent gutter.
    public func applyChatMask(to view: UIView, corners: ImageCorners) {
        let size = view.bounds.size
        guard size.width > 0, size.height > 0 else { return }
        if self.chatMask?.corners != corners || self.chatMask?.size != size {
            guard let image = Self.chatMaskImage(corners: corners, size: size) else { return }
            self.chatMask = (corners, size, image)
        }
        let mask = view.mask as? UIImageView ?? UIImageView()
        mask.image = self.chatMask?.image
        mask.frame = view.bounds
        if view.mask !== mask {
            view.mask = mask
        }
    }

    private static func chatMaskImage(corners: ImageCorners, size: CGSize) -> UIImage? {
        let edges = corners.extendedEdges
        var caps = UIEdgeInsets(
            top: ceil(max(corners.topLeft.radius, corners.topRight.radius)),
            left: ceil(max(corners.topLeft.radius, corners.bottomLeft.radius) + edges.left),
            bottom: ceil(max(corners.bottomLeft.radius, corners.bottomRight.radius)),
            right: ceil(max(corners.topRight.radius, corners.bottomRight.radius) + edges.right)
        )
        if case let .Tail(_, tail) = corners.bottomLeft {
            caps.left = max(caps.left, ceil(tail.size.width))
            caps.bottom = max(caps.bottom, ceil(tail.size.height))
        }
        if case let .Tail(_, tail) = corners.bottomRight {
            caps.right = max(caps.right, ceil(tail.size.width))
            caps.bottom = max(caps.bottom, ceil(tail.size.height))
        }
        // Preserve the native renderer's pixel rounding on fractional album tiles.
        let maskSize = CGSize(
            width: size.width.rounded(.down) == size.width ? min(size.width, caps.left + caps.right + 1) : size.width,
            height: size.height.rounded(.down) == size.height ? min(size.height, caps.top + caps.bottom + 1) : size.height
        )
        if maskSize.width == size.width {
            caps.left = 0
            caps.right = 0
        }
        if maskSize.height == size.height {
            caps.top = 0
            caps.bottom = 0
        }
        let body = CGSize(width: maskSize.width - edges.left - edges.right, height: maskSize.height)
        let arguments = TransformImageArguments(corners: corners, imageSize: body, boundingSize: body, intrinsicInsets: .zero)
        guard let context = DrawingContext(size: maskSize, clear: true) else { return nil }
        context.withContext { c in
            c.setFillColor(UIColor.black.cgColor)
            c.fill(arguments.drawingRect)
        }
        addCorners(context, arguments: arguments)
        return context.generateImage()?.resizableImage(withCapInsets: caps, resizingMode: .stretch)
    }

    func restoreReveal(_ state: NagramSensitiveMediaState?) {
        self.revealedState = state
    }

    func forgetReveal() {
        self.revealedState = nil
        self.revealPoint = nil
        self.applyState()
    }

    public func reset() {
        self.revealedState = nil
        self.revealPoint = nil
        self.update(state: .unmasked)
    }

    public func update(state: NagramSensitiveMediaState) {
        if state == .unmasked || (state == .sensitive && self.revealedState == .pending) {
            self.revealedState = nil
        }
        self.analysisState = state
        self.applyState()
    }

    private func applyState() {
        let revealed = self.revealedState == .sensitive || self.analysisState == self.revealedState
        let visibleState: NagramSensitiveMediaState = revealed ? .unmasked : self.analysisState
        self.maskLayer.update(state: visibleState)
        self.isHidden = visibleState == .unmasked
        let showUnchecked = (self.allowsPendingReveal || self.revealsPendingOnMediaTap) && visibleState == .pending
        self.isUserInteractionEnabled = visibleState == .sensitive || showUnchecked
        self.isAccessibilityElement = self.isUserInteractionEnabled
        self.uncheckedLabel.isHidden = !showUnchecked
        if showUnchecked {
            self.uncheckedLabel.text = ngI18n("Nagram.MaskSensitiveMedia.ShowUnchecked", self.languageCode)
        }
        self.accessibilityLabel = showUnchecked ? self.uncheckedLabel.text : ngI18n("Nagram.MaskSensitiveMedia.Reveal", self.languageCode)
        self.setNeedsLayout()
    }

    @objc private func reveal(_ sender: UIControl, for event: UIEvent?) {
        guard !self.isHidden, self.isUserInteractionEnabled else { return }
        let point = event?.touches(for: sender)?.first?.location(in: self)
        if #available(iOS 17.0, *), SCSensitivityAnalyzer().analysisPolicy == .descriptiveInterventions {
            guard var presenter = self.window?.rootViewController else { return }
            while let presented = presenter.presentedViewController {
                presenter = presented
            }
            guard !(presenter is UIAlertController) else { return }
            let state = self.analysisState
            let messageKey = state == .pending ? "Nagram.MaskSensitiveMedia.UncheckedGuidance" : "Nagram.MaskSensitiveMedia.Guidance"
            let alert = UIAlertController(title: ngI18n("Nagram.MaskSensitiveMedia.BeforeViewing", self.languageCode), message: ngI18n(messageKey, self.languageCode), preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: ngI18n("Nagram.MaskSensitiveMedia.KeepCovered", self.languageCode), style: .cancel))
            alert.addAction(UIAlertAction(title: ngI18n("Nagram.MaskSensitiveMedia.View", self.languageCode), style: .default) { [weak self] _ in
                guard let self, self.window != nil, !self.isHidden, self.analysisState == state else { return }
                self.showMedia(at: point)
            })
            presenter.present(alert, animated: true)
        } else {
            self.showMedia(at: point)
        }
    }

    private func showMedia(at point: CGPoint?) {
        self.revealPoint = point
        self.revealedState = self.analysisState
        self.applyState()
        self.revealed?()
    }

    public override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        if self.analysisState == .pending && !self.revealsPendingOnMediaTap {
            return !self.uncheckedLabel.isHidden && self.uncheckedLabel.frame.contains(point)
        }
        return super.point(inside: point, with: event)
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        self.maskLayer.frame = self.bounds
        guard !self.uncheckedLabel.isHidden else { return }
        let width = min(self.bounds.width, self.uncheckedLabel.intrinsicContentSize.width + 24)
        let height = min(self.bounds.height, max(44, self.uncheckedLabel.intrinsicContentSize.height + 12))
        self.uncheckedLabel.frame = CGRect(x: (self.bounds.width - width) * 0.5, y: min(self.bounds.height - height, self.bounds.midY + 36), width: width, height: height)
    }
}
