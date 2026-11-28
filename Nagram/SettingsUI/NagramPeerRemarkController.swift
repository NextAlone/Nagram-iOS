import AccountContext
import Display
import Foundation
import ItemListUI
import NagramSettings
import NagramSettingsSignal
import NagramStrings
import PresentationDataUtils
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData

private struct PeerRemarkActions {
    let update: (String) -> Void
    let save: () -> Void
    let remove: () -> Void
}

private enum PeerRemarkEntry: ItemListNodeEntry {
    case name(text: String, placeholder: String)
    case originalName(String)
    case remove(String)

    var section: ItemListSectionId {
        if case .remove = self { return 1 }
        return 0
    }

    var stableId: Int {
        switch self {
        case .name: return 0
        case .originalName: return 1
        case .remove: return 2
        }
    }

    static func < (lhs: Self, rhs: Self) -> Bool { lhs.stableId < rhs.stableId }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let actions = arguments as! PeerRemarkActions
        switch self {
        case let .name(text, placeholder):
            return ItemListSingleLineInputItem(
                presentationData: presentationData, systemStyle: .glass, title: NSAttributedString(string: ""),
                text: text, placeholder: placeholder, type: .regular(capitalization: false, autocorrection: false),
                returnKeyType: .done, clearType: .onFocus, tag: NagramSettingsFocusTag("peerRemark"), sectionId: self.section,
                textUpdated: actions.update, shouldUpdateText: { $0.rangeOfCharacter(from: .newlines) == nil }, action: actions.save
            )
        case let .originalName(text):
            return ItemListTextItem(presentationData: presentationData, text: .plain(text), sectionId: self.section)
        case let .remove(title):
            return ItemListActionItem(presentationData: presentationData, systemStyle: .glass, title: title, kind: .destructive, alignment: .center, sectionId: self.section, style: .blocks, action: actions.remove)
        }
    }
}

public func nagramPeerRemarkController(context: AccountContext, peer: EnginePeer) -> ViewController {
    let accountId = context.account.peerId.toInt64()
    let peerId = peer.id.toInt64()
    let draft = ValuePromise<String?>(nil, ignoreRepeated: true)
    var editedText: String?
    weak var editor: ItemListController?

    let actions = PeerRemarkActions(update: { text in
        editedText = text
        draft.set(text)
    }, save: {
        if let editedText {
            NagramSettings.shared.setPeerRemark(editedText, accountPeerId: accountId, peerId: peerId, checkChannelMigration: peer.id.namespace == Namespaces.Peer.CloudChannel)
        }
        editor?.dismiss()
    }, remove: {
        NagramSettings.shared.setPeerRemark(nil, accountPeerId: accountId, peerId: peerId, checkChannelMigration: peer.id.namespace == Namespaces.Peer.CloudChannel)
        editor?.dismiss()
    })

    let state = combineLatest(queue: .mainQueue(),
        context.sharedContext.presentationData,
        context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: peer.id)),
        nagramPeerRemarkSignal(accountPeerId: accountId, peerId: peerId),
        draft.get()
    )
    |> map { presentation, currentPeer, savedRemark, draft -> (ItemListControllerState, (ItemListNodeState, Any)) in
        let lang = presentation.strings.baseLanguageCode
        let data = ItemListPresentationData(presentation)
        let text = draft ?? savedRemark ?? ""
        let originalName = (currentPeer ?? peer).debugDisplayTitle
        var entries: [PeerRemarkEntry] = [
            .name(text: text, placeholder: ngI18n("Nagram.PeerRemark.Placeholder", lang)),
            .originalName(ngI18n("Nagram.PeerRemark.OriginalName", lang).replacingOccurrences(of: "%@", with: originalName))
        ]
        if savedRemark != nil {
            entries.append(.remove(ngI18n("Nagram.PeerRemark.Remove", lang)))
        }
        let save = ItemListNavigationButton(content: .text(ngI18n("Nagram.Common.Save", lang)), style: .bold, enabled: text.trimmingCharacters(in: .whitespacesAndNewlines) != (savedRemark ?? ""), action: actions.save)
        let title = ngI18n(savedRemark == nil ? "Nagram.PeerRemark.Set" : "Nagram.PeerRemark.Edit", lang)
        let controllerState = ItemListControllerState(presentationData: data, title: .text(title), leftNavigationButton: nil, rightNavigationButton: save, backNavigationButton: ItemListBackButton(title: presentation.strings.Common_Back))
        let listState = ItemListNodeState(presentationData: data, entries: entries, style: .blocks, focusItemTag: NagramSettingsFocusTag("peerRemark"))
        return (controllerState, (listState, actions))
    }
    let controller = ItemListController(context: context, state: state)
    editor = controller
    return controller
}
