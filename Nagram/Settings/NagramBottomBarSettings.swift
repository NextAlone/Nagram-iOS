import Foundation

public enum NagramBottomBarItemId: String, CaseIterable, Hashable {
    case contacts
    case calls
    case chats
    case news
    case settings
    case search

    public var isNavigationItem: Bool {
        switch self {
        case .contacts, .calls, .chats, .news, .settings:
            return true
        case .search:
            return false
        }
    }
}

public enum NagramBottomBarWidthMode: String {
    case full
    case adaptive
}

public enum NagramBottomBarSlotMode: String {
    case visibleOnly
    case preserveHidden
}

public enum NagramBottomBarAlignment: String {
    case spaceBetween
    case leftCenter
    case center = "overallCenter"

    init?(storedValue: String) {
        switch storedValue {
        case "left":
            self = .spaceBetween
        case "center":
            self = .leftCenter
        default:
            self.init(rawValue: storedValue)
        }
    }
}

public enum NagramBottomBarSearchMode: String {
    case button
    case bar
    case hidden
}

public struct NagramBottomBarSettings: Equatable {
    public static let defaultBottomItems: [NagramBottomBarItemId] = [.contacts, .calls, .chats, .news, .settings]
    public static let minimumVisibleNonSearchBottomItems = 2

    public var isBottomBarVisible: Bool
    public var bottomItems: [NagramBottomBarItemId]
    public var externalItem: NagramBottomBarItemId?
    public var hiddenItems: Set<NagramBottomBarItemId>
    public var topSearchVisible: Bool
    public var showLabels: Bool
    public var widthMode: NagramBottomBarWidthMode
    public var slotMode: NagramBottomBarSlotMode
    public var buttonWidthFillRatio: Int32
    public var alignment: NagramBottomBarAlignment
    public var searchMode: NagramBottomBarSearchMode

    public init(
        isBottomBarVisible: Bool = true,
        bottomItems: [NagramBottomBarItemId] = NagramBottomBarSettings.defaultBottomItems,
        externalItem: NagramBottomBarItemId? = .search,
        // Telegram 13.2 moved Contacts out of the tab bar into Settings: the tab can still be added, but starts hidden.
        hiddenItems: Set<NagramBottomBarItemId> = [.contacts],
        topSearchVisible: Bool = true,
        showLabels: Bool = true,
        // Telegram's own bar hugs its buttons and is centred, so the default is the compact end of the width
        // slider (issue #76); "full" spreads the buttons across the screen.
        widthMode: NagramBottomBarWidthMode = .adaptive,
        slotMode: NagramBottomBarSlotMode = .preserveHidden,
        buttonWidthFillRatio: Int32 = 0,
        alignment: NagramBottomBarAlignment = .leftCenter,
        searchMode: NagramBottomBarSearchMode = .button
    ) {
        self.isBottomBarVisible = isBottomBarVisible
        self.bottomItems = bottomItems
        self.externalItem = externalItem
        self.hiddenItems = hiddenItems
        self.topSearchVisible = topSearchVisible
        self.showLabels = showLabels
        self.widthMode = widthMode
        self.slotMode = slotMode
        self.buttonWidthFillRatio = buttonWidthFillRatio
        self.alignment = alignment
        self.searchMode = searchMode
        self.normalize()
    }

    public var visibleBottomItems: [NagramBottomBarItemId] {
        guard self.isBottomBarVisible else {
            return []
        }
        return self.activeBottomItems
    }

    /// Keep a way back to Chats when News is the account's only available navigation item.
    public func visibleBottomItems(newsTabAvailable: Bool, callsTabAvailable: Bool = true) -> [NagramBottomBarItemId] {
        func available(_ item: NagramBottomBarItemId) -> Bool {
            return (item != .news || newsTabAvailable) && (item != .calls || callsTabAvailable)
        }
        let bottom = self.visibleBottomItems.filter(available)
        if newsTabAvailable && self.visibleNavigationItems.filter(available) == [.news] {
            return [.chats] + bottom
        }
        return bottom
    }

