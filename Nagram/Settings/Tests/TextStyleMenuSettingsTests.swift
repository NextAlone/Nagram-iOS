@testable import NagramSettings
import XCTest

final class TextStyleMenuSettingsTests: XCTestCase {
    private let settings = NagramSettings.shared

    override func setUp() {
        super.setUp()
        self.settings.resetTextStyleMenu()
        self.settings.resetTextStyleToolbarItems()
    }

    override func tearDown() {
        self.settings.resetTextStyleMenu()
        self.settings.resetTextStyleToolbarItems()
        super.tearDown()
    }

    func testClearFormattingDefaults() {
        XCTAssertTrue(self.settings.textStyleMenuItemOrder.contains(.clearFormatting))
        XCTAssertTrue(self.settings.textStyleToolbarItemOrder.contains(.clearFormatting))
        XCTAssertTrue(self.settings.enabledTextStyleToolbarItems.contains(.clearFormatting))
        XCTAssertFalse(self.settings.isTextStyleMenuItemEnabled(.clearFormatting))
        XCTAssertFalse(self.settings.enabledTextStyleMenuItems.contains(.clearFormatting))
        XCTAssertFalse(NagramTextStyleMenuItemId.clearFormatting.glyph.isEmpty)
    }

    func testClearFormattingMenuToggleReorderAndReset() {
        self.settings.setTextStyleMenuItemEnabled(.clearFormatting, enabled: true)
        XCTAssertTrue(self.settings.isTextStyleMenuItemEnabled(.clearFormatting))
        XCTAssertEqual(self.settings.enabledTextStyleMenuItems, [.clearFormatting])

        var order = self.settings.textStyleMenuItemOrder.filter { $0 != .clearFormatting }
        order.insert(.clearFormatting, at: 0)
        self.settings.textStyleMenuItemOrder = order
        XCTAssertEqual(self.settings.textStyleMenuItemOrder.first, .clearFormatting)

        self.settings.setTextStyleMenuItemEnabled(.clearFormatting, enabled: false)
        XCTAssertFalse(self.settings.isTextStyleMenuItemEnabled(.clearFormatting))

        self.settings.resetTextStyleMenu()
        XCTAssertEqual(self.settings.textStyleMenuItemOrder.last, .clearFormatting)
        XCTAssertFalse(self.settings.isTextStyleMenuItemEnabled(.clearFormatting))
    }

    func testClearFormattingToolbarToggleReorderAndReset() {
        self.settings.setTextStyleToolbarItemEnabled(.clearFormatting, enabled: false)
        XCTAssertFalse(self.settings.isTextStyleToolbarItemEnabled(.clearFormatting))
        XCTAssertFalse(self.settings.enabledTextStyleToolbarItems.contains(.clearFormatting))

        var order = self.settings.textStyleToolbarItemOrder.filter { $0 != .clearFormatting }
        order.insert(.clearFormatting, at: 0)
        self.settings.textStyleToolbarItemOrder = order
        XCTAssertEqual(self.settings.textStyleToolbarItemOrder.first, .clearFormatting)

        self.settings.resetTextStyleToolbarItems()
        XCTAssertEqual(self.settings.textStyleToolbarItemOrder.last, .clearFormatting)
        XCTAssertTrue(self.settings.enabledTextStyleToolbarItems.contains(.clearFormatting))
    }
}
