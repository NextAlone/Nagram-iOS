import Foundation
import UIKit
import Display

// MARK: NAGRAM
/// The fork's role badge after the name (Developer, Sponsor): the legacy header's `NagramProfileBadgeView`, a pill 18 pt
/// tall with an 11 pt medium title. One of the header's marks: the header lays it out at rest and its pass moves it with
/// the name (`ProfileHeaderView.applyCollapse`).
final class ProfileNagramBadgeView: UIControl {
    static let height: CGFloat = 18.0
    private static let font = Font.medium(11.0)

    private let backgroundView = UIView()
    private let titleLabel = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)

        self.isHidden = true
        self.backgroundView.isUserInteractionEnabled = false
        self.backgroundView.layer.cornerRadius = ProfileNagramBadgeView.height * 0.5
        self.addSubview(self.backgroundView)
        self.titleLabel.font = ProfileNagramBadgeView.font
        self.titleLabel.textAlignment = .center
        self.titleLabel.isUserInteractionEnabled = false
        self.addSubview(self.titleLabel)
        self.isAccessibilityElement = true
        self.accessibilityTraits = .button
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isHighlighted: Bool {
        didSet {
            self.backgroundView.alpha = self.isHighlighted ? 0.55 : 1.0
            self.titleLabel.alpha = self.isHighlighted ? 0.55 : 1.0
        }
    }

    /// The pill's width for a title: the text (at most 120 pt) and 6 pt on each side.
    static func width(title: String) -> CGFloat {
        let textWidth = ceil(NSAttributedString(string: title, attributes: [.font: ProfileNagramBadgeView.font]).boundingRect(with: CGSize(width: 10000.0, height: 100.0), options: [.usesLineFragmentOrigin], context: nil).width)
        return min(textWidth, 120.0) + 12.0
    }

    /// Draws the title in a pill of `size`; the header sets the view's own frame.
    func update(title: String, size: CGSize, fillColor: UIColor, foregroundColor: UIColor) {
        self.backgroundView.backgroundColor = fillColor
        self.backgroundView.frame = CGRect(origin: CGPoint(), size: size)
        self.titleLabel.textColor = foregroundColor
        self.titleLabel.text = title
        self.titleLabel.frame = CGRect(x: 6.0, y: 0.0, width: max(0.0, size.width - 12.0), height: size.height)
        self.accessibilityLabel = title
    }
}