    public var visibleNavigationItems: [NagramBottomBarItemId] {
        guard self.isBottomBarVisible else {
            return []
        }
        var result = self.visibleBottomItems.filter(\.isNavigationItem)
        if let externalItem = self.externalItem, externalItem.isNavigationItem, !self.hiddenItems.contains(externalItem) {
            result.append(externalItem)
        }
        return result
    }

    /// The bar is reduced to the standalone search button: no bottom items and no search bar.
    public var showsOnlySearchButton: Bool {
        return self.isBottomBarVisible && self.activeBottomItems.isEmpty && self.externalItem == .search && self.searchMode == .button
    }

    public func effectiveSearchMode(hasVisibleBottomItems: Bool) -> NagramBottomBarSearchMode {
        return self.searchMode == .bar && hasVisibleBottomItems ? .button : self.searchMode
    }

    public func isVisible(_ item: NagramBottomBarItemId) -> Bool {
        if item == .search {
            return self.searchMode != .hidden && !self.hiddenItems.contains(.search)
        }
        if self.hiddenItems.contains(item) {
            return false
        }
        return self.bottomItems.contains(item) || self.externalItem == item
    }

    public var hiddenOrAvailableItems: [NagramBottomBarItemId] {
        let hiddenItems = NagramBottomBarItemId.allCases.filter { self.hiddenItems.contains($0) }
        let availableItems = NagramBottomBarItemId.allCases.filter { item in
            !self.hiddenItems.contains(item) && !self.isVisible(item)
        }
        return hiddenItems + availableItems
    }

    public func canHide(_ item: NagramBottomBarItemId) -> Bool {
        if item == .search || !self.activeBottomItems.contains(item) {
            return true
        }
        return item != .chats
    }

    public mutating func toggleHidden(_ item: NagramBottomBarItemId) {
        if item == .search {
            if self.hiddenItems.contains(.search) {
                self.hiddenItems.remove(.search)
                self.searchMode = .button
                self.externalItem = .search
            } else {
                self.hiddenItems.insert(.search)
                self.searchMode = .hidden
                if self.externalItem == .search {
                    self.externalItem = nil
                }
            }
            self.bottomItems.removeAll(where: { $0 == .search })
            self.normalize()
            return
        }
        if self.hiddenItems.contains(item) {
            self.show(item)
        } else {
            self.hide(item)
        }
    }

    public mutating func hide(_ item: NagramBottomBarItemId, newsTabAvailable: Bool = true) {
        guard self.canHide(item), item != .news || newsTabAvailable else {
            return
        }
        let availableItems = self.activeBottomItems.filter { $0 != .news || newsTabAvailable }
        if availableItems.contains(item) && availableItems.count <= Self.minimumVisibleNonSearchBottomItems {
            let activeItems = Set(availableItems)
            self.hiddenItems.formUnion(activeItems)
            self.bottomItems.removeAll(where: { activeItems.contains($0) })
            self.normalize()
            return
        }
        if !self.hiddenItems.contains(item) {
            self.hiddenItems.insert(item)
        }
        if item == .search {
            self.searchMode = .hidden
        }
        self.bottomItems.removeAll(where: { $0 == item })
        if self.externalItem == item {
            self.externalItem = nil
        }
        self.normalize()
    }

    public mutating func show(_ item: NagramBottomBarItemId) {
        if item == .search {
            self.hiddenItems.remove(.search)
            if self.searchMode == .hidden {
                self.searchMode = .button
            }
            self.normalize()
            return
        }
        self.hiddenItems.remove(item)
        if self.externalItem != item && !self.bottomItems.contains(item) {
            self.bottomItems.append(item)
        }
        self.normalize(showingNews: item == .news)
    }

    public mutating func setVisible(_ item: NagramBottomBarItemId, visible: Bool) {
        if visible {
            self.show(item)
        } else {
            self.hide(item)
        }
    }

