import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramUIPreferences
import AccountContext
import PeerInfoData
import ContextUI
import SettingsModel
import NagramSettings
import NagramSettingsSignal

// MARK: NAGRAM — the fork's Settings rows on Settings v2: the Nagram entry, the rows the user hid
// (`hiddenSettingsPageItems`), Recent Calls and Contacts following the bottom bar's tabs. Legacy:
// `PeerInfoSettingsItems.swift` (`settingsItems`, `nagramSettingsPageItem`).

/// What the fork's settings change in the Settings rows, read when the rows are built.
struct SettingsNagramRows: Equatable {
    /// Recent Calls: off while the Calls tab is in the bottom bar.
    var showsRecentCalls: Bool
    /// The Contacts tab is not in the bottom bar.
    var contactsTabHidden: Bool
    var hiddenItems: Set<NagramSettingsPageItem>

    /// `showCallsTab` is the call list's `showTab`, `hiddenItemsValue` the stored `nagram.hiddenSettingsPageItems`.
    init(showCallsTab: Bool, bottomBarSettings: NagramBottomBarSettings, hiddenItemsValue: String) {
        let visibleTabs = bottomBarSettings.isBottomBarVisible ? bottomBarSettings.visibleNavigationItems : []
        self.showsRecentCalls = !(showCallsTab && visibleTabs.contains(.calls))
        self.contactsTabHidden = !visibleTabs.contains(.contacts)
        self.hiddenItems = NagramSettings.settingsPageItems(from: hiddenItemsValue)
    }

    /// The settings as they are now, before the signal's first value (the page has no rows yet).
    static func initial() -> SettingsNagramRows {
        return SettingsNagramRows(showCallsTab: CallListSettings.defaultSettings.showTab, bottomBarSettings: NagramSettings.shared.bottomBarSettings, hiddenItemsValue: NagramSettings.shared.hiddenSettingsPageItemsValue)
    }

    /// The item of "customise the settings page" a row belongs to; the Nagram entry never hides.
    static func pageItem(_ row: SettingsRow) -> NagramSettingsPageItem? {
        switch row {
        case .setEmojiStatus:
            return .emojiStatus
        case .profileColor:
            return .profileColor
        case .photo:
            return .setAvatar
        case .setUsername:
            return .setUsername
        case .suggestion:
            return .suggestions
        case .account:
            return .accounts
        case .addAccount:
            return .addAccount
        case .myProfile:
            return .myProfile
        case .nagram:
            return nil
        case .wallet:
            return .wallet
        case .proxy:
            return .proxy
        case .bot:
            return .miniApps
        case .savedMessages:
            return .savedMessages
        case .recentCalls:
            return .recentCalls
        case .contacts:
            return .contacts
        case .devices:
            return .devices
        case .chatFolders:
            return .chatFolders
        case .notifications:
            return .notifications
        case .privacy:
            return .privacy
        case .dataAndStorage:
            return .dataAndStorage
        case .appearance:
            return .appearance
        case .powerSaving:
            return .powerSaving
        case .language:
            return .language
        case .premium:
            return .premium
        case .stars:
            return .stars
        case .ton:
            return .ton
        case .business:
            return .business
        case .sendGift:
            return .sendGift
        case .passport:
            return .passport
        case .watch:
            return .appleWatch
        case .askQuestion:
            return .support
        case .faq:
            return .faq
        case .features:
            return .tips
        }
    }

    /// The sections without the rows the user hid; a section left empty goes.
    func filtered(_ sections: [(section: SettingsSection, rows: [SettingsRow])]) -> [(section: SettingsSection, rows: [SettingsRow])] {
        if self.hiddenItems.isEmpty {
            return sections
        }
        var result: [(section: SettingsSection, rows: [SettingsRow])] = []
        for (section, rows) in sections {
            let shownRows = rows.filter { row in
                guard let pageItem = SettingsNagramRows.pageItem(row) else {
                    return true
                }
                return !self.hiddenItems.contains(pageItem)
            }
            if !shownRows.isEmpty {
                result.append((section, shownRows))
            }
        }
        return result
    }
}

/// The Settings list as the fork shows it: upstream's rows (`settingsSections(settingsFacts(...))`) with the fork's
/// facts, less the hidden rows. The screen's rows key and the page's cards both come from it.
func settingsNagramSections(data: PeerInfoScreenData, context: AccountContext, nagram: SettingsNagramRows) -> [(section: SettingsSection, rows: [SettingsRow])] {
    var facts = settingsFacts(data: data, context: context)
    facts.showsNagram = true
    facts.showsRecentCalls = nagram.showsRecentCalls
    facts.contactsTabHidden = nagram.contactsTabHidden
    return nagram.filtered(settingsSections(facts))
}

/// The call list's `showTab` and every change of the fork's settings the rows read (the bottom bar, the hidden rows):
/// the screen rebuilds its rows on each value.
func settingsNagramRowsSignal(context: AccountContext) -> Signal<SettingsNagramRows, NoError> {
    let showCallsTab = context.sharedContext.accountManager.sharedData(keys: [ApplicationSpecificSharedDataKeys.callListSettings])
    |> map { sharedData -> Bool in
        return sharedData.entries[ApplicationSpecificSharedDataKeys.callListSettings]?.get(CallListSettings.self)?.showTab ?? CallListSettings.defaultSettings.showTab
    }
    |> distinctUntilChanged
    return combineLatest(
        queue: Queue.mainQueue(),
        showCallsTab,
        nagramBottomBarSettingsSignal(),
        nagramStringSignal("nagram.hiddenSettingsPageItems", defaultValue: "")
    )
    |> map { showCallsTab, bottomBarSettings, hiddenItemsValue -> SettingsNagramRows in
        // From the signals' own values: a `@NagramDefault` read here could run inside that setting's write (the
        // defaults' change notification is delivered synchronously), which traps on overlapping access.
        return SettingsNagramRows(showCallsTab: showCallsTab, bottomBarSettings: bottomBarSettings, hiddenItemsValue: hiddenItemsValue)
    }
    |> distinctUntilChanged
}

/// The account switcher's source when it opens from a view outside the tab bar (the chat list's header button while
/// the tab bar or the Settings tab is hidden): the menu below the view. Legacy:
/// `SettingsHeaderContextReferenceContentSource`.
final class SettingsAccountSwitcherViewReferenceContentSource: ContextReferenceContentSource {
    let keepInPlace: Bool = true

    private let sourceView: UIView

    init(sourceView: UIView) {
        self.sourceView = sourceView
    }

    func transitionInfo() -> ContextControllerReferenceViewInfo? {
        return ContextControllerReferenceViewInfo(
            referenceView: self.sourceView,
            contentAreaInScreenSpace: mainWindowScreenBounds,
            actionsPosition: .bottom
        )
    }
}
