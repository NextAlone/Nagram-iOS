import XCTest
import UIKit
@testable import Display

// MARK: NAGRAM
final class NagramGlassOverlayTransparencyTests: XCTestCase {
    private var previousProvider: (() -> GlassOverlayTransparencySettings)!

    override func setUp() {
        super.setUp()
        self.previousProvider = currentGlassOverlayTransparencySettings
    }

    override func tearDown() {
        currentGlassOverlayTransparencySettings = self.previousProvider
        super.tearDown()
    }

    private func alpha(of color: UIColor) -> CGFloat {
        var value: CGFloat = 0.0
        if color.getRed(nil, green: nil, blue: nil, alpha: &value) || color.getWhite(nil, alpha: &value) {
            return value
        }
        return color.cgColor.alpha
    }

    func testFollowSystemRespectsSystemReduceTransparency() {
        let base = UIColor(white: 0.1, alpha: 0.8)
        let settings = GlassOverlayTransparencySettings(followsSystemTransparency: true, tintStrength: 0.3)

        let normal = adjustedGlassOverlayColor(base, enableBlur: true, settings: settings, isSystemReduceTransparencyEnabled: false)
        XCTAssertEqual(self.alpha(of: normal), 0.8, accuracy: 0.001)

        let reduced = adjustedGlassOverlayColor(base, enableBlur: true, settings: settings, isSystemReduceTransparencyEnabled: true)
        XCTAssertEqual(self.alpha(of: reduced), 1.0, accuracy: 0.001)
    }

    func testCustomTintStrengthScalesBlurredOverlayAndOverridesSystemReduceTransparency() {
        let base = UIColor(white: 1.0, alpha: 0.8)

        let zero = adjustedGlassOverlayColor(
            base,
            enableBlur: true,
            settings: GlassOverlayTransparencySettings(followsSystemTransparency: false, tintStrength: 0.0),
            isSystemReduceTransparencyEnabled: true
        )
        XCTAssertEqual(self.alpha(of: zero), 0.0, accuracy: 0.001)

        let half = adjustedGlassOverlayColor(
            base,
            enableBlur: true,
            settings: GlassOverlayTransparencySettings(followsSystemTransparency: false, tintStrength: 0.5),
            isSystemReduceTransparencyEnabled: true
        )
        XCTAssertEqual(self.alpha(of: half), 0.4, accuracy: 0.001)

        let full = adjustedGlassOverlayColor(
            base,
            enableBlur: true,
            settings: GlassOverlayTransparencySettings(followsSystemTransparency: false, tintStrength: 1.0),
            isSystemReduceTransparencyEnabled: false
        )
        XCTAssertEqual(self.alpha(of: full), 0.8, accuracy: 0.001)
    }

    func testNonBlurredSolidSurfaceKeepsOriginalAlphaInCustomMode() {
        let solid = UIColor(white: 0.2, alpha: 1.0)
        let adjusted = adjustedGlassOverlayColor(
            solid,
            enableBlur: false,
            settings: GlassOverlayTransparencySettings(followsSystemTransparency: false, tintStrength: 0.0),
            isSystemReduceTransparencyEnabled: false
        )
        XCTAssertEqual(self.alpha(of: adjusted), 1.0, accuracy: 0.001)
    }

    func testBlurredBackgroundViewReloadsLiveOnNotification() {
        currentGlassOverlayTransparencySettings = {
            return GlassOverlayTransparencySettings(followsSystemTransparency: true, tintStrength: 1.0)
        }
        let view = BlurredBackgroundView(color: UIColor(white: 1.0, alpha: 0.8), enableBlur: true)
        view.update(size: CGSize(width: 120.0, height: 44.0), transition: .immediate)
        XCTAssertNotNil(view.effectView)

        currentGlassOverlayTransparencySettings = {
            return GlassOverlayTransparencySettings(followsSystemTransparency: false, tintStrength: 0.25)
        }
        NotificationCenter.default.post(name: glassOverlayTransparencySettingsDidChangeNotification, object: nil)

        XCTAssertNotNil(view.effectView, "0..100% custom tint keeps the blur view alive")
        let renderedColor = view.subviews.last?.layer.backgroundColor.map(UIColor.init(cgColor:))
        XCTAssertEqual(renderedColor.map(self.alpha(of:)) ?? -1.0, 0.2, accuracy: 0.001)
    }
}