    public mutating func moveBottomItem(from sourceIndex: Int, to targetIndex: Int) {
        guard self.bottomItems.indices.contains(sourceIndex) else {
            return
        }
        let item = self.bottomItems.remove(at: sourceIndex)
        let index = max(0, min(targetIndex, self.bottomItems.count))
        self.bottomItems.insert(item, at: index)
        self.normalize()
    }

    public mutating func moveToExternal(_ item: NagramBottomBarItemId) {
        if item == .search {
            self.hiddenItems.remove(.search)
            self.searchMode = .button
            self.bottomItems.removeAll(where: { $0 == .search })
            self.externalItem = .search
            self.normalize()
            return
        }
        // The search button and an external navigation item occupy the same slot.
        if self.isVisible(.search) {
            self.setSearchMode(.hidden)
        }
        self.hiddenItems.remove(item)
        let replacementIndex = self.bottomItems.firstIndex(of: item) ?? self.bottomItems.count
        self.bottomItems.removeAll(where: { $0 == item })
        if let previous = self.externalItem, previous != item, !self.hiddenItems.contains(previous) {
            let index = max(0, min(replacementIndex, self.bottomItems.count))
            self.bottomItems.insert(previous, at: index)
        }
        self.externalItem = item
        self.normalize()
    }

    public mutating func moveToBottom(_ item: NagramBottomBarItemId, at targetIndex: Int) {
        if item == .search {
            self.hiddenItems.remove(.search)
            self.searchMode = .button
            self.bottomItems.removeAll(where: { $0 == .search })
            self.externalItem = .search
            self.normalize()
            return
        }
        self.hiddenItems.remove(item)
        if self.externalItem == item {
            self.externalItem = nil
        }
        self.bottomItems.removeAll(where: { $0 == item })
        let index = max(0, min(targetIndex, self.bottomItems.count))
        self.bottomItems.insert(item, at: index)
        self.normalize(showingNews: item == .news)
    }

    public mutating func setSearchMode(_ mode: NagramBottomBarSearchMode) {
        self.searchMode = mode
        if mode == .hidden {
            self.hiddenItems.insert(.search)
        } else {
            self.hiddenItems.remove(.search)
        }
        self.normalize()
    }

    public mutating func reset() {
        self = NagramBottomBarSettings()
    }

    private mutating func normalize(showingNews: Bool = false) {
        self.bottomItems.removeAll(where: { $0 == .search })

        if self.searchMode == .hidden || self.hiddenItems.contains(.search) {
            self.searchMode = .hidden
            self.hiddenItems.insert(.search)
            if self.externalItem == .search {
                self.externalItem = nil
            }
        } else {
            if self.searchMode != .bar {
                self.searchMode = .button
            }
            self.hiddenItems.remove(.search)
            if let externalItem = self.externalItem, externalItem != .search, !self.hiddenItems.contains(externalItem), !self.bottomItems.contains(externalItem) {
                self.bottomItems.append(externalItem)
            }
            self.externalItem = self.searchMode == .bar ? nil : .search
        }

        var seen = Set<NagramBottomBarItemId>()
        self.bottomItems = self.bottomItems.compactMap { item in
            guard !seen.contains(item), !self.hiddenItems.contains(item), self.externalItem != item else {
                return nil
            }
            seen.insert(item)
            return item
        }

        if let externalItem = self.externalItem {
            if self.hiddenItems.contains(externalItem) {
                self.externalItem = nil
            } else {
                seen.insert(externalItem)
            }
        }

        self.hiddenItems = self.hiddenItems.filter { NagramBottomBarItemId.allCases.contains($0) }
        for item in self.hiddenItems {
            seen.insert(item)
        }

        for item in NagramBottomBarItemId.allCases where !seen.contains(item) && item != .search {
            self.bottomItems.append(item)
            seen.insert(item)
        }
        // Hiding the last two available items on an account without News can leave only
        // the saved News preference. Keep it for eligible accounts when reloading.
        let needsNavigationGroup = showingNews || self.activeBottomItems.contains { $0 != .news }
        if needsNavigationGroup && !self.activeBottomItems.contains(.chats) {
            self.hiddenItems.remove(.chats)
            if !self.bottomItems.contains(.chats) {
                self.bottomItems.append(.chats)
            }
        }
        if needsNavigationGroup && self.activeBottomItems.count == 1, let restoredItem = Self.defaultBottomItems.first(where: { self.hiddenItems.contains($0) }) {
            self.hiddenItems.remove(restoredItem)
            if !self.bottomItems.contains(restoredItem) {
                self.bottomItems.append(restoredItem)
            }
        }
        self.buttonWidthFillRatio = max(0, min(100, self.buttonWidthFillRatio))
    }

