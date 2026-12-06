import XCTest
import UIKit
import Display
import NagramSettings
@testable import GlassBackgroundComponent

// MARK: NAGRAM
final class NagramLiquidGlassSettingsTests: XCTestCase {
    private var previousProvider: (() -> GlassOverlayTransparencySettings)!
    private var previousControlHighlightEnabled: Bool = true
    private var previousUseCustomGlassImpl: Bool = false

    override func setUp() {
        super.setUp()
        self.previousProvider = currentGlassOverlayTransparencySettings
        self.previousControlHighlightEnabled = NagramSettings.shared.controlHighlightEnabled
        self.previousUseCustomGlassImpl = GlassBackgroundView.useCustomGlassImpl
    }

    override func tearDown() {
        currentGlassOverlayTransparencySettings = self.previousProvider
        NagramSettings.shared.controlHighlightEnabled = self.previousControlHighlightEnabled
        GlassBackgroundView.useCustomGlassImpl = self.previousUseCustomGlassImpl
        super.tearDown()
    }

    private func alpha(of color: UIColor?) -> CGFloat {
        guard let color else {
            return 0.0
        }
        var value: CGFloat = 0.0
        if color.getRed(nil, green: nil, blue: nil, alpha: &value) || color.getWhite(nil, alpha: &value) {
            return value
        }
        return color.cgColor.alpha
    }

    func testUntintedAndPanelVaryContinuouslyInCustomMode() {
        let untinted = GlassBackgroundView.TintColor(kind: .untinted)
        let panel = GlassBackgroundView.TintColor(kind: .panel)

        let zero = nagramResolvedNativeGlassEffect(
            tintColor: untinted,
            isDark: false,
            settings: GlassOverlayTransparencySettings(followsSystemTransparency: false, tintStrength: 0.0)
        )
        XCTAssertTrue(zero.isClear)
        XCTAssertNil(zero.color)

        let low = nagramResolvedNativeGlassEffect(
            tintColor: untinted,
            isDark: false,
            settings: GlassOverlayTransparencySettings(followsSystemTransparency: false, tintStrength: 0.25)
        )
        let mid = nagramResolvedNativeGlassEffect(
            tintColor: untinted,
            isDark: false,
            settings: GlassOverlayTransparencySettings(followsSystemTransparency: false, tintStrength: 0.6)
        )
        XCTAssertTrue(low.isClear)
        XCTAssertTrue(mid.isClear)
        XCTAssertGreaterThan(self.alpha(of: low.color), 0.0)
        XCTAssertGreaterThan(self.alpha(of: mid.color), self.alpha(of: low.color))

        let fullUntinted = nagramResolvedNativeGlassEffect(
            tintColor: untinted,
            isDark: false,
            settings: GlassOverlayTransparencySettings(followsSystemTransparency: false, tintStrength: 1.0)
        )
        XCTAssertFalse(fullUntinted.isClear)
        XCTAssertNil(fullUntinted.color)

        let midPanelDark = nagramResolvedNativeGlassEffect(
            tintColor: panel,
            isDark: true,
            settings: GlassOverlayTransparencySettings(followsSystemTransparency: false, tintStrength: 0.5)
        )
        XCTAssertTrue(midPanelDark.isClear)
        XCTAssertEqual(self.alpha(of: midPanelDark.color), 0.14, accuracy: 0.001)
    }

    func testGlassViewLiveReloadsTransparencyAndControlHighlight() {
        currentGlassOverlayTransparencySettings = {
            return GlassOverlayTransparencySettings(followsSystemTransparency: true, tintStrength: 1.0)
        }
        NagramSettings.shared.controlHighlightEnabled = true

        let glass = GlassBackgroundView(frame: CGRect(x: 0.0, y: 0.0, width: 80.0, height: 44.0))
        glass.update(
            size: CGSize(width: 80.0, height: 44.0),
            cornerRadius: 22.0,
            isDark: false,
            tintColor: .init(kind: .untinted),
            isInteractive: true,
            transition: .immediate
        )
        XCTAssertEqual(glass.params?.isInteractive, true)
        XCTAssertEqual(glass.params?.transparencySettings, GlassOverlayTransparencySettings(followsSystemTransparency: true, tintStrength: 1.0))

        currentGlassOverlayTransparencySettings = {
            return GlassOverlayTransparencySettings(followsSystemTransparency: false, tintStrength: 0.35)
        }
        NagramSettings.shared.controlHighlightEnabled = false
        NotificationCenter.default.post(name: glassOverlayTransparencySettingsDidChangeNotification, object: nil)

        XCTAssertEqual(glass.params?.isInteractive, false)
        XCTAssertEqual(glass.params?.transparencySettings, GlassOverlayTransparencySettings(followsSystemTransparency: false, tintStrength: 0.35))
    }

    func testLegacyGlassRespectsReduceTransparencyAndCustomStrength() {
        GlassBackgroundView.useCustomGlassImpl = true
        currentGlassOverlayTransparencySettings = {
            return GlassOverlayTransparencySettings(followsSystemTransparency: false, tintStrength: 0.4)
        }
        let glass = GlassBackgroundView(frame: CGRect(x: 0.0, y: 0.0, width: 48.0, height: 48.0))
        glass.update(
            size: CGSize(width: 48.0, height: 48.0),
            cornerRadius: 24.0,
            isDark: true,
            tintColor: .init(kind: .panel, innerColor: UIColor(white: 1.0, alpha: 0.5)),
            isInteractive: true,
            transition: .immediate
        )
        XCTAssertEqual(glass.shadowView?.alpha ?? -1.0, 0.4, accuracy: 0.001)

        let solidReduced = nagramAdjustedLegacyGlassColor(
            UIColor(white: 1.0, alpha: 0.0),
            isDark: true,
            isClearKind: true,
            settings: GlassOverlayTransparencySettings(followsSystemTransparency: true, tintStrength: 1.0),
            reduceTransparencyEnabled: true
        )
        XCTAssertEqual(self.alpha(of: solidReduced), 1.0, accuracy: 0.001)
    }

    func testHighlightGestureRecognizerRespectsControlHighlightToggle() {
        let hostView = UIView(frame: CGRect(x: 0.0, y: 0.0, width: 100.0, height: 44.0))
        let highlightContainer = UIView(frame: hostView.bounds)
        hostView.addSubview(highlightContainer)

        let recognizer = GlassHighlightGestureRecognizer(target: nil, action: nil)
        recognizer.highlightContainerView = highlightContainer
        hostView.addGestureRecognizer(recognizer)

        NagramSettings.shared.controlHighlightEnabled = false
        recognizer.touchesBegan(Set([UITouch()]), with: UIEvent())
        XCTAssertEqual(highlightContainer.layer.sublayers?.count ?? 0, 0, "disabled control highlight must not add highlight layers")

        NagramSettings.shared.controlHighlightEnabled = true
        recognizer.touchesBegan(Set([UITouch()]), with: UIEvent())
        XCTAssertGreaterThan(highlightContainer.layer.sublayers?.count ?? 0, 0, "enabled control highlight adds highlight layer")

        NagramSettings.shared.controlHighlightEnabled = false
        NotificationCenter.default.post(name: glassOverlayTransparencySettingsDidChangeNotification, object: nil)
        recognizer.reset()
    }
}
