import Foundation
import AccountContext
import Display
import NagramStrings
import TooltipUI
import UIKit

public func nagramProfileBadgeString(_ key: String, languageCode: String) -> String {
    let normalizedLanguageCode = languageCode.lowercased()
    let languageCode: String
    if normalizedLanguageCode.hasPrefix("zh-hans") || normalizedLanguageCode == "zh-cn" {
        languageCode = "zh-hans"
    } else if normalizedLanguageCode.hasPrefix("zh-hant") || normalizedLanguageCode == "zh-tw" || normalizedLanguageCode == "zh-hk" {
        languageCode = "zh-hant"
    } else if normalizedLanguageCode.hasPrefix("ja") {
        languageCode = "ja"
    } else {
        languageCode = "en"
    }
    return ngI18n(key, languageCode)
}

// MARK: NAGRAM — Profile role badges are maintained by Telegram user ID.
public enum NagramProfileBadge: Equatable {
    case developer
    case sponsor
}

private let nagramDeveloperUserIds: Set<Int64> = [
    896711046, // nekohasekai
    380570774, // Haruhi
    784901712, // NextAlone
    457896977, // Queally
    782954985, // MaiTungTM
    1711019015,  // Lagrio
    554072292,  // NahidaBuer
    5412523572, // blxueya
    676660002, // xtao
    1068402676, // Kitsune
    6244360706, // Sevtinge
    625965913,   // YuKongA
    387785790,    // waifucon
    812417693,  // lutit
]

private let nagramSponsorUserIds: Set<Int64> = [
    5382987111,  // Miaoqiqi
    5555116287,  // Natu
]

public func nagramProfileBadge(userId: Int64) -> NagramProfileBadge? {
    if nagramDeveloperUserIds.contains(userId) {
        return .developer
    }
    if nagramSponsorUserIds.contains(userId) {
        return .sponsor
    }
    return nil
}

public func nagramProfileBadgeTitleKey(_ badge: NagramProfileBadge) -> String {
    switch badge {
    case .developer:
        return "Nagram.ProfileBadge.Developer"
    case .sponsor:
        return "Nagram.ProfileBadge.Sponsor"
    }
}

public func nagramProfileBadgeInfoKey(_ badge: NagramProfileBadge) -> String {
    switch badge {
    case .developer:
        return "Nagram.ProfileBadge.Developer.Info"
    case .sponsor:
        return "Nagram.ProfileBadge.Sponsor.Info"
    }
}

public final class NagramProfileBadgeView: UIControl {
    private let backgroundView = UIView()
    private let titleLabel = UILabel()

    public override init(frame: CGRect) {
        super.init(frame: frame)

        self.isHidden = true
        self.isUserInteractionEnabled = true
        self.addSubview(self.backgroundView)
        self.addSubview(self.titleLabel)

        self.titleLabel.font = Font.medium(11.0)
        self.titleLabel.textAlignment = .center
        self.titleLabel.isUserInteractionEnabled = false
        self.backgroundView.isUserInteractionEnabled = false
    }

    public required init?(coder: NSCoder) {
        preconditionFailure()
    }

    public override var isHighlighted: Bool {
        didSet {
            self.alpha = self.isHighlighted ? 0.55 : 1.0
        }
    }

    public static func width(for title: String) -> CGFloat {
        return ceil(min(120.0, (title as NSString).size(withAttributes: [.font: Font.medium(11.0)]).width)) + 12.0
    }

    public func update(title: String?, fillColor: UIColor, foregroundColor: UIColor) -> CGSize {
        guard let title, !title.isEmpty else {
            self.isHidden = true
            self.frame = CGRect(origin: self.frame.origin, size: CGSize())
            return CGSize()
        }

        self.isHidden = false
        self.backgroundView.backgroundColor = fillColor
        self.titleLabel.textColor = foregroundColor
        self.titleLabel.text = title
        self.isAccessibilityElement = true
        self.accessibilityLabel = title
        self.accessibilityTraits = .button

        let textSize = self.titleLabel.sizeThatFits(CGSize(width: 120.0, height: 18.0))
        let size = CGSize(width: Self.width(for: title), height: 18.0)
        self.backgroundView.frame = CGRect(origin: CGPoint(), size: size)
        self.backgroundView.layer.cornerRadius = size.height * 0.5
        self.titleLabel.frame = CGRect(origin: CGPoint(x: 6.0, y: floor((size.height - textSize.height) / 2.0)), size: textSize)
        return size
    }
}

public func nagramShowProfileBadgeInfo(_ badge: NagramProfileBadge, languageCode: String, sourceView: UIView, context: AccountContext, controller: ViewController) {
    let title = nagramProfileBadgeString(nagramProfileBadgeTitleKey(badge), languageCode: languageCode)
    let text = nagramProfileBadgeString(nagramProfileBadgeInfoKey(badge), languageCode: languageCode)

    let attributedText = NSMutableAttributedString(string: title, attributes: [
        .font: Font.semibold(13.0),
        .foregroundColor: UIColor.white
    ])
    attributedText.append(NSAttributedString(string: "\n\(text)", attributes: [
        .font: Font.regular(13.0),
        .foregroundColor: UIColor.white.withAlphaComponent(0.86)
    ]))

    let sourceRect = sourceView.convert(sourceView.bounds, to: controller.view)
    let tooltipController = TooltipScreen(
        context: context,
        account: context.account,
        sharedContext: context.sharedContext,
        text: .attributedString(text: attributedText),
        style: .customBlur(UIColor(rgb: 0x000000, alpha: 0.65), -4.0),
        arrowStyle: .small,
        location: .point(sourceRect, .bottom),
        isShimmering: true,
        cornerRadius: 10.0,
        shouldDismissOnTouch: { _, _ in
            return .dismiss(consume: false)
        }
    )
    controller.present(tooltipController, in: .current)
}