    private var activeBottomItems: [NagramBottomBarItemId] {
        return self.bottomItems.filter { item in
            return item != .search && !self.hiddenItems.contains(item) && self.externalItem != item
        }
    }
}

public extension NagramBottomBarSettings {
    private enum Keys {
        static let marker = "nagram.bottomBarLayout.version"
        static let isBottomBarVisible = "nagram.bottomBarLayout.isBottomBarVisible"
        static let bottomItems = "nagram.bottomBarLayout.bottomItems"
        static let externalItem = "nagram.bottomBarLayout.externalItem"
        static let hiddenItems = "nagram.bottomBarLayout.hiddenItems"
        static let topSearchVisible = "nagram.bottomBarLayout.topSearchVisible"
        static let showLabels = "nagram.bottomBarLayout.showLabels"
        static let widthMode = "nagram.bottomBarLayout.widthMode"
        static let slotMode = "nagram.bottomBarLayout.slotMode"
        static let buttonWidthFillRatio = "nagram.bottomBarLayout.buttonWidthFillRatio"
        static let alignment = "nagram.bottomBarLayout.alignment"
        static let searchMode = "nagram.bottomBarLayout.searchMode"
    }

    private static let currentVersion = 3

    static func load(from defaults: UserDefaults = NagramDemoMode.userDefaults) -> NagramBottomBarSettings {
        guard let version = (defaults.object(forKey: Keys.marker) as? NSNumber)?.intValue else {
            // A layout may arrive from iCloud before its version. Leave the incoming keys intact.
            if [Keys.bottomItems, Keys.hiddenItems, Keys.externalItem].contains(where: { defaults.object(forKey: $0) != nil }) {
                return self.storedSettings(from: defaults)
            }
            let migratedSettings = self.legacySettings(from: defaults)
            migratedSettings.save(to: defaults)
            return migratedSettings
        }
        var settings = self.storedSettings(from: defaults)
        if version < Self.currentVersion {
            // Version 1 wrote this full-width default on every launch. Version 2 users could choose it explicitly.
            if version < 2 && settings.widthMode == .full && settings.slotMode == .visibleOnly && settings.buttonWidthFillRatio >= 100 && settings.alignment == .leftCenter {
                let compact = NagramBottomBarSettings()
                settings.widthMode = compact.widthMode
                settings.slotMode = compact.slotMode
                settings.buttonWidthFillRatio = compact.buttonWidthFillRatio
                settings.alignment = compact.alignment
            }
            settings.save(to: defaults)
        }
        return settings
    }

