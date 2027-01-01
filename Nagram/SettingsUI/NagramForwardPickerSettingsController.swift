import AccountContext
import Display
import ItemListUI
import NagramSettings
import NagramStrings
import SwiftSignalKit
import TelegramPresentationData

private enum NagramForwardPickerSettingsSection: Int32 {
    case defaultStyle
    case scenes
    case display
}

private enum NagramForwardPickerSettingsEntryStableId: Hashable {
    case defaultHeader
    case defaultStyle
    case scenesHeader
    case scene(NagramForwardPickerScene)
    case scenesFooter
    case displayHeader
    case showFolders
    case showContacts
    case showExternalShare
    case directSendOnSingleTap
    case hideSenderNamesByDefault
    case displayFooter
}

private final class NagramForwardPickerSettingsArguments {
    let pickDefaultStyle: () -> Void
    let pickSceneStyle: (NagramForwardPickerScene) -> Void
    let toggleShowFolders: (Bool) -> Void
    let toggleShowContacts: (Bool) -> Void
    let toggleShowExternalShare: (Bool) -> Void
    let toggleDirectSendOnSingleTap: (Bool) -> Void
    let toggleHideSenderNamesByDefault: (Bool) -> Void

    init(
        pickDefaultStyle: @escaping () -> Void,
        pickSceneStyle: @escaping (NagramForwardPickerScene) -> Void,
        toggleShowFolders: @escaping (Bool) -> Void,
        toggleShowContacts: @escaping (Bool) -> Void,
        toggleShowExternalShare: @escaping (Bool) -> Void,
        toggleDirectSendOnSingleTap: @escaping (Bool) -> Void,
        toggleHideSenderNamesByDefault: @escaping (Bool) -> Void
    ) {
        self.pickDefaultStyle = pickDefaultStyle
        self.pickSceneStyle = pickSceneStyle
        self.toggleShowFolders = toggleShowFolders
        self.toggleShowContacts = toggleShowContacts
        self.toggleShowExternalShare = toggleShowExternalShare
        self.toggleDirectSendOnSingleTap = toggleDirectSendOnSingleTap
        self.toggleHideSenderNamesByDefault = toggleHideSenderNamesByDefault
    }
}

private enum NagramForwardPickerSettingsEntry: ItemListNodeEntry {
    case defaultHeader(String)
    case defaultStyle(String, String)
    case scenesHeader(String)
    case scene(NagramForwardPickerScene, String, String)
    case scenesFooter(String)
    case displayHeader(String)
    case showFolders(String, Bool)
    case showContacts(String, Bool)
    case showExternalShare(String, Bool)
    case directSendOnSingleTap(String, Bool)
    case hideSenderNamesByDefault(String, Bool)
    case displayFooter(String)

    var section: ItemListSectionId {
        switch self {
        case .defaultHeader, .defaultStyle:
            return NagramForwardPickerSettingsSection.defaultStyle.rawValue
        case .scenesHeader, .scene, .scenesFooter:
            return NagramForwardPickerSettingsSection.scenes.rawValue
        case .displayHeader, .showFolders, .showContacts, .showExternalShare, .directSendOnSingleTap, .hideSenderNamesByDefault, .displayFooter:
            return NagramForwardPickerSettingsSection.display.rawValue
        }
    }

    var stableId: NagramForwardPickerSettingsEntryStableId {
        switch self {
        case .defaultHeader:
            return .defaultHeader
        case .defaultStyle:
            return .defaultStyle
        case .scenesHeader:
            return .scenesHeader
        case let .scene(scene, _, _):
            return .scene(scene)
        case .scenesFooter:
            return .scenesFooter
        case .displayHeader:
            return .displayHeader
        case .showFolders:
            return .showFolders
        case .showContacts:
            return .showContacts
        case .showExternalShare:
            return .showExternalShare
        case .directSendOnSingleTap:
            return .directSendOnSingleTap
        case .hideSenderNamesByDefault:
            return .hideSenderNamesByDefault
        case .displayFooter:
            return .displayFooter
        }
    }

    private var sortIndex: Int {
        switch self {
        case .defaultHeader:
            return 0
        case .defaultStyle:
            return 1
        case .scenesHeader:
            return 10
        case let .scene(scene, _, _):
            return 11 + (NagramForwardPickerScene.allCases.firstIndex(of: scene) ?? 0)
        case .scenesFooter:
            return 20
        case .displayHeader:
            return 30
        case .showFolders:
            return 31
        case .showContacts:
            return 32
        case .showExternalShare:
            return 33
        case .directSendOnSingleTap:
            return 34
        case .hideSenderNamesByDefault:
            return 35
        case .displayFooter:
            return 40
        }
    }

