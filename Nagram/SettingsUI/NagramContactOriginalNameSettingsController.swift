import AccountContext
import Display
import Foundation
import ItemListUI
import NagramSettings
import NagramStrings
import SwiftSignalKit
import TelegramPresentationData

private final class NagramContactOriginalNameSettingsArguments {
    let updateShow: (Bool) -> Void
    let updateAutoFetch: (Bool) -> Void
    let updateAllowBot: (Bool) -> Void
    let updateBotUsername: (String) -> Void
    let updateDeleteBotMessages: (Bool) -> Void

    init(
        updateShow: @escaping (Bool) -> Void,
        updateAutoFetch: @escaping (Bool) -> Void,
        updateAllowBot: @escaping (Bool) -> Void,
        updateBotUsername: @escaping (String) -> Void,
        updateDeleteBotMessages: @escaping (Bool) -> Void
    ) {
        self.updateShow = updateShow
        self.updateAutoFetch = updateAutoFetch
        self.updateAllowBot = updateAllowBot
        self.updateBotUsername = updateBotUsername
        self.updateDeleteBotMessages = updateDeleteBotMessages
    }
}

private enum NagramContactOriginalNameSettingsSection: Int32 {
    case general = 0
    case bot = 1
}

private enum NagramContactOriginalNameSettingsEntry: ItemListNodeEntry {
    case generalHeader(String)
    case showToggle(String, Bool)
    case autoFetchToggle(String, Bool)
    case autoFetchFooter(String)
    case botHeader(String)
    case allowBotToggle(String, Bool)
    case botUsernameInput(String, String, String)
    case deleteBotMessagesToggle(String, Bool)
    case allowBotFooter(String)

    var section: ItemListSectionId {
        switch self {
        case .generalHeader, .showToggle, .autoFetchToggle, .autoFetchFooter:
            return NagramContactOriginalNameSettingsSection.general.rawValue
        case .botHeader, .allowBotToggle, .botUsernameInput, .deleteBotMessagesToggle, .allowBotFooter:
            return NagramContactOriginalNameSettingsSection.bot.rawValue
        }
    }

    var stableId: Int32 {
        switch self {
        case .generalHeader: return 0
        case .showToggle: return 1
        case .autoFetchToggle: return 2
        case .autoFetchFooter: return 3
        case .botHeader: return 4
        case .allowBotToggle: return 5
        case .botUsernameInput: return 6
        case .deleteBotMessagesToggle: return 7
        case .allowBotFooter: return 8
        }
    }

    static func ==(lhs: NagramContactOriginalNameSettingsEntry, rhs: NagramContactOriginalNameSettingsEntry) -> Bool {
        switch (lhs, rhs) {
        case let (.generalHeader(l), .generalHeader(r)): return l == r
        case let (.showToggle(lt, lv), .showToggle(rt, rv)): return lt == rt && lv == rv
        case let (.autoFetchToggle(lt, lv), .autoFetchToggle(rt, rv)): return lt == rt && lv == rv
        case let (.autoFetchFooter(l), .autoFetchFooter(r)): return l == r
        case let (.botHeader(l), .botHeader(r)): return l == r
        case let (.allowBotToggle(lt, lv), .allowBotToggle(rt, rv)): return lt == rt && lv == rv
        case let (.botUsernameInput(lt, lv, lp), .botUsernameInput(rt, rv, rp)): return lt == rt && lv == rv && lp == rp
        case let (.deleteBotMessagesToggle(lt, lv), .deleteBotMessagesToggle(rt, rv)): return lt == rt && lv == rv
        case let (.allowBotFooter(l), .allowBotFooter(r)): return l == r
        default: return false
        }
    }