    private static func storedSettings(from defaults: UserDefaults) -> NagramBottomBarSettings {
        var bottomItems = Self.itemIds(forKey: Keys.bottomItems, defaults: defaults)
        var hiddenItems = Set(Self.itemIds(forKey: Keys.hiddenItems, defaults: defaults))
        let externalItem = defaults.string(forKey: Keys.externalItem).flatMap(NagramBottomBarItemId.init(rawValue:))
        let widthMode = defaults.string(forKey: Keys.widthMode).flatMap(NagramBottomBarWidthMode.init(rawValue:)) ?? .full
        let buttonWidthFillRatio = (defaults.object(forKey: Keys.buttonWidthFillRatio) as? NSNumber)?.int32Value ?? (widthMode == .full ? 100 : 0)
        let searchMode = defaults.string(forKey: Keys.searchMode).flatMap(NagramBottomBarSearchMode.init(rawValue:)) ?? .button
        let isBottomBarVisible = defaults.object(forKey: Keys.isBottomBarVisible) as? Bool ?? true

        // iCloud syncs the version and layout keys independently. Older clients can also
        // write their layout back without News, even when the version key is already 3.
        if !bottomItems.contains(.news) && !hiddenItems.contains(.news) && externalItem != .news {
            let oldOrder = bottomItems.filter { !hiddenItems.contains($0) }
            if isBottomBarVisible, hiddenItems == [.contacts], externalItem == .search, searchMode == .button,
               oldOrder == [.calls, .chats, .settings], let index = bottomItems.firstIndex(of: .chats) {
                bottomItems.insert(.news, at: index + 1)
            } else {
                hiddenItems.insert(.news)
            }
        }

        return NagramBottomBarSettings(
            isBottomBarVisible: isBottomBarVisible,
            bottomItems: bottomItems,
            externalItem: externalItem,
            hiddenItems: hiddenItems,
            topSearchVisible: defaults.object(forKey: Keys.topSearchVisible) as? Bool ?? true,
            showLabels: defaults.object(forKey: Keys.showLabels) as? Bool ?? true,
            widthMode: widthMode,
            slotMode: defaults.string(forKey: Keys.slotMode).flatMap(NagramBottomBarSlotMode.init(rawValue:)) ?? .visibleOnly,
            buttonWidthFillRatio: buttonWidthFillRatio,
            alignment: defaults.string(forKey: Keys.alignment).flatMap(NagramBottomBarAlignment.init(storedValue:)) ?? .leftCenter,
            searchMode: hiddenItems.contains(.search) ? .hidden : searchMode
        )
    }

    func save(to defaults: UserDefaults = NagramDemoMode.userDefaults) {
        var settings = self
        settings.normalize()

        NagramSettingsCloudSync.shared.set(Self.currentVersion, forKey: Keys.marker, defaults: defaults)
        NagramSettingsCloudSync.shared.set(settings.isBottomBarVisible, forKey: Keys.isBottomBarVisible, defaults: defaults)
        NagramSettingsCloudSync.shared.set(settings.bottomItems.map(\.rawValue), forKey: Keys.bottomItems, defaults: defaults)
        if let externalItem = settings.externalItem {
            NagramSettingsCloudSync.shared.set(externalItem.rawValue, forKey: Keys.externalItem, defaults: defaults)
        } else {
            NagramSettingsCloudSync.shared.removeObject(forKey: Keys.externalItem, defaults: defaults)
        }
        NagramSettingsCloudSync.shared.set(NagramBottomBarItemId.allCases.filter { settings.hiddenItems.contains($0) }.map(\.rawValue), forKey: Keys.hiddenItems, defaults: defaults)
        NagramSettingsCloudSync.shared.set(settings.topSearchVisible, forKey: Keys.topSearchVisible, defaults: defaults)
        NagramSettingsCloudSync.shared.set(settings.showLabels, forKey: Keys.showLabels, defaults: defaults)
        NagramSettingsCloudSync.shared.set(settings.widthMode.rawValue, forKey: Keys.widthMode, defaults: defaults)
        NagramSettingsCloudSync.shared.set(settings.slotMode.rawValue, forKey: Keys.slotMode, defaults: defaults)
        NagramSettingsCloudSync.shared.set(settings.buttonWidthFillRatio, forKey: Keys.buttonWidthFillRatio, defaults: defaults)
        NagramSettingsCloudSync.shared.set(settings.alignment.rawValue, forKey: Keys.alignment, defaults: defaults)
        NagramSettingsCloudSync.shared.set(settings.searchMode.rawValue, forKey: Keys.searchMode, defaults: defaults)

        NagramSettingsCloudSync.shared.set(!settings.isBottomBarVisible, forKey: "nagram.hideTabBar", defaults: defaults)
        NagramSettingsCloudSync.shared.set(!settings.isVisible(.contacts), forKey: "nagram.hideTabBarContacts", defaults: defaults)
        NagramSettingsCloudSync.shared.set(!settings.isVisible(.chats), forKey: "nagram.hideTabBarChats", defaults: defaults)
        NagramSettingsCloudSync.shared.set(!settings.isVisible(.settings), forKey: "nagram.hideTabBarSettings", defaults: defaults)
        NagramSettingsCloudSync.shared.set(!settings.topSearchVisible, forKey: "nagram.showTabBarSearch", defaults: defaults)
        NagramSettingsCloudSync.shared.set(settings.buttonWidthFillRatio >= 100, forKey: "nagram.wideTabBar", defaults: defaults)
    }

