import AccountContext
import Display
import ItemListUI
import NagramSensitiveMedia
import NagramStrings
import PresentationDataUtils
import SwiftSignalKit
import TelegramPresentationData

func nagramCoreMLModelError(context: AccountContext, error: Error) -> ViewController {
    let key: String
    switch error as? NagramCoreMLModelImportError {
    case .unsupportedFormat: key = "Nagram.MaskSensitiveMedia.Model.UnsupportedFormat"
    case .incompatibleModel: key = "Nagram.MaskSensitiveMedia.Model.Requirements"
    case .storage: key = "Nagram.MaskSensitiveMedia.Model.StorageError"
    case .staleDraft: key = "Nagram.MaskSensitiveMedia.Model.Stale"
    case .unreadable, nil: key = "Nagram.MaskSensitiveMedia.Model.ReadError"
    }
    let strings = context.sharedContext.currentPresentationData.with { $0.strings }
    let lang = strings.baseLanguageCode
    return textAlertController(context: context, title: ngI18n("Nagram.MaskSensitiveMedia.Model.ImportFailed", lang), text: ngI18n(key, lang), actions: [
        TextAlertAction(type: .defaultAction, title: strings.Common_OK, action: {})
    ])
}

private enum CoreMLCategoryEntry: ItemListNodeEntry {
    case instructions(String)
    case category(index: Int, label: String, selected: Bool, enabled: Bool)

    var section: ItemListSectionId { 0 }
    var tag: ItemListItemTag? { nil }
    var stableId: Int {
        switch self {
        case .instructions: return 0
        case let .category(index, _, _, _): return index + 1
        }
    }

    static func < (lhs: Self, rhs: Self) -> Bool { lhs.stableId < rhs.stableId }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        switch self {
        case let .instructions(text):
            return ItemListTextItem(presentationData: presentationData, text: .plain(text), sectionId: self.section)
        case let .category(_, label, selected, enabled):
            let toggle = arguments as! (String) -> Void
            return ItemListCheckboxItem(presentationData: presentationData, systemStyle: .glass, title: label, style: .left, checked: selected, enabled: enabled, zeroSeparatorInsets: false, sectionId: self.section, action: { toggle(label) })
        }
    }
}

func nagramCoreMLCategoriesController(context: AccountContext, draft: NagramCoreMLModelDraft) -> ViewController {
    var selection = draft.selectedLabels
    var saving = false
    let selectionPromise = ValuePromise(selection, ignoreRepeated: true)
    let savingPromise = ValuePromise(false, ignoreRepeated: true)
    weak var owner: ItemListController?
    let toggle: (String) -> Void = { label in
        guard !saving else { return }
        selection.formSymmetricDifference([label])
        selectionPromise.set(selection)
    }
    let save = {
        guard !saving else { return }
        saving = true
        savingPromise.set(true)
        let selectedLabels = selection
        Task { @MainActor in
            do {
                try await NagramCoreMLModelStore.saveModel(draft, selectedLabels: selectedLabels)
                if let controller = owner, let navigation = controller.navigationController as? NavigationController, navigation.topViewController === controller {
                    let _ = navigation.popViewController(animated: true)
                }
            } catch {
                saving = false
                savingPromise.set(false)
                if let controller = owner, controller.navigationController?.topViewController === controller {
                    controller.present(nagramCoreMLModelError(context: context, error: error), in: .window(.root))
                }
            }
        }
    }
    let signal = combineLatest(queue: .mainQueue(), context.sharedContext.presentationData, selectionPromise.get(), savingPromise.get())
    |> map { presentationData, selected, saving -> (ItemListControllerState, (ItemListNodeState, Any)) in
        let data = ItemListPresentationData(presentationData)
        let lang = presentationData.strings.baseLanguageCode
        var entries: [CoreMLCategoryEntry] = [.instructions(ngI18n("Nagram.MaskSensitiveMedia.Model.CategoriesHelp", lang))]
        for (index, label) in draft.labels.enumerated() {
            entries.append(.category(index: index, label: label, selected: selected.contains(label), enabled: !saving))
        }
        let saveButton = ItemListNavigationButton(content: .text(ngI18n("Nagram.MaskSensitiveMedia.Model.Save", lang)), style: saving ? .activity : .bold, enabled: !saving, action: save)
        let state = ItemListControllerState(presentationData: data, title: .textWithSubtitle(ngI18n("Nagram.MaskSensitiveMedia.Model.Categories", lang), draft.displayName), leftNavigationButton: nil, rightNavigationButton: saveButton, backNavigationButton: ItemListBackButton(title: presentationData.strings.Common_Back))
        let list = ItemListNodeState(presentationData: data, entries: entries, style: .blocks, animateChanges: false)
        return (state, (list, toggle))
    }
    let controller = ItemListController(context: context, state: signal)
    owner = controller
    controller.navigationPresentation = .default
    return controller
}
