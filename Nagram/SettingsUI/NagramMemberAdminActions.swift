import AccountContext
import AdminUserActionsSheet
import Display
import NagramSettings
import SwiftSignalKit
import TelegramCore

/// Presents the optional moderator sheet before a removal; its ban action updates the caller's live member list.
@discardableResult
public func nagramPresentMemberAdminActions(context: AccountContext, chatPeer: EnginePeer, participant: RenderedChannelParticipant, push: @escaping (ViewController) -> Void, remove: @escaping (EnginePeer.Id) -> Void) -> Bool {
    guard NagramSettings.shared.memberAdminActionsOnMemberList, case let .channel(channel) = chatPeer, case .group = channel.info, channel.hasPermission(.deleteAllMessages) else {
        return false
    }
    let chatPeerId = chatPeer.id
    let memberId = participant.peer.id
    let deleteAllMessageCount = context.engine.messages.getSearchMessageCount(location: .peer(peerId: chatPeerId, fromId: memberId, tags: nil, reactions: nil, threadId: nil, minDate: nil, maxDate: nil), query: "")
    |> take(1)

    let _ = (deleteAllMessageCount
    |> deliverOnMainQueue).startStandalone(next: { count in
        let sheet = AdminUserActionsSheet(
            context: context,
            chatPeer: chatPeer,
            peers: [participant],
            mode: .chat(messageCount: 0, deleteAllMessageCount: count, completion: { result in
                nagramApplyRemoveMemberActions(context: context, chatPeerId: chatPeerId, result: result, remove: remove)
            })
        )
        push(sheet)
    })
    return true
}

private func nagramApplyRemoveMemberActions(context: AccountContext, chatPeerId: EnginePeer.Id, result: AdminUserActionsSheet.ChatResult, remove: (EnginePeer.Id) -> Void) {
    let engine = context.engine
    for authorId in result.deleteAllFromPeers {
        let _ = engine.messages.deleteAllMessagesWithAuthor(peerId: chatPeerId, authorId: authorId, namespace: Namespaces.Message.Cloud).startStandalone()
        let _ = engine.messages.clearAuthorHistory(peerId: chatPeerId, memberId: authorId).startStandalone()
    }
    for authorId in result.deleteAllReactionsFromPeers {
        let _ = engine.messages.deleteAllReactionsWithAuthor(peerId: chatPeerId, authorId: authorId).startStandalone()
    }
    for authorId in result.reportSpamPeers {
        let _ = engine.peers.reportPeer(peerId: authorId, reason: .spam, message: "").startStandalone()
    }
    for authorId in result.banPeers {
        remove(authorId)
    }
    for (authorId, rights) in result.updateBannedRights {
        let _ = engine.peers.updateChannelMemberBannedRights(peerId: chatPeerId, memberId: authorId, rights: rights).startStandalone()
    }
    if let banFromCommunity = result.banFromCommunity {
        let _ = engine.peers.toggleCommunityParticipantBanned(communityId: banFromCommunity.communityId, participantId: banFromCommunity.participantId, banned: true).startStandalone()
    }
}
