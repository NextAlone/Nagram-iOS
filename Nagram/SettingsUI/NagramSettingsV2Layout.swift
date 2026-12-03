import AccountContext
import NagramSettings
import NagramSettingsSignal
import SettingsModel
import SwiftSignalKit
import TelegramUIPreferences

/// The same visibility choices as the legacy Settings page, including shortcuts to tabs removed from the bottom bar.
public struct NagramSettingsV2Layout: Equatable {
    public let hidePhone: Bool
    private let hiddenItems: Set<NagramSettingsPageItem>
    private let showsCalls: Bool
    private let showsContacts: Bool

    public init(showCallsTab: Bool = false, bottomBar: NagramBottomBarSettings = NagramBottomBarSettings(), hiddenItems: Set<NagramSettingsPageItem> = [], hidePhone: Bool = false) {
        let tabs = bottomBar.isBottomBarVisible ? bottomBar.visibleNavigationItems : []
        self.hidePhone = hidePhone
        self.hiddenItems = hiddenItems
        self.showsCalls = !(showCallsTab && tabs.contains(.calls))
        self.showsContacts = !tabs.contains(.contacts)
    }

    public static func signal(context: AccountContext) -> Signal<Self, NoError> {
        let showCallsTab = context.sharedContext.accountManager.sharedData(keys: [ApplicationSpecificSharedDataKeys.callListSettings])
        |> map { data -> Bool in
            return data.entries[ApplicationSpecificSharedDataKeys.callListSettings]?.get(CallListSettings.self)?.showTab ?? CallListSettings.defaultSettings.showTab
        }
        |> distinctUntilChanged
        return combineLatest(showCallsTab, nagramBottomBarSettingsSignal(), nagramStringSignal("nagram.hiddenSettingsPageItems", defaultValue: ""), nagramBoolSignal("nagram.hidePhoneInSettings", defaultValue: false))
        |> map { showCallsTab, bottomBar, hidden, hidePhone in
            return Self(showCallsTab: showCallsTab, bottomBar: bottomBar, hiddenItems: NagramSettings.settingsPageItems(from: hidden), hidePhone: hidePhone)
        }
        |> distinctUntilChanged
    }

    public func sections(_ facts: SettingsFacts) -> [(section: SettingsSection, rows: [SettingsRow])] {
        var facts = facts
        facts.showsContacts = self.showsContacts
        facts.showsRecentCalls = self.showsCalls
        return settingsSections(facts).compactMap { section, rows in
            let visible = rows.filter { row in
                guard let item = Self.pageItem(row) else { return true }
                return !self.hiddenItems.contains(item)
            }
            return visible.isEmpty ? nil : (section, visible)
        }
    }

    private static func pageItem(_ row: SettingsRow) -> NagramSettingsPageItem? {
        switch row {
        case .setEmojiStatus: return .emojiStatus
        case .profileColor: return .profileColor
        case .photo: return .setAvatar
        case .setUsername: return .setUsername
        case .suggestion: return .suggestions
        case .account: return .accounts
        case .addAccount: return .addAccount
        case .myProfile: return .myProfile
        case .nagram: return nil
        case .wallet: return .wallet
        case .proxy: return .proxy
        case .bot: return .miniApps
        case .savedMessages: return .savedMessages
        case .recentCalls: return .recentCalls
        case .contacts: return .contacts
        case .devices: return .devices
        case .chatFolders: return .chatFolders
        case .notifications: return .notifications
        case .privacy: return .privacy
        case .dataAndStorage: return .dataAndStorage
        case .appearance: return .appearance
        case .powerSaving: return .powerSaving
        case .language: return .language
        case .premium: return .premium
        case .stars: return .stars
        case .ton: return .ton
        case .business: return .business
        case .sendGift: return .sendGift
        case .passport: return .passport
        case .watch: return .appleWatch
        case .askQuestion: return .support
        case .faq: return .faq
        case .features: return .tips
        }
    }
}
