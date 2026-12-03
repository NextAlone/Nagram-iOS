import Foundation
import NagramSettings
import XCTest

final class BottomBarSettingsTests: XCTestCase {
    private let domain = "NagramBottomBarTests.\(UUID().uuidString)"
    private var defaults: UserDefaults!

    override func setUpWithError() throws {
        self.defaults = try XCTUnwrap(UserDefaults(suiteName: self.domain))
    }

    override func tearDown() {
        self.defaults.removePersistentDomain(forName: self.domain)
    }

    private func storeOldLayout(version: Int = 2, items: [String], hidden: [String], external: String? = "search", visible: Bool = true) {
        var layout: [String: Any] = [
            "version": version,
            "bottomItems": items,
            "hiddenItems": hidden,
            "isBottomBarVisible": visible,
            "searchMode": external == "search" ? "button" : "hidden",
            "widthMode": "full",
            "slotMode": "visibleOnly",
            "buttonWidthFillRatio": 100,
            "alignment": "leftCenter"
        ]
        layout["externalItem"] = external
        for (key, value) in layout {
            self.defaults.set(value, forKey: "nagram.bottomBarLayout." + key)
        }
    }

    private func reload(_ settings: NagramBottomBarSettings) -> NagramBottomBarSettings {
        settings.save(to: self.defaults)
        return NagramBottomBarSettings.load(from: self.defaults)
    }

    func testFreshAndResetLayoutsPlaceNewsAfterChatsWhenAvailable() {
        var settings = NagramBottomBarSettings.load(from: self.defaults)
        XCTAssertEqual(settings.rootNavigationItems(showCallsTab: true, showNewsTab: true), [.calls, .chats, .news, .settings])
        XCTAssertEqual(settings.rootNavigationItems(showCallsTab: false, showNewsTab: true), [.chats, .news, .settings])
        XCTAssertEqual(settings.rootNavigationItems(showCallsTab: false, showNewsTab: false), [.chats, .settings])
        settings.moveToBottom(.news, at: 0)
        settings.reset()
        XCTAssertEqual(self.reload(settings).visibleNavigationItems, [.calls, .chats, .news, .settings])
    }

    func testVersionTwoDefaultNavigationGainsNewsButKeepsExplicitFullWidth() {
        self.storeOldLayout(items: ["calls", "chats", "settings"], hidden: ["contacts"])
        let settings = NagramBottomBarSettings.load(from: self.defaults)
        XCTAssertEqual(settings.visibleNavigationItems, [.calls, .chats, .news, .settings])
        XCTAssertEqual(settings.widthMode, .full)
        XCTAssertEqual(settings.slotMode, .visibleOnly)
        XCTAssertEqual(settings.buttonWidthFillRatio, 100)
        XCTAssertEqual(settings, NagramBottomBarSettings.load(from: self.defaults))
        XCTAssertEqual(self.defaults.integer(forKey: "nagram.bottomBarLayout.version"), 3)
    }

    func testVersionOneDefaultWidthStillMigrates() {
        self.storeOldLayout(version: 1, items: ["calls", "chats", "settings"], hidden: ["contacts"])
        let settings = NagramBottomBarSettings.load(from: self.defaults)
        XCTAssertEqual(settings.visibleNavigationItems, [.calls, .chats, .news, .settings])
        XCTAssertEqual(settings.widthMode, .adaptive)
        XCTAssertEqual(settings.slotMode, .preserveHidden)
        XCTAssertEqual(settings.buttonWidthFillRatio, 0)
    }

    func testVersionOneCustomWidthSurvivesNewsMigration() {
        self.storeOldLayout(version: 1, items: ["calls", "chats", "settings"], hidden: ["contacts"])
        self.defaults.set(68, forKey: "nagram.bottomBarLayout.buttonWidthFillRatio")
        XCTAssertEqual(NagramBottomBarSettings.load(from: self.defaults).buttonWidthFillRatio, 68)
    }

    func testMigrationPreservesCustomOrderAndHiddenNavigation() {
        self.storeOldLayout(items: ["settings", "chats"], hidden: ["contacts", "calls"])
        let settings = NagramBottomBarSettings.load(from: self.defaults)
        XCTAssertEqual(settings.rootNavigationItems(showCallsTab: true, showNewsTab: true), [.settings, .chats])
        XCTAssertTrue(settings.hiddenItems.contains(.news))
        XCTAssertEqual(self.reload(settings), settings)
    }

    func testMigrationRespectsHiddenItemsEvenInStandardOrder() {
        self.storeOldLayout(items: ["chats", "settings"], hidden: ["contacts", "calls"])
        let settings = NagramBottomBarSettings.load(from: self.defaults)
        XCTAssertEqual(settings.rootNavigationItems(showCallsTab: true, showNewsTab: true), [.chats, .settings])
        XCTAssertTrue(settings.hiddenItems.contains(.news))
    }