    static func <(lhs: NagramForwardPickerSettingsEntry, rhs: NagramForwardPickerSettingsEntry) -> Bool {
        return lhs.sortIndex < rhs.sortIndex
    }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let arguments = arguments as! NagramForwardPickerSettingsArguments
        switch self {
        case let .defaultHeader(text), let .scenesHeader(text), let .displayHeader(text):
            return ItemListSectionHeaderItem(presentationData: presentationData, text: text, sectionId: self.section)
        case let .defaultStyle(title, value):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: title, label: value, sectionId: self.section, style: .blocks, action: {
                arguments.pickDefaultStyle()
            })
        case let .scene(scene, title, value):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: title, label: value, sectionId: self.section, style: .blocks, action: {
                arguments.pickSceneStyle(scene)
            })
        case let .scenesFooter(text), let .displayFooter(text):
            return ItemListTextItem(presentationData: presentationData, text: .plain(text), sectionId: self.section)
        case let .showFolders(title, value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: title, value: value, sectionId: self.section, style: .blocks, updated: { value in
                arguments.toggleShowFolders(value)
            })
        case let .showContacts(title, value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: title, value: value, sectionId: self.section, style: .blocks, updated: { value in
                arguments.toggleShowContacts(value)
            })
        case let .showExternalShare(title, value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: title, value: value, sectionId: self.section, style: .blocks, updated: { value in
                arguments.toggleShowExternalShare(value)
            })
        case let .directSendOnSingleTap(title, value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: title, value: value, sectionId: self.section, style: .blocks, updated: { value in
                arguments.toggleDirectSendOnSingleTap(value)
            })
        case let .hideSenderNamesByDefault(title, value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: title, value: value, sectionId: self.section, style: .blocks, updated: { value in
                arguments.toggleHideSenderNamesByDefault(value)
            })
        }
    }
}

