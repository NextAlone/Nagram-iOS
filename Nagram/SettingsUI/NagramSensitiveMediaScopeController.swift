import AccountContext
import Display
import ItemListUI
import NagramSettings
import NagramSettingsSignal
import NagramStrings
import SwiftSignalKit
import TelegramPresentationData

private enum SensitiveMediaScopeEntry: ItemListNodeEntry {
    case header(section: ItemListSectionId, text: String)
    case scope(index: Int, scope: NagramSensitiveMediaScope, title: String, selected: Bool)
    case content(index: Int, type: NagramSensitiveMediaContentType, title: String, selected: Bool)
    case footer(section: ItemListSectionId, text: String)

    var section: ItemListSectionId {
        switch self {
        case let .header(section, _), let .footer(section, _): return section
        case .scope: return 0
        case .content: return 1
        }
    }

    var stableId: Int {
        switch self {
        case .header: return Int(self.section) * 100
        case let .scope(index, _, _, _), let .content(index, _, _, _): return Int(self.section) * 100 + index + 1
        case .footer: return Int(self.section) * 100 + 99
        }
    }

    var tag: ItemListItemTag? {
        switch self {
        case let .scope(_, scope, _, _): return NagramSettingsFocusTag(scope.rawValue)
        case let .content(_, type, _, _): return NagramSettingsFocusTag(type.rawValue)
        default: return nil
        }
    }

    static func < (lhs: Self, rhs: Self) -> Bool {
        return lhs.stableId < rhs.stableId
    }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        func checkbox(_ title: String, _ selected: Bool, action: @escaping () -> Void) -> ListViewItem {
            return ItemListCheckboxItem(presentationData: presentationData, systemStyle: .glass, title: title, style: .left, checked: selected, zeroSeparatorInsets: false, sectionId: self.section, action: action, tag: self.tag)
        }
        switch self {
        case let .header(_, text):
            return ItemListSectionHeaderItem(presentationData: presentationData, text: text, sectionId: self.section)
        case let .scope(_, scope, title, selected):
            return checkbox(title, selected) {
                NagramSettings.shared.sensitiveMediaScopes.formSymmetricDifference([scope])
            }
        case let .content(_, type, title, selected):
            return checkbox(title, selected) {
                NagramSettings.shared.sensitiveMediaContentTypes.formSymmetricDifference([type])
            }
        case let .footer(_, text):
            return ItemListTextItem(presentationData: presentationData, text: .plain(text), sectionId: self.section)
        }
    }
}

func nagramSensitiveMediaScopeController(context: AccountContext, focusOnRow: String? = nil) -> ViewController {
    let signal = combineLatest(queue: .mainQueue(), context.sharedContext.presentationData, nagramSensitiveMediaScopesSignal(), nagramSensitiveMediaContentTypesSignal())
    |> map { presentationData, selection, contentTypes -> (ItemListControllerState, (ItemListNodeState, Any)) in
        let lang = presentationData.strings.baseLanguageCode
        var entries: [SensitiveMediaScopeEntry] = [.header(section: 0, text: ngI18n("Nagram.MaskSensitiveMedia.Scope.ChatsHeader", lang))]
        for (index, scope) in NagramSensitiveMediaScope.allCases.enumerated() {
            entries.append(.scope(index: index, scope: scope, title: ngI18n("Nagram.MaskSensitiveMedia.Scope.\(scope.rawValue)", lang), selected: selection.contains(scope)))
        }
        entries.append(.footer(section: 0, text: ngI18n("Nagram.MaskSensitiveMedia.Scope.Footer", lang)))
        entries.append(.header(section: 1, text: ngI18n("Nagram.MaskSensitiveMedia.Scope.ContentHeader", lang)))
        for (index, type) in NagramSensitiveMediaContentType.allCases.enumerated() {
            entries.append(.content(index: index, type: type, title: ngI18n("Nagram.MaskSensitiveMedia.Scope.\(type.rawValue)", lang), selected: contentTypes.contains(type)))
        }
        entries.append(.footer(section: 1, text: ngI18n("Nagram.MaskSensitiveMedia.Scope.ContentFooter", lang)))
        let data = ItemListPresentationData(presentationData)
        let state = ItemListControllerState(presentationData: data, title: .text(ngI18n("Nagram.MaskSensitiveMedia.Scope", lang)), leftNavigationButton: nil, rightNavigationButton: nil, backNavigationButton: ItemListBackButton(title: presentationData.strings.Common_Back))
        let list = ItemListNodeState(presentationData: data, entries: entries, style: .blocks, initialScrollToItem: nagramFocusScrollToItem(entries: entries, focusOnRow: focusOnRow), animateChanges: false)
        return (state, (list, ()))
    }
    let controller = ItemListController(context: context, state: signal)
    controller.navigationPresentation = .default
    nagramHighlightFocusedRow(controller: controller, focusOnRow: focusOnRow)
    return controller
}
