import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import AccountContext
import UndoUI
import PeerInfoData
import ProfileModel
import NagramSettingsUI
import NagramCommonGroupMessages

// MARK: NAGRAM
/// The fork's own actions on profile v2, ported from the legacy screen: More ▸ Add to Folder
/// (`nagramPresentChatFolderPicker`), the group's or channel's local remark editor (`nagramPeerRemarkController`), the
/// account info row's copy items, and a user's messages in the groups in common.
final class ProfileNagramHandler: ProfileActionHandler {
    private let environment: ProfileActionEnvironment
    /// The peer the remark editor edits (the channel of a channel's direct messages, else the group or channel itself):
    /// set by the screen's remark subscription; nil where the profile takes no remark.
    var peerRemarkEditorPeer: EnginePeer?

    init(environment: ProfileActionEnvironment) {
        self.environment = environment
    }

    func perform(_ action: ProfileAction, source: ProfileActionSource) -> Bool {
        switch action {
        case .nagramAddToFolder:
            let environment = self.environment
            nagramPresentChatFolderPicker(context: environment.context, peerId: environment.chatPeerId, present: { [weak environment] controller in
                environment?.present(controller)
            })
        case .nagramEditPeerRemark:
            self.openPeerRemarkEditor()
        case let .nagramCopyText(text):
            UIPasteboard.general.string = text
            self.environment.toast(.copy(text: self.environment.presentationData.strings.Conversation_TextCopied))
        case .nagramOpenCommonGroupMessages:
            guard let peerId = self.environment.data?.peer?.id else {
                return true
            }
            self.environment.push(nagramCommonGroupMessagesController(context: self.environment.context, userPeerId: peerId))
        default:
            return false
        }
        return true
    }

    /// The remark editor, where the profile takes a remark (the legacy `openPeerRemarkEditor`).
    func openPeerRemarkEditor() {
        guard let peer = self.peerRemarkEditorPeer else {
            return
        }
        self.environment.push(nagramPeerRemarkController(context: self.environment.context, peer: peer))
    }
}
