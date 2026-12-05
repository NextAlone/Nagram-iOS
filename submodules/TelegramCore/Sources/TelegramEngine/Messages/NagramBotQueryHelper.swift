import Foundation
import Postbox
import SwiftSignalKit

// MARK: NAGRAM — 供 Nagram/SettingsUI 通过 Bot 查原始昵称（收发文本消息），隔离 Postbox 细节。
public struct NagramBotHistoryMessage: Equatable {
    public let id: EngineMessage.Id
    public let text: String
    public let isIncoming: Bool
    public let isCloud: Bool
}

public extension TelegramEngine.Messages {
    func nagramSendTextMessage(peerId: EnginePeer.Id, text: String) -> Signal<EngineMessage.Id?, NoError> {
        return enqueueMessages(
            account: self.account,
            peerId: peerId,
            messages: [
                .message(
                    text: text,
                    attributes: [],
                    inlineStickers: [:],
                    mediaReference: nil,
                    threadId: nil,
                    replyToMessageId: nil,
                    replyToStoryId: nil,
                    localGroupingKey: nil,
                    correlationId: nil,
                    bubbleUpEmojiOrStickersets: []
                )
            ]
        )
        |> map { ids -> EngineMessage.Id? in
            return ids.first ?? nil
        }
    }

    func nagramLatestPeerMessages(peerId: EnginePeer.Id, count: Int) -> Signal<[NagramBotHistoryMessage], NoError> {
        return self.account.postbox.aroundMessageHistoryViewForLocation(
            .peer(peerId: peerId, threadId: nil),
            anchor: .upperBound,
            ignoreMessagesInTimestampRange: nil,
            ignoreMessageIds: Set(),
            count: count,
            trackHoles: false,
            clipHoles: true,
            ignoreRelatedChats: true,
            fixedCombinedReadStates: nil,
            topTaggedMessageIdNamespaces: [Namespaces.Message.Cloud],
            tag: nil,
            appendMessagesFromTheSameGroup: false,
            namespaces: .not(Namespaces.Message.allNonRegular),
            orderStatistics: []
        )
        |> map { view, _, _ -> [NagramBotHistoryMessage] in
            return view.entries.map { entry in
                let msg = entry.message
                return NagramBotHistoryMessage(
                    id: msg.id,
                    text: msg.text,
                    isIncoming: msg.flags.contains(.Incoming),
                    isCloud: msg.id.namespace == Namespaces.Message.Cloud
                )
            }
        }
    }
}