    func testSearchOnlyAndEmptyVersionTwoBarsCannotReviveNewsOrLoseChatsController() {
        for hasSearch in [true, false] {
            var hidden = ["contacts", "calls", "chats", "settings"]
            if !hasSearch { hidden.append("search") }
            self.defaults.removePersistentDomain(forName: self.domain)
            self.storeOldLayout(items: [], hidden: hidden, external: hasSearch ? "search" : nil)
            let settings = NagramBottomBarSettings.load(from: self.defaults)
            XCTAssertEqual(settings.visibleNavigationItems, [])
            XCTAssertEqual(settings.showsOnlySearchButton, hasSearch)
            XCTAssertEqual(settings.rootNavigationItems(showCallsTab: true, showNewsTab: true), [.chats])
            XCTAssertTrue(settings.hiddenItems.contains(.news))
            XCTAssertEqual(self.reload(settings), settings)
        }
    }

    func testCurrentVersionMarkerWithOlderLayoutKeysCannotReviveNews() {
        self.storeOldLayout(version: 3, items: [], hidden: ["contacts", "calls", "chats", "settings"])
        let settings = NagramBottomBarSettings.load(from: self.defaults)
        XCTAssertTrue(settings.showsOnlySearchButton)
        XCTAssertTrue(settings.hiddenItems.contains(.news))
        XCTAssertEqual(settings.rootNavigationItems(showCallsTab: true, showNewsTab: true), [.chats])
    }

    func testOlderVersionMarkerWithExplicitNewsPositionPreservesIt() {
        self.storeOldLayout(items: ["news", "calls", "chats", "settings"], hidden: ["contacts"])
        let settings = NagramBottomBarSettings.load(from: self.defaults)
        XCTAssertEqual(settings.visibleNavigationItems, [.news, .calls, .chats, .settings])
    }

    func testLayoutReceivedBeforeVersionKeepsExplicitNewsPreference() {
        self.storeOldLayout(items: ["settings", "chats"], hidden: ["contacts", "calls", "news"])
        self.defaults.removeObject(forKey: "nagram.bottomBarLayout.version")
        let settings = NagramBottomBarSettings.load(from: self.defaults)
        XCTAssertEqual(settings.visibleNavigationItems, [.settings, .chats])
        XCTAssertTrue(settings.hiddenItems.contains(.news))
        XCTAssertNil(self.defaults.object(forKey: "nagram.bottomBarLayout.version"))
    }

    func testExplicitlyHiddenBarKeepsShortcutControllersWithoutNews() {
        self.storeOldLayout(items: ["calls", "chats", "settings"], hidden: ["contacts"], visible: false)
        let settings = NagramBottomBarSettings.load(from: self.defaults)
        XCTAssertEqual(settings.visibleNavigationItems, [])
        XCTAssertEqual(settings.rootNavigationItems(showCallsTab: true, showNewsTab: true), [.contacts, .calls, .chats, .settings])
        XCTAssertEqual(settings.rootNavigationItems(showCallsTab: false, showNewsTab: true), [.contacts, .chats, .settings])
        XCTAssertTrue(settings.hiddenItems.contains(.news))
    }

    func testLegacyHideBarPreferenceSurvivesMigrationBeforeALayoutWasStored() {
        self.defaults.set(true, forKey: "nagram.hideTabBar")
        let settings = NagramBottomBarSettings.load(from: self.defaults)
        XCTAssertFalse(settings.isBottomBarVisible)
        XCTAssertTrue(settings.hiddenItems.contains(.news))
        XCTAssertEqual(self.reload(settings), settings)
    }

    func testNewsCanBeHiddenRestoredReorderedAndMovedToExternalSlot() {
        var settings = NagramBottomBarSettings()
        settings.hide(.news)
        XCTAssertFalse(self.reload(settings).isVisible(.news))
        settings.show(.news)
        settings.moveToBottom(.news, at: 0)
        XCTAssertEqual(self.reload(settings).rootNavigationItems(showCallsTab: true, showNewsTab: true), [.news, .calls, .chats, .settings])
        settings.moveToExternal(.news)
        settings = self.reload(settings)
        XCTAssertEqual(settings.externalItem, .news)
        XCTAssertFalse(settings.visibleBottomItems.contains(.news))
        XCTAssertEqual(settings.rootNavigationItems(showCallsTab: false, showNewsTab: true), [.chats, .settings, .news])
        XCTAssertEqual(settings.rootNavigationItems(showCallsTab: false, showNewsTab: false), [.chats, .settings])
        settings.moveToBottom(.news, at: 1)
        XCTAssertEqual(self.reload(settings).visibleNavigationItems, [.calls, .news, .chats, .settings])
    }

