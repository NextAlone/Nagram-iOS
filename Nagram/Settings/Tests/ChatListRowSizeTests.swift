import Foundation
@testable import NagramSettings
import XCTest

final class ChatListRowSizeTests: XCTestCase {
    private let defaults = NagramDemoMode.userDefaults
    private let settings = NagramSettings.shared
    private let keys = [NagramSettings.chatListRowSizeKey, NagramSettings.legacyChatListCompactKey, NagramSettings.chatListMessagePreviewStyleKey, "nagram.chatListLines"]
    private var savedValues: [String: Any] = [:]

    override func setUp() {
        for key in self.keys {
            self.savedValues[key] = self.defaults.object(forKey: key)
            self.defaults.removeObject(forKey: key)
        }
    }

    override func tearDown() {
        for key in self.keys {
            self.defaults.set(self.savedValues[key], forKey: key)
        }
    }

    func testReadsLegacyCompactUntilSizeIsSelected() {
        XCTAssertEqual(self.settings.chatListRowSize, .standard)
        self.defaults.set(true, forKey: NagramSettings.legacyChatListCompactKey)
        XCTAssertEqual(self.settings.chatListRowSize, .compact)
        XCTAssertNil(self.defaults.object(forKey: NagramSettings.chatListRowSizeKey))

        for size in NagramChatListRowSize.allCases {
            self.settings.chatListRowSize = size
            XCTAssertEqual(self.defaults.string(forKey: NagramSettings.chatListRowSizeKey), size.rawValue)
            XCTAssertEqual(self.settings.chatListRowSize, size)
        }
        XCTAssertTrue(NagramSettingsSyncKeys.shouldSync(localKey: NagramSettings.legacyChatListCompactKey))
        XCTAssertTrue(NagramSettingsSyncKeys.shouldSync(localKey: NagramSettings.chatListRowSizeKey))
    }

    func testIntermediateSizesEvenlyDivideTheOriginalRange() {
        XCTAssertEqual(NagramChatListRowSize.allCases.map { $0.interpolate(from: 72, to: 48) }, [48, 56, 64, 72])
    }

    func testSmallerSizesPreserveSelectedPreviewStyle() {
        self.settings.chatListMessagePreviewStyle = "three"
        for size in [NagramChatListRowSize.compact, .small] {
            self.settings.chatListRowSize = size
            XCTAssertEqual(self.settings.chatListMessagePreviewStyleMode, .two)
            XCTAssertEqual(self.settings.chatListMessagePreviewStyle, "three")
        }
        self.settings.chatListRowSize = .standard
        XCTAssertEqual(self.settings.chatListMessagePreviewStyleMode, .three)
        self.settings.chatListMessagePreviewStyle = "two"
        XCTAssertEqual(self.settings.chatListMessagePreviewStyleMode, .two)
    }

    func testMediumDefaultsToTwoAndSharesExplicitChoicesWithStandard() {
        self.settings.chatListRowSize = .medium
        XCTAssertEqual(self.settings.chatListMessagePreviewStyleMode, .two)
        self.settings.chatListRowSize = .standard
        XCTAssertEqual(self.settings.chatListMessagePreviewStyleMode, .three)
        XCTAssertNil(self.defaults.object(forKey: NagramSettings.chatListMessagePreviewStyleKey))

        self.settings.chatListRowSize = .medium
        self.settings.chatListMessagePreviewStyle = "three"
        XCTAssertEqual(self.settings.chatListMessagePreviewStyleMode, .three)
        self.settings.chatListRowSize = .compact
        XCTAssertEqual(self.settings.chatListMessagePreviewStyleMode, .two)
        self.settings.chatListRowSize = .standard
        XCTAssertEqual(self.settings.chatListMessagePreviewStyleMode, .three)
        self.settings.chatListMessagePreviewStyle = "two"
        self.settings.chatListRowSize = .medium
        XCTAssertEqual(self.settings.chatListMessagePreviewStyleMode, .two)
    }

    func testKeepsLegacyPreviewInMediumAndStandard() {
        self.defaults.set("three", forKey: "nagram.chatListLines")
        self.settings.chatListRowSize = .medium
        XCTAssertEqual(self.settings.chatListMessagePreviewStyleMode, .three)
        self.settings.chatListRowSize = .compact
        XCTAssertEqual(self.settings.chatListMessagePreviewStyleMode, .two)
        self.defaults.set("two", forKey: "nagram.chatListLines")
        self.settings.chatListRowSize = .standard
        XCTAssertEqual(self.settings.chatListMessagePreviewStyleMode, .two)
        XCTAssertNil(self.defaults.object(forKey: NagramSettings.chatListMessagePreviewStyleKey))
    }
}
