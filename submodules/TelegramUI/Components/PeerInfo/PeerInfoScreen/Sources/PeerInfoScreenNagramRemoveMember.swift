import AccountContext
import Display
import NagramSettingsUI
import PresentationDataUtils
import TelegramCore

// MARK: NAGRAM — keep the members pane's local state in sync with the moderator sheet.
extension PeerInfoScreenNode {
    func nagramPresentRemoveMemberActions(chatPeer: EnginePeer, participant: RenderedChannelParticipant) -> Bool {
        return nagramPresentMemberAdminActions(context: self.context, chatPeer: chatPeer, participant: participant, push: { [weak self] controller in
            self?.controller?.push(controller)
        }, remove: { [weak self] authorId in
            self?.data?.members?.membersContext.removeMember(memberId: authorId, failed: { [weak self] in
                guard let self else {
                    return
                }
                self.controller?.present(textAlertController(context: self.context, updatedPresentationData: self.controller?.updatedPresentationData, title: nil, text: self.presentationData.strings.Login_UnknownError, actions: [TextAlertAction(type: .defaultAction, title: self.presentationData.strings.Common_OK, action: {})]), in: .window(.root))
            })
        })
    }
}
