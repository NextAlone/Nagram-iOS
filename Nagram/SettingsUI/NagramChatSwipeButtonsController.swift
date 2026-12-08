import AccountContext
import Display
import ItemListUI
import NagramSettings
import NagramSettingsSignal
import NagramStrings
import PresentationDataUtils
import SwiftSignalKit
import TelegramPresentationData
import UIKit

private extension NagramChatSwipeButton {
    func icon(theme: PresentationTheme) -> UIImage? {
        let colors = theme.list.itemDisclosureActions
        let symbol: String
        let color: UIColor
        switch self {
        case .read: (symbol, color) = ("message.fill", colors.accent.fillColor)
        case .pin: (symbol, color) = ("pin.fill", colors.constructive.fillColor)
        case .mute: (symbol, color) = ("speaker.slash.fill", colors.neutral2.fillColor)
        case .delete: (symbol, color) = ("trash.fill", colors.destructive.fillColor)
        case .archive: (symbol, color) = ("archivebox.fill", colors.inactive.fillColor)
        }
        return UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 20, weight: .medium))?.withTintColor(color, renderingMode: .alwaysOriginal)
    }
}

private enum SwipeButtonsEntryId: Hashable {
    case header(NagramChatSwipePlacement)
    case empty(NagramChatSwipePlacement)
    case button(NagramChatSwipeButton)
    case footer
    case reset
}

private enum SwipeButtonsEntry: ItemListNodeEntry {
    case header(NagramChatSwipePlacement, String)
    case empty(NagramChatSwipePlacement, String)
    case button(NagramChatSwipePlacement, Int, NagramChatSwipeButton, String)
    case footer(String)
    case reset(String)

    var stableId: SwipeButtonsEntryId {
        switch self {
        case let .header(placement, _): return .header(placement)
        case let .empty(placement, _): return .empty(placement)
        case let .button(_, _, button, _): return .button(button)
        case .footer: return .footer
        case .reset: return .reset
        }
    }

    var section: ItemListSectionId {
        switch self {
        case let .header(placement, _), let .empty(placement, _), let .button(placement, _, _, _):
            switch placement {
            case .swipeRight: return 0
            case .swipeLeft: return 1
            case .hidden: return 2
            }
        case .footer, .reset: return 3
        }
    }

    private var indexInSection: Int {
        switch self {
        case .header: return -1
        case .empty, .reset: return 0
        case let .button(_, index, _, _): return index
        case .footer: return 1
        }
    }

    static func < (lhs: Self, rhs: Self) -> Bool {
        return (lhs.section, lhs.indexInSection) < (rhs.section, rhs.indexInSection)
    }

    var tag: ItemListItemTag? {
        if case let .button(_, _, button, _) = self {
            return NagramSettingsFocusTag(button.rawValue)
        }
        return nil
    }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let choosePlacement = arguments as! (NagramChatSwipeButton, NagramChatSwipePlacement) -> Void
        switch self {
        case let .header(_, text):
            return ItemListSectionHeaderItem(presentationData: presentationData, text: text, sectionId: self.section)
        case let .empty(_, text), let .footer(text):
            return ItemListTextItem(presentationData: presentationData, text: .plain(text), sectionId: self.section)
        case let .button(placement, _, button, title):
            return ItemListSwitchItem(
                presentationData: presentationData, systemStyle: .glass, icon: button.icon(theme: presentationData.theme),
                title: title, value: placement != .hidden, enableInteractiveChanges: placement != .hidden,
                maximumNumberOfLines: 2, editing: true, reorderable: true, sectionId: self.section, style: .blocks,
                updated: { visible in
                    if visible {
                        choosePlacement(button, .hidden)
                    } else {
                        NagramSettings.shared.chatSwipeLayout.move(button, to: .hidden)
                    }
                },
                action: { choosePlacement(button, placement) },
                tag: self.tag
            )
        case let .reset(title):
            return ItemListActionItem(presentationData: presentationData, systemStyle: .glass, title: title, kind: .generic, alignment: .natural, sectionId: self.section, style: .blocks, action: {
                NagramSettings.shared.chatSwipeLayout = .default
            })
        }
    }
}