public func nagramForwardPickerSettingsController(context: AccountContext) -> ViewController {
    let updatePromise = ValuePromise<Int32>(0, ignoreRepeated: false)
    var updateValue: Int32 = 0
    let bump: () -> Void = {
        updateValue += 1
        updatePromise.set(updateValue)
    }

    var presentControllerImpl: ((ViewController) -> Void)?

    let presentChoiceSheet: (String, [String], String, @escaping (String) -> Void) -> Void = { title, options, current, select in
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        let lang = presentationData.strings.baseLanguageCode
        let actionSheet = ActionSheetController(presentationData: presentationData)
        var items: [ActionSheetItem] = [
            ActionSheetTextItem(title: title)
        ]
        for option in options {
            let optionTitle = ngI18n("Nagram.ForwardPickerSettings.Style.\(option)", lang)
            let label = option == current ? "✓ \(optionTitle)" : optionTitle
            items.append(ActionSheetButtonItem(title: label, color: .accent, action: { [weak actionSheet] in
                actionSheet?.dismissAnimated()
                select(option)
                bump()
            }))
        }
        actionSheet.setItemGroups([
            ActionSheetItemGroup(items: items),
            ActionSheetItemGroup(items: [
                ActionSheetButtonItem(title: presentationData.strings.Common_Cancel, color: .accent, font: .bold, action: { [weak actionSheet] in
                    actionSheet?.dismissAnimated()
                })
            ])
        ])
        presentControllerImpl?(actionSheet)
    }

    let arguments = NagramForwardPickerSettingsArguments(
        pickDefaultStyle: {
            let lang = context.sharedContext.currentPresentationData.with { $0 }.strings.baseLanguageCode
            presentChoiceSheet(
                ngI18n("Nagram.ForwardPickerSettings.DefaultStyle", lang),
                NagramForwardPickerStyle.allCases.map { $0.rawValue },
                NagramSettings.shared.forwardPickerDefaultStyleValue.rawValue,
                { NagramSettings.shared.forwardPickerDefaultStyle = $0 }
            )
        },
        pickSceneStyle: { scene in
            let lang = context.sharedContext.currentPresentationData.with { $0 }.strings.baseLanguageCode
            let options = [
                NagramForwardPickerPreference.inheritDefault,
                NagramForwardPickerStyle.gridSheet.rawValue,
                NagramForwardPickerStyle.listModal.rawValue
            ]
            presentChoiceSheet(
                ngI18n("Nagram.ForwardPickerSettings.Scene.\(scene.rawValue)", lang),
                options,
                NagramSettings.shared.forwardPickerSceneStyleRawValue(for: scene),
                { NagramSettings.shared.setForwardPickerSceneStyleRawValue($0, for: scene) }
            )
        },
        toggleShowFolders: { value in
            NagramSettings.shared.showFoldersInShareSheet = value
            bump()
        },
        toggleShowContacts: { value in
            NagramSettings.shared.forwardPickerShowContacts = value
            bump()
        },
        toggleShowExternalShare: { value in
            NagramSettings.shared.forwardPickerShowExternalShare = value
            bump()
        },
        toggleDirectSendOnSingleTap: { value in
            NagramSettings.shared.forwardPickerDirectSendOnSingleTap = value
            bump()
        },
        toggleHideSenderNamesByDefault: { value in
            NagramSettings.shared.forwardHideSenderNamesByDefault = value
            bump()
        }
    )

    let signal = combineLatest(queue: .mainQueue(),
        context.sharedContext.presentationData,
        updatePromise.get()
    )
    |> map { presentationData, _ -> (ItemListControllerState, (ItemListNodeState, Any)) in
        let lang = presentationData.strings.baseLanguageCode
        let defaultRaw = NagramSettings.shared.forwardPickerDefaultStyleValue.rawValue

        var entries: [NagramForwardPickerSettingsEntry] = [
            .defaultHeader(ngI18n("Nagram.ForwardPickerSettings.Section.Default", lang)),
            .defaultStyle(
                ngI18n("Nagram.ForwardPickerSettings.DefaultStyle", lang),
                ngI18n("Nagram.ForwardPickerSettings.Style.\(defaultRaw)", lang)
            ),
            .scenesHeader(ngI18n("Nagram.ForwardPickerSettings.Section.Scenes", lang)),
        ]
        for scene in NagramForwardPickerScene.allCases {
            let currentRaw = NagramSettings.shared.forwardPickerSceneStyleRawValue(for: scene)
            entries.append(.scene(
                scene,
                ngI18n("Nagram.ForwardPickerSettings.Scene.\(scene.rawValue)", lang),
                ngI18n("Nagram.ForwardPickerSettings.Style.\(currentRaw)", lang)
            ))
        }
        entries.append(.scenesFooter(ngI18n("Nagram.ForwardPickerSettings.Section.Scenes.Footer", lang)))
        entries.append(.displayHeader(ngI18n("Nagram.ForwardPickerSettings.Section.Display", lang)))
        entries.append(.showFolders(ngI18n("Nagram.ForwardPickerSettings.ShowFolders", lang), NagramSettings.shared.showFoldersInShareSheet))
        entries.append(.showContacts(ngI18n("Nagram.ForwardPickerSettings.ShowContacts", lang), NagramSettings.shared.forwardPickerShowContacts))
        entries.append(.showExternalShare(ngI18n("Nagram.ForwardPickerSettings.ShowExternalShare", lang), NagramSettings.shared.forwardPickerShowExternalShare))
        entries.append(.directSendOnSingleTap(ngI18n("Nagram.ForwardPickerSettings.DirectSendOnSingleTap", lang), NagramSettings.shared.forwardPickerDirectSendOnSingleTap))
        entries.append(.hideSenderNamesByDefault(ngI18n("Nagram.ForwardHideSenderNamesByDefault", lang), NagramSettings.shared.forwardHideSenderNamesByDefault))
        entries.append(.displayFooter(ngI18n("Nagram.ForwardPickerSettings.Section.Display.Footer", lang)))

        let controllerState = ItemListControllerState(
            presentationData: ItemListPresentationData(presentationData),
            title: .text(ngI18n("Nagram.ForwardPickerSettings", lang)),
            leftNavigationButton: nil,
            rightNavigationButton: nil,
            backNavigationButton: ItemListBackButton(title: presentationData.strings.Common_Back)
        )
        let listState = ItemListNodeState(
            presentationData: ItemListPresentationData(presentationData),
            entries: entries,
            style: .blocks
        )
        return (controllerState, (listState, arguments))
    }

    let controller = ItemListController(context: context, state: signal)
    presentControllerImpl = { [weak controller] target in
        controller?.present(target, in: .window(.root))
    }
    return controller
}