    private static func itemIds(forKey key: String, defaults: UserDefaults) -> [NagramBottomBarItemId] {
        guard let values = defaults.object(forKey: key) as? [Any] else {
            return []
        }
        return values.compactMap { value -> NagramBottomBarItemId? in
            if let value = value as? String {
                return NagramBottomBarItemId(rawValue: value)
            }
            if let value = value as? NSString {
                return NagramBottomBarItemId(rawValue: value as String)
            }
            return nil
        }
    }

    private static func legacySettings(from defaults: UserDefaults) -> NagramBottomBarSettings {
        let hideAll = defaults.object(forKey: "nagram.hideTabBar") as? Bool ?? false
        let hideContacts = defaults.object(forKey: "nagram.hideTabBarContacts") as? Bool ?? true
        let hideChats = defaults.object(forKey: "nagram.hideTabBarChats") as? Bool ?? false
        let hideSettings = defaults.object(forKey: "nagram.hideTabBarSettings") as? Bool ?? false
        let hideTopSearch = defaults.object(forKey: "nagram.showTabBarSearch") as? Bool ?? false
        let wideTabBar = defaults.object(forKey: "nagram.wideTabBar") as? Bool ?? false

        var hiddenItems = Set<NagramBottomBarItemId>()
        if hideContacts {
            hiddenItems.insert(.contacts)
        }
        if hideChats {
            hiddenItems.insert(.chats)
        }
        if hideSettings {
            hiddenItems.insert(.settings)
        }
        if hideAll || !hideContacts || hideChats || hideSettings {
            hiddenItems.insert(.news)
        }

        return NagramBottomBarSettings(
            isBottomBarVisible: !hideAll,
            bottomItems: Self.defaultBottomItems,
            externalItem: .search,
            hiddenItems: hiddenItems,
            topSearchVisible: !hideTopSearch,
            showLabels: true,
            widthMode: wideTabBar ? .full : .adaptive,
            slotMode: wideTabBar ? .visibleOnly : .preserveHidden,
            buttonWidthFillRatio: wideTabBar ? 100 : 0,
            alignment: wideTabBar ? .leftCenter : .spaceBetween,
            searchMode: .button
        )
    }
}

public extension NagramBottomBarSettings {
    func rootNavigationItems(showCallsTab: Bool, showNewsTab: Bool) -> [NagramBottomBarItemId] {
        // The hidden bar keeps these controllers available for shortcuts and the chat list's Settings button.
        var items: [NagramBottomBarItemId] = self.isBottomBarVisible ? self.visibleNavigationItems : [.contacts, .calls, .chats, .settings]
        items.removeAll { item in
            return (item == .calls && !showCallsTab) || (item == .news && !showNewsTab)
        }
        if !items.contains(.chats) {
            items.insert(.chats, at: 0)
        }
        return items
    }
}