func nagramChatSwipeButtonsController(context: AccountContext, focusOnRow: String? = nil) -> ViewController {
    var presentSheet: ((ActionSheetController) -> Void)?
    let choosePlacement: (NagramChatSwipeButton, NagramChatSwipePlacement) -> Void = { button, current in
        let data = context.sharedContext.currentPresentationData.with { $0 }
        let lang = data.strings.baseLanguageCode
        let sheet = ActionSheetController(presentationData: data)
        var items: [ActionSheetItem] = [ActionSheetTextItem(title: ngI18n("Nagram.ChatSwipeButtons.\(button.rawValue)", lang))]
        for placement in NagramChatSwipePlacement.allCases where placement != current {
            items.append(ActionSheetButtonItem(title: ngI18n("Nagram.ChatSwipeButtons.\(placement.rawValue)", lang), action: { [weak sheet] in
                sheet?.dismissAnimated()
                NagramSettings.shared.chatSwipeLayout.move(button, to: placement)
            }))
        }
        sheet.setItemGroups([
            ActionSheetItemGroup(items: items),
            ActionSheetItemGroup(items: [ActionSheetButtonItem(title: data.strings.Common_Cancel, action: { [weak sheet] in sheet?.dismissAnimated() })])
        ])
        presentSheet?(sheet)
    }
    let signal = combineLatest(queue: .mainQueue(), context.sharedContext.presentationData, nagramChatSwipeLayoutSignal())
    |> map { presentationData, layout -> (ItemListControllerState, (ItemListNodeState, Any)) in
        let lang = presentationData.strings.baseLanguageCode
        var entries: [SwipeButtonsEntry] = []
        for placement in NagramChatSwipePlacement.allCases {
            let buttons = layout.buttons(in: placement)
            if placement == .hidden && buttons.isEmpty {
                continue
            }
            entries.append(.header(placement, ngI18n("Nagram.ChatSwipeButtons.\(placement.rawValue)", lang)))
            if buttons.isEmpty {
                entries.append(.empty(placement, ngI18n("Nagram.ChatSwipeButtons.Empty", lang)))
            }
            for (index, button) in buttons.enumerated() {
                entries.append(.button(placement, index, button, ngI18n("Nagram.ChatSwipeButtons.\(button.rawValue)", lang)))
            }
        }
        entries.append(.reset(ngI18n("Nagram.ChatSwipeButtons.Reset", lang)))
        entries.append(.footer(ngI18n("Nagram.ChatSwipeButtons.Footer", lang)))

        let data = ItemListPresentationData(presentationData)
        let state = ItemListControllerState(presentationData: data, title: .text(ngI18n("Nagram.ChatSwipeButtons", lang)), leftNavigationButton: nil, rightNavigationButton: nil, backNavigationButton: ItemListBackButton(title: presentationData.strings.Common_Back))
        let list = ItemListNodeState(presentationData: data, entries: entries, style: .blocks, initialScrollToItem: nagramFocusScrollToItem(entries: entries, focusOnRow: focusOnRow), animateChanges: true)
        return (state, (list, choosePlacement))
    }

    let controller = ItemListController(context: context, state: signal)
    presentSheet = { [weak controller] sheet in
        controller?.present(sheet, in: .window(.root), with: ViewControllerPresentationArguments(presentationAnimation: .modalSheet))
    }
    controller.setReorderEntry { (from: Int, to: Int, entries: [SwipeButtonsEntry]) -> Signal<Bool, NoError> in
        guard entries.indices.contains(from), entries.indices.contains(to), from != to,
              case let .button(_, _, button, _) = entries[from] else { return .single(false) }

        let current = NagramSettings.shared.chatSwipeLayout
        var layout = current
        switch entries[to] {
        case let .header(placement, _), let .empty(placement, _):
            layout.move(button, to: placement, at: 0)
        case let .button(placement, _, neighbor, _):
            let others = layout.buttons(in: placement).filter { $0 != button }
            guard let index = others.firstIndex(of: neighbor) else { return .single(false) }
            layout.move(button, to: placement, at: from < to ? index + 1 : index)
        case .reset, .footer:
            return .single(false)
        }
        guard layout != current else { return .single(false) }
        NagramSettings.shared.chatSwipeLayout = layout
        return .single(true)
    }
    nagramHighlightFocusedRow(controller: controller, focusOnRow: focusOnRow)
    return controller
}
