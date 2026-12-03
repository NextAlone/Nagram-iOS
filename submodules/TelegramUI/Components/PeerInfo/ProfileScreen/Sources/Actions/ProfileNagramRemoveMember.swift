import Foundation
import Display
import SwiftSignalKit
import TelegramCore
import AccountContext
import AdminUserActionsSheet
import PeerInfoData
import NagramSettings

// MARK: NAGRAM — 成员列表的「移除」打开 AdminUserActionsSheet，可同时删除其全部消息、举报，或改为限制。
// Profile v2's port of the legacy `PeerInfoScreenNagramRemoveMember.swift`, over the action environment.

/// Whether removing `member` opens the admin actions sheet (the legacy `.remove` condition): the setting is on, the
/// profile is a supergroup the account may delete all messages in, and the member is a channel participant.
func profileNagramRemoveMemberParticipant(enclosingPeer: EnginePeer?, member: PeerInfoMember) -> RenderedChannelParticipant? {
    guard NagramSettings.shared.memberAdminActionsOnMemberList else {
        return nil
    }
    guard case let .channel(channel) = enclosingPeer, case .group = channel.info, channel.hasPermission(.deleteAllMessages) else {
        return nil
    }
    guard case let .channelMember(participant, _) = member else {
        return nil
    }
    return participant
}

func profileNagramPresentRemoveMemberActions(environment: ProfileActionEnvironment, chatPeer: EnginePeer, participant: RenderedChannelParticipant) {
    let context = environment.context
    let chatPeerId = chatPeer.id
    let memberId = participant.peer.id
    let deleteAllMessageCount = context.engine.messages.getSearchMessageCount(location: .peer(peerId: chatPeerId, fromId: memberId, tags: nil, reactions: nil, threadId: nil, minDate: nil, maxDate: nil), query: "")
    |> take(1)

    let _ = (deleteAllMessageCount
    |> deliverOnMainQueue).startStandalone(next: { [weak environment] count in
        guard let environment else {
            return
        }
        let sheet = AdminUserActionsSheet(
            context: context,
            chatPeer: chatPeer,
            peers: [participant],
            mode: .chat(messageCount: 0, deleteAllMessageCount: count, completion: { [weak environment] result in
                guard let environment else {
                    return
                }
                profileNagramApplyRemoveMemberActions(environment: environment, chatPeerId: chatPeerId, result: result)
            })
        )
        environment.push(sheet)
    })
}

private func profileNagramApplyRemoveMemberActions(environment: ProfileActionEnvironment, chatPeerId: EnginePeer.Id, result: AdminUserActionsSheet.ChatResult) {
    let engine = environment.context.engine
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
    // 走成员列表自己的移除，列表立即去掉这一行
    for authorId in result.banPeers {
        environment.data?.members?.membersContext.removeMember(memberId: authorId, failed: {})
    }
    for (authorId, rights) in result.updateBannedRights {
        let _ = engine.peers.updateChannelMemberBannedRights(peerId: chatPeerId, memberId: authorId, rights: rights).startStandalone()
    }
    if let banFromCommunity = result.banFromCommunity {
        let _ = engine.peers.toggleCommunityParticipantBanned(communityId: banFromCommunity.communityId, participantId: banFromCommunity.participantId, banned: true).startStandalone()
    }
}