    static func <(lhs: NagramContactOriginalNameSettingsEntry, rhs: NagramContactOriginalNameSettingsEntry) -> Bool {
        return lhs.stableId < rhs.stableId
    }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let arguments = arguments as! NagramContactOriginalNameSettingsArguments
        switch self {
        case let .generalHeader(text):
            return ItemListSectionHeaderItem(presentationData: presentationData, text: text, sectionId: self.section)
        case let .showToggle(title, value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: title, value: value, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateShow(value)
            })
        case let .autoFetchToggle(title, value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: title, value: value, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateAutoFetch(value)
            })
        case let .autoFetchFooter(text):
            return ItemListTextItem(presentationData: presentationData, text: .plain(text), sectionId: self.section)
        case let .botHeader(text):
            return ItemListSectionHeaderItem(presentationData: presentationData, text: text, sectionId: self.section)
        case let .allowBotToggle(title, value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: title, value: value, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateAllowBot(value)
            })
        case let .botUsernameInput(title, text, placeholder):
            return ItemListSingleLineInputItem(
                presentationData: presentationData,
                systemStyle: .glass,
                title: NSAttributedString(string: title, textColor: presentationData.theme.list.itemPrimaryTextColor),
                text: text,
                placeholder: placeholder,
                type: .regular(capitalization: false, autocorrection: false),
                clearType: .onFocus,
                sectionId: self.section,
                textUpdated: { value in
                    arguments.updateBotUsername(value)
                },
                action: {}
            )
        case let .deleteBotMessagesToggle(title, value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: title, value: value, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateDeleteBotMessages(value)
            })
        case let .allowBotFooter(text):
            return ItemListTextItem(presentationData: presentationData, text: .plain(text), sectionId: self.section)
        }
    }
}

public func nagramContactOriginalNameSettingsController(context: AccountContext) -> ViewController {
    let updatePromise = ValuePromise<Int32>(0, ignoreRepeated: false)
    var updateValue: Int32 = 0
    let bump: () -> Void = {
        updateValue += 1
        updatePromise.set(updateValue)
    }

    let arguments = NagramContactOriginalNameSettingsArguments(
        updateShow: { value in
            NagramSettings.shared.showContactOriginalName = value
            bump()
        },
        updateAutoFetch: { value in
            NagramSettings.shared.autoFetchContactOriginalName = value
            bump()
        },
        updateAllowBot: { value in
            NagramSettings.shared.allowBotContactOriginalName = value
            bump()
        },
        updateBotUsername: { value in
            let normalized = NagramContactOriginalNameService.normalizeBotUsername(value)
            NagramSettings.shared.contactOriginalNameBot = normalized.isEmpty ? "MissRose_bot" : normalized
        },
        updateDeleteBotMessages: { value in
            NagramSettings.shared.deleteBotContactOriginalNameMessages = value
            bump()
        }
    )

    let signal = combineLatest(queue: .mainQueue(),
        context.sharedContext.presentationData,
        updatePromise.get()
    )
    |> map { presentationData, _ -> (ItemListControllerState, (ItemListNodeState, Any)) in
        let lang = presentationData.strings.baseLanguageCode
        let settings = NagramSettings.shared
        var entries: [NagramContactOriginalNameSettingsEntry] = []

        entries.append(.generalHeader(ngI18n("Nagram.ContactOriginalName.Section.General", lang)))
        entries.append(.showToggle(ngI18n("Nagram.ContactOriginalName.Show", lang), settings.showContactOriginalName))
        if settings.showContactOriginalName {
            entries.append(.autoFetchToggle(ngI18n("Nagram.ContactOriginalName.AutoFetch", lang), settings.autoFetchContactOriginalName))
            entries.append(.autoFetchFooter(ngI18n("Nagram.ContactOriginalName.AutoFetch.Footer", lang)))

            entries.append(.botHeader(ngI18n("Nagram.ContactOriginalName.Section.Bot", lang)))
            entries.append(.allowBotToggle(ngI18n("Nagram.ContactOriginalName.AllowBot", lang), settings.allowBotContactOriginalName))
            if settings.allowBotContactOriginalName {
                entries.append(.botUsernameInput(
                    ngI18n("Nagram.ContactOriginalName.BotUsername", lang),
                    settings.contactOriginalNameBot,
                    "MissRose_bot"
                ))
                entries.append(.deleteBotMessagesToggle(
                    ngI18n("Nagram.ContactOriginalName.DeleteBotMessages", lang),
                    settings.deleteBotContactOriginalNameMessages
                ))
            }
            entries.append(.allowBotFooter(ngI18n("Nagram.ContactOriginalName.AllowBot.Footer", lang)))
        }

        let controllerState = ItemListControllerState(
            presentationData: ItemListPresentationData(presentationData),
            title: .text(ngI18n("Nagram.ContactOriginalName.Settings", lang)),
            leftNavigationButton: nil,
            rightNavigationButton: nil,
            backNavigationButton: ItemListBackButton(title: presentationData.strings.Common_Back)
        )
        let listState = ItemListNodeState(
            presentationData: ItemListPresentationData(presentationData),
            entries: entries,
            style: .blocks,
            animateChanges: false
        )
        return (controllerState, (listState, arguments))
    }

    let controller = ItemListController(context: context, state: signal)
    controller.navigationPresentation = .default
    return controller
}
