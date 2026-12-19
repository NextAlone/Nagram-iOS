import Foundation
import XCTest
@testable import NagramSettings

final class ChannelStarsReactionSettingsTests: XCTestCase {
    func testDefaultsAndPremiumGating() {
        let settings = NagramSettings.shared
        let savedHide = settings.hideChannelStarsReaction
        let savedConfirm = settings.confirmStarsReaction
        defer {
            settings.hideChannelStarsReaction = savedHide
            settings.confirmStarsReaction = savedConfirm
        }

        settings.hideChannelStarsReaction = true
        settings.confirmStarsReaction = true

        XCTAssertFalse(settings.shouldHideChannelStarsReaction(isPremium: false))
        XCTAssertTrue(settings.shouldHideChannelStarsReaction(isPremium: true))
        XCTAssertFalse(settings.shouldConfirmStarsReaction(isPremium: false))
        XCTAssertTrue(settings.shouldConfirmStarsReaction(isPremium: true))

        settings.hideChannelStarsReaction = false
        settings.confirmStarsReaction = false
        XCTAssertFalse(settings.shouldHideChannelStarsReaction(isPremium: true))
        XCTAssertFalse(settings.shouldConfirmStarsReaction(isPremium: true))
    }
}