    func testEditingLastTwoItemsWithoutNewsEligibilityPreservesNewsPreference() {
        var settings = NagramBottomBarSettings()
        settings.hide(.calls, newsTabAvailable: false)
        XCTAssertEqual(settings.rootNavigationItems(showCallsTab: false, showNewsTab: false), [.chats, .settings])
        settings.hide(.settings, newsTabAvailable: false)
        settings = self.reload(settings)
        XCTAssertEqual(settings.visibleBottomItems, [.news])
        XCTAssertEqual(settings.visibleBottomItems(newsTabAvailable: false), [])
        XCTAssertEqual(settings.visibleBottomItems(newsTabAvailable: true), [.chats, .news])
        XCTAssertEqual(settings.rootNavigationItems(showCallsTab: false, showNewsTab: false), [.chats])
        XCTAssertEqual(settings.rootNavigationItems(showCallsTab: false, showNewsTab: true), [.chats, .news])
        settings.hide(.news, newsTabAvailable: false)
        XCTAssertEqual(self.reload(settings).visibleBottomItems, [.news])
    }

    func testExternalNewsAloneDisplaysChatsWithoutChangingStoredLayout() {
        var settings = NagramBottomBarSettings()
        settings.hide(.calls, newsTabAvailable: false)
        settings.hide(.settings, newsTabAvailable: false)
        settings.moveToExternal(.news)
        XCTAssertEqual(settings.visibleBottomItems(newsTabAvailable: false), [])
        XCTAssertEqual(settings.visibleBottomItems(newsTabAvailable: true), [.chats])
        XCTAssertEqual(settings.rootNavigationItems(showCallsTab: false, showNewsTab: true), [.chats, .news])
        let saved = self.reload(settings)
        XCTAssertEqual(saved.visibleBottomItems, [])
        XCTAssertEqual(saved.externalItem, .news)
        settings.isBottomBarVisible = false
        XCTAssertEqual(settings.visibleBottomItems(newsTabAvailable: true), [])
    }

    func testExternalNavigationCountsOnlyWhenAvailableOnThisAccount() {
        let settings = NagramBottomBarSettings(
            bottomItems: [.news],
            externalItem: .calls,
            hiddenItems: [.contacts, .chats, .settings, .search],
            searchMode: .hidden
        )
        XCTAssertEqual(settings.visibleBottomItems(newsTabAvailable: true, callsTabAvailable: true), [.news])
        XCTAssertEqual(settings.visibleBottomItems(newsTabAvailable: true, callsTabAvailable: false), [.chats, .news])
        XCTAssertEqual(settings.visibleBottomItems(newsTabAvailable: false, callsTabAvailable: false), [])
        XCTAssertEqual(self.reload(settings), settings)
    }

    func testAccountAvailabilityChangesRenderedSearchModeOnly() {
        var settings = NagramBottomBarSettings()
        settings.hide(.calls, newsTabAvailable: false)
        settings.hide(.settings, newsTabAvailable: false)
        settings.setSearchMode(.bar)
        settings = self.reload(settings)
        XCTAssertEqual(settings.visibleBottomItems, [.news])
        XCTAssertEqual(settings.effectiveSearchMode(hasVisibleBottomItems: false), .bar)
        XCTAssertEqual(settings.effectiveSearchMode(hasVisibleBottomItems: true), .button)
        XCTAssertEqual(self.reload(settings).searchMode, .bar)

        for mode: NagramBottomBarSearchMode in [.button, .hidden] {
            settings.setSearchMode(mode)
            XCTAssertEqual(settings.effectiveSearchMode(hasVisibleBottomItems: false), mode)
            XCTAssertEqual(settings.effectiveSearchMode(hasVisibleBottomItems: true), mode)
        }
    }

    func testHidingNavigationAndSearchKeepsNewsHiddenAfterReloadAndRestore() {
        var settings = NagramBottomBarSettings()
        settings.hide(.news)
        settings.hide(.calls)
        settings.hide(.settings)
        XCTAssertTrue(settings.showsOnlySearchButton)
        settings.setSearchMode(.bar)
        XCTAssertEqual(settings.rootNavigationItems(showCallsTab: true, showNewsTab: true), [.chats])
        settings.hide(.search)
        settings = self.reload(settings)
        XCTAssertTrue(settings.visibleNavigationItems.isEmpty)
        XCTAssertFalse(settings.isVisible(.search))
        XCTAssertEqual(settings.rootNavigationItems(showCallsTab: true, showNewsTab: true), [.chats])
        settings.show(.settings)
        XCTAssertEqual(settings.rootNavigationItems(showCallsTab: true, showNewsTab: true), [.settings, .chats])
        XCTAssertFalse(settings.isVisible(.search))
    }

    func testExplicitlyShowingNewsInAnEmptyRowRestoresChatsAlongsideIt() {
        var settings = NagramBottomBarSettings()
        settings.hide(.calls)
        settings.hide(.news)
        settings.hide(.settings)
        settings.show(.news)
        XCTAssertEqual(self.reload(settings).visibleBottomItems, [.news, .chats])
    }
}
