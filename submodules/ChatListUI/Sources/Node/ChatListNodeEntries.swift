import Foundation
import UIKit
import TelegramCore
import TelegramPresentationData
import MergeLists
import AccountContext
import NagramSettings
import NagramSettingsSignal // MARK: NAGRAM
import NagramStrings // MARK: NAGRAM

public enum ChatListNodeEntryId: Hashable {
    case Header
    case SideListAllThreads
    case Hole(Int64)
    case PeerId(Int64)
    case ThreadId(Int64)
    case GroupId(EngineChatList.Group)
    case ContactId(EnginePeer.Id)
    case ArchiveIntro
    case EmptyIntro
    case SectionHeader
    case Notice
    case additionalCategory(Int)
    case TopPeer(EnginePeer.Id)
}

public enum ChatListNodeEntrySortIndex: Comparable {
    case index(EngineChatList.Item.Index)
    case additionalCategory(Int)
    case sectionHeader
    case contact(id: EnginePeer.Id, presence: EnginePeer.Presence)
    case topPeer(Int)
    
    public static func <(lhs: ChatListNodeEntrySortIndex, rhs: ChatListNodeEntrySortIndex) -> Bool {
        switch lhs {
        case let .index(lhsIndex):
            switch rhs {
            case let .index(rhsIndex):
                return lhsIndex < rhsIndex
            case .additionalCategory:
                return false
            case .topPeer:
                return false
            case .sectionHeader:
                return true
            case .contact:
                return true
            }
        case let .additionalCategory(lhsIndex):
            switch rhs {
            case let .additionalCategory(rhsIndex):
                return lhsIndex < rhsIndex
            case .topPeer:
                return true
            case .index:
                return true
            case .sectionHeader:
                return true
            case .contact:
                return true
            }
        case let .topPeer(lhsIndex):
            switch rhs {
            case .additionalCategory:
                return false
            case let .topPeer(rhsIndex):
                return lhsIndex < rhsIndex
            case .index, .sectionHeader, .contact:
                return true
            }
        case .sectionHeader:
            switch rhs {
            case .additionalCategory, .topPeer, .index, .sectionHeader:
                return false
            case .contact:
                return true
            }
        case let .contact(lhsId, lhsPresense):
            switch rhs {
            case .sectionHeader:
                return false
            case let .contact(rhsId, rhsPresense):
                if lhsPresense != rhsPresense {
                    return rhsPresense.status > rhsPresense.status
                } else {
                    return lhsId < rhsId
                }
            default:
                return false
            }
        }
    }
}

public enum ChatListNodeEntryPromoInfo: Equatable {
    case proxy
    case psa(type: String, message: String?)
}

public enum ChatListNodeEntry: Comparable, Identifiable {
    public struct PeerEntryData: Equatable {
        public internal(set) var index: EngineChatList.Item.Index
        public internal(set) var presentationData: ChatListPresentationData
        public internal(set) var messages: [EngineMessage]
        public internal(set) var readState: EnginePeerReadCounters?
        var nagramIgnoreUnreadBadge: Bool // MARK: NAGRAM
        var nagramPeerRemark: String? // MARK: NAGRAM
        var nagramSuppressActivateInput: Bool // MARK: NAGRAM
        public internal(set) var isRemovedFromTotalUnreadCount: Bool
        public internal(set) var draftState: ChatListItemContent.DraftState?
        public internal(set) var mediaDraftContentType: EngineChatList.MediaDraftContentType?
        public internal(set) var peer: EngineRenderedPeer
        public internal(set) var avatarPeer: EngineRenderedPeer?
        public internal(set) var threadInfo: ChatListItemContent.ThreadInfo?
        public internal(set) var presence: EnginePeer.Presence?
        public internal(set) var hasUnseenMentions: Bool
        public internal(set) var hasUnseenReactions: Bool
        public internal(set) var hasUnseenPollVotes: Bool
        public internal(set) var editing: Bool
        public internal(set) var hasActiveRevealControls: Bool
        public internal(set) var selected: Bool
        public internal(set) var inputActivities: [(EnginePeer, PeerInputActivity)]?
        public internal(set) var promoInfo: ChatListNodeEntryPromoInfo?
        public internal(set) var hasFailedMessages: Bool
        public internal(set) var isContact: Bool
        public internal(set) var autoremoveTimeout: Int32?
        public internal(set) var forumTopicData: EngineChatList.ForumTopicData?
        public internal(set) var topForumTopicItems: [EngineChatList.ForumTopicData]
        public internal(set) var revealed: Bool
        public internal(set) var storyState: ChatListNodeState.StoryState?
        public internal(set) var requiresPremiumForMessaging: Bool
        public internal(set) var displayAsTopicList: Bool
        
        init(
            index: EngineChatList.Item.Index,
            presentationData: ChatListPresentationData,
            messages: [EngineMessage],
            readState: EnginePeerReadCounters?,
            nagramIgnoreUnreadBadge: Bool = false, // MARK: NAGRAM
            nagramPeerRemark: String? = nil, // MARK: NAGRAM
            nagramSuppressActivateInput: Bool = false, // MARK: NAGRAM
            isRemovedFromTotalUnreadCount: Bool,
            draftState: ChatListItemContent.DraftState?,
            mediaDraftContentType: EngineChatList.MediaDraftContentType?,
            peer: EngineRenderedPeer,
            avatarPeer: EngineRenderedPeer? = nil,
            threadInfo: ChatListItemContent.ThreadInfo?,
            presence: EnginePeer.Presence?,
            hasUnseenMentions: Bool,
            hasUnseenReactions: Bool,
            hasUnseenPollVotes: Bool,
            editing: Bool,
            hasActiveRevealControls: Bool,
            selected: Bool,
            inputActivities: [(EnginePeer, PeerInputActivity)]?,
            promoInfo: ChatListNodeEntryPromoInfo?,
            hasFailedMessages: Bool,
            isContact: Bool,
            autoremoveTimeout: Int32?,
            forumTopicData: EngineChatList.ForumTopicData?,
            topForumTopicItems: [EngineChatList.ForumTopicData],
            revealed: Bool,
            storyState: ChatListNodeState.StoryState?,
            requiresPremiumForMessaging: Bool,
            displayAsTopicList: Bool
        ) {
            self.index = index
            self.presentationData = presentationData
            self.messages = messages
            self.readState = readState
            self.nagramIgnoreUnreadBadge = nagramIgnoreUnreadBadge // MARK: NAGRAM
            self.nagramPeerRemark = nagramPeerRemark // MARK: NAGRAM
            self.nagramSuppressActivateInput = nagramSuppressActivateInput // MARK: NAGRAM
            self.isRemovedFromTotalUnreadCount = isRemovedFromTotalUnreadCount
            self.draftState = draftState
            self.mediaDraftContentType = mediaDraftContentType
            self.peer = peer
            self.avatarPeer = avatarPeer
            self.threadInfo = threadInfo
            self.presence = presence
            self.hasUnseenMentions = hasUnseenMentions
            self.hasUnseenReactions = hasUnseenReactions
            self.hasUnseenPollVotes = hasUnseenPollVotes
            self.editing = editing
            self.hasActiveRevealControls = hasActiveRevealControls
            self.selected = selected
            self.inputActivities = inputActivities
            self.promoInfo = promoInfo
            self.hasFailedMessages = hasFailedMessages
            self.isContact = isContact
            self.autoremoveTimeout = autoremoveTimeout
            self.forumTopicData = forumTopicData
            self.topForumTopicItems = topForumTopicItems
            self.revealed = revealed
            self.storyState = storyState
            self.requiresPremiumForMessaging = requiresPremiumForMessaging
            self.displayAsTopicList = displayAsTopicList
        }
        
        /// The chat side list's "All Messages" row (`ChatListItemContent.PeerData.isSideListAllThreadsItem`).
        public internal(set) var isSideListAllThreadsItem: Bool = false
        
        /// A picker's row listed first to keep it at hand (its Saved Messages, chats picked from search while selecting
        /// several): its pinning index only orders it, and this says whether the chat itself is pinned. Nil: the index says.
        public internal(set) var displaysAsPinned: Bool? = nil
        
        /// The server marked the chat as spam (`EngineChatList.Item.isSpam`): the SPAM badge.
        public internal(set) var isSpam: Bool = false
        
        public static func ==(lhs: PeerEntryData, rhs: PeerEntryData) -> Bool {
            if lhs.index != rhs.index {
                return false
            }
            if lhs.isSideListAllThreadsItem != rhs.isSideListAllThreadsItem {
                return false
            }
            if lhs.displaysAsPinned != rhs.displaysAsPinned {
                return false
            }
            if lhs.isSpam != rhs.isSpam {
                return false
            }
            if lhs.presentationData !== rhs.presentationData {
                return false
            }
            if lhs.readState != rhs.readState {
                return false
            }
            if lhs.nagramIgnoreUnreadBadge != rhs.nagramIgnoreUnreadBadge { // MARK: NAGRAM
                return false
            }
            if lhs.nagramPeerRemark != rhs.nagramPeerRemark { // MARK: NAGRAM
                return false
            }
            if lhs.nagramSuppressActivateInput != rhs.nagramSuppressActivateInput { // MARK: NAGRAM
                return false
            }
            if lhs.messages.count != rhs.messages.count {
                return false
            }
            for i in 0 ..< lhs.messages.count {
                if !nagramChatListPreviewMatches(lhs.messages[i], rhs.messages[i]) { // MARK: NAGRAM
                    return false
                }
                if lhs.messages[i].id != rhs.messages[i].id {
                    return false
                }
                if lhs.messages[i].associatedMessages.count != rhs.messages[i].associatedMessages.count {
                    return false
                }
                for (id, message) in lhs.messages[i].associatedMessages {
                    if let otherMessage = rhs.messages[i].associatedMessages[id] {
                        if message.stableVersion != otherMessage.stableVersion {
                            return false
                        }
                    } else {
                        return false
                    }
                }
            }
            if lhs.isRemovedFromTotalUnreadCount != rhs.isRemovedFromTotalUnreadCount {
                return false
            }
            if let lhsPeerPresence = lhs.presence, let rhsPeerPresence = rhs.presence {
                if lhsPeerPresence != rhsPeerPresence {
                    return false
                }
            } else if (lhs.presence != nil) != (rhs.presence != nil) {
                return false
            }
            if let lhsEmbeddedState = lhs.draftState, let rhsEmbeddedState = rhs.draftState {
                if lhsEmbeddedState != rhsEmbeddedState {
                    return false
                }
            } else if (lhs.draftState != nil) != (rhs.draftState != nil) {
                return false
            }
            if lhs.mediaDraftContentType != rhs.mediaDraftContentType {
                return false
            }
            if lhs.editing != rhs.editing {
                return false
            }
            if lhs.hasActiveRevealControls != rhs.hasActiveRevealControls {
                return false
            }
            if lhs.selected != rhs.selected {
                return false
            }
            if lhs.peer != rhs.peer {
                return false
            }
            if lhs.avatarPeer != rhs.avatarPeer {
                return false
            }
            if lhs.threadInfo != rhs.threadInfo {
                return false
            }
            if lhs.hasUnseenMentions != rhs.hasUnseenMentions {
                return false
            }
            if lhs.hasUnseenReactions != rhs.hasUnseenReactions {
                return false
            }
            if lhs.hasUnseenPollVotes != rhs.hasUnseenPollVotes {
                return false
            }
            if let lhsInputActivities = lhs.inputActivities, let rhsInputActivities = rhs.inputActivities {
                if lhsInputActivities.count != rhsInputActivities.count {
                    return false
                }
                for i in 0 ..< lhsInputActivities.count {
                    if lhsInputActivities[i].0 != rhsInputActivities[i].0 {
                        return false
                    }
                    if lhsInputActivities[i].1 != rhsInputActivities[i].1 {
                        return false
                    }
                }
            } else if (lhs.inputActivities != nil) != (rhs.inputActivities != nil) {
                return false
            }
            if lhs.promoInfo != rhs.promoInfo {
                return false
            }
            if lhs.hasFailedMessages != rhs.hasFailedMessages {
                return false
            }
            if lhs.isContact != rhs.isContact {
                return false
            }
            if lhs.autoremoveTimeout != rhs.autoremoveTimeout {
                return false
            }
            if lhs.forumTopicData != rhs.forumTopicData {
                return false
            }
            if lhs.topForumTopicItems != rhs.topForumTopicItems {
                return false
            }
            if lhs.revealed != rhs.revealed {
                return false
            }
            if lhs.storyState != rhs.storyState {
                return false
            }
            if lhs.requiresPremiumForMessaging != rhs.requiresPremiumForMessaging {
                return false
            }
            if lhs.displayAsTopicList != rhs.displayAsTopicList {
                return false
            }
            return true
        }
    }
    
    public struct ContactEntryData: Equatable {
        public internal(set) var presentationData: ChatListPresentationData
        public internal(set) var peer: EnginePeer
        public internal(set) var presence: EnginePeer.Presence
        
        init(presentationData: ChatListPresentationData, peer: EnginePeer, presence: EnginePeer.Presence) {
            self.presentationData = presentationData
            self.peer = peer
            self.presence = presence
        }
        
        public static func ==(lhs: ContactEntryData, rhs: ContactEntryData) -> Bool {
            if lhs.presentationData !== rhs.presentationData {
                return false
            }
            if lhs.peer != rhs.peer {
                return false
            }
            if lhs.presence != rhs.presence {
                return false
            }
            return true
        }
    }
    
    public struct GroupReferenceEntryData: Equatable {
        public internal(set) var index: EngineChatList.Item.Index
        public internal(set) var presentationData: ChatListPresentationData
        public internal(set) var groupId: EngineChatList.Group
        public internal(set) var peers: [EngineChatList.GroupItem.Item]
        public internal(set) var message: EngineMessage?
        public internal(set) var editing: Bool
        public internal(set) var unreadCount: Int
        public internal(set) var revealed: Bool
        public internal(set) var hiddenByDefault: Bool
        public internal(set) var appearsPinned: Bool
        public internal(set) var storyState: ChatListNodeState.StoryState?
        
        init(
            index: EngineChatList.Item.Index,
            presentationData: ChatListPresentationData,
            groupId: EngineChatList.Group,
            peers: [EngineChatList.GroupItem.Item],
            message: EngineMessage?,
            editing: Bool,
            unreadCount: Int,
            revealed: Bool,
            hiddenByDefault: Bool,
            appearsPinned: Bool,
            storyState: ChatListNodeState.StoryState?
        ) {
            self.index = index
            self.presentationData = presentationData
            self.groupId = groupId
            self.peers = peers
            self.message = message
            self.editing = editing
            self.unreadCount = unreadCount
            self.revealed = revealed
            self.hiddenByDefault = hiddenByDefault
            self.appearsPinned = appearsPinned
            self.storyState = storyState
        }
        
        public static func ==(lhs: GroupReferenceEntryData, rhs: GroupReferenceEntryData) -> Bool {
            if lhs.index != rhs.index {
                return false
            }
            if lhs.presentationData !== rhs.presentationData {
                return false
            }
            if lhs.groupId != rhs.groupId {
                return false
            }
            if lhs.peers != rhs.peers {
                return false
            }
            if lhs.message?.stableId != rhs.message?.stableId || !nagramChatListPreviewMatches(lhs.message, rhs.message) { // MARK: NAGRAM
                return false
            }
            if lhs.editing != rhs.editing {
                return false
            }
            if lhs.unreadCount != rhs.unreadCount {
                return false
            }
            if lhs.revealed != rhs.revealed {
                return false
            }
            if lhs.hiddenByDefault != rhs.hiddenByDefault {
                return false
            }
            if lhs.appearsPinned != rhs.appearsPinned {
                return false
            }
            if lhs.storyState != rhs.storyState {
                return false
            }
            
            return true
        }
    }
    
    case HeaderEntry
    case PeerEntry(PeerEntryData)
    case HoleEntry(EngineMessage.Index, theme: PresentationTheme)
    case GroupReferenceEntry(GroupReferenceEntryData)
    case ContactEntry(ContactEntryData)
    case ArchiveIntro(presentationData: ChatListPresentationData)
    case EmptyIntro(presentationData: ChatListPresentationData)
    case SectionHeader(presentationData: ChatListPresentationData, displayHide: Bool)
    case AdditionalCategory(index: Int, id: Int, title: String, image: UIImage?, appearance: ChatListNodeAdditionalCategory.Appearance, selected: Bool, presentationData: ChatListPresentationData)
    case TopPeer(index: Int, peer: ChatListNodeTopPeer)
    
    public var sortIndex: ChatListNodeEntrySortIndex {
        switch self {
        case .HeaderEntry:
            return .index(.chatList(.absoluteUpperBound))
        case let .PeerEntry(peerEntry):
            return .index(peerEntry.index)
        case let .HoleEntry(holeIndex, _):
            return .index(.chatList(EngineChatList.Item.Index.ChatList(pinningIndex: nil, messageIndex: holeIndex)))
        case let .GroupReferenceEntry(groupReferenceEntry):
            return .index(groupReferenceEntry.index)
        case let .ContactEntry(contactEntry):
            return .contact(id: contactEntry.peer.id, presence: contactEntry.presence)
        case .ArchiveIntro:
            return .index(.chatList(EngineChatList.Item.Index.ChatList.absoluteUpperBound.successor))
        case .EmptyIntro:
            return .index(.chatList(EngineChatList.Item.Index.ChatList.absoluteUpperBound.successor))
        case .SectionHeader:
            return .sectionHeader
        case let .AdditionalCategory(index, _, _, _, _, _, _):
            return .additionalCategory(index)
        case let .TopPeer(index, _):
            return .topPeer(index)
        }
    }
    
    public var stableId: ChatListNodeEntryId {
        switch self {
        case .HeaderEntry:
            return .Header
        case let .PeerEntry(peerEntry):
            if peerEntry.isSideListAllThreadsItem {
                return .SideListAllThreads
            }
            switch peerEntry.index {
            case let .chatList(index):
                return .PeerId(index.messageIndex.id.peerId.toInt64())
            case let .forum(_, _, threadId, _, _):
                return .ThreadId(threadId)
            }
        case let .HoleEntry(holeIndex, _):
            return .Hole(Int64(holeIndex.id.id))
        case let .GroupReferenceEntry(groupReferenceEntry):
            return .GroupId(groupReferenceEntry.groupId)
        case let .ContactEntry(contactEntry):
            return .ContactId(contactEntry.peer.id)
        case .ArchiveIntro:
            return .ArchiveIntro
        case .EmptyIntro:
            return .EmptyIntro
        case .SectionHeader:
            return .SectionHeader
        case let .AdditionalCategory(_, id, _, _, _, _, _):
            return .additionalCategory(id)
        case let .TopPeer(_, peer):
            return .TopPeer(peer.selectedPeer.id)
        }
    }
    
    public static func <(lhs: ChatListNodeEntry, rhs: ChatListNodeEntry) -> Bool {
        return lhs.sortIndex < rhs.sortIndex
    }
    
    public static func ==(lhs: ChatListNodeEntry, rhs: ChatListNodeEntry) -> Bool {
        switch lhs {
            case .HeaderEntry:
                if case .HeaderEntry = rhs {
                    return true
                } else {
                    return false
                }
            case let .PeerEntry(peerEntry):
                if case .PeerEntry(peerEntry) = rhs {
                    return true
                } else {
                    return false
                }
            case let .HoleEntry(lhsHole, lhsTheme):
                switch rhs {
                    case let .HoleEntry(rhsHole, rhsTheme):
                        return lhsHole == rhsHole && lhsTheme === rhsTheme
                    default:
                        return false
                }
            case let .GroupReferenceEntry(groupReferenceEntry):
                if case .GroupReferenceEntry(groupReferenceEntry) = rhs {
                    return true
                } else {
                    return false
                }
            case let .ContactEntry(contactEntry):
                if case .ContactEntry(contactEntry) = rhs {
                    return true
                } else {
                    return false
                }
            case let .ArchiveIntro(lhsPresentationData):
                if case let .ArchiveIntro(rhsPresentationData) = rhs {
                    if lhsPresentationData !== rhsPresentationData {
                        return false
                    }
                    return true
                } else {
                    return false
                }
            case let .EmptyIntro(lhsPresentationData):
                if case let .EmptyIntro(rhsPresentationData) = rhs {
                    if lhsPresentationData !== rhsPresentationData {
                        return false
                    }
                    return true
                } else {
                    return false
                }
            case let .SectionHeader(lhsPresentationData, lhsDisplayHide):
                if case let .SectionHeader(rhsPresentationData, rhsDisplayHide) = rhs {
                    if lhsPresentationData !== rhsPresentationData {
                        return false
                    }
                    if lhsDisplayHide != rhsDisplayHide {
                        return false
                    }
                    return true
                } else {
                    return false
                }
            case let .AdditionalCategory(lhsIndex, lhsId, lhsTitle, lhsImage, lhsAppearance, lhsSelected, lhsPresentationData):
                if case let .AdditionalCategory(rhsIndex, rhsId, rhsTitle, rhsImage, rhsAppearance, rhsSelected, rhsPresentationData) = rhs {
                    if lhsIndex != rhsIndex {
                        return false
                    }
                    if lhsId != rhsId {
                        return false
                    }
                    if lhsTitle != rhsTitle {
                        return false
                    }
                    if lhsImage !== rhsImage {
                        return false
                    }
                    if lhsAppearance != rhsAppearance {
                        return false
                    }
                    if lhsSelected != rhsSelected {
                        return false
                    }
                    if lhsPresentationData !== rhsPresentationData {
                        return false
                    }
                    return true
                } else {
                    return false
                }
            case let .TopPeer(index, peer):
                if case .TopPeer(index, peer) = rhs {
                    return true
                } else {
                    return false
                }
        }
    }
}

private func offsetPinnedIndex(_ index: EngineChatList.Item.Index, offset: UInt16) -> EngineChatList.Item.Index {
    if case let .chatList(index) = index, let pinningIndex = index.pinningIndex {
        return .chatList(EngineChatList.Item.Index.ChatList(pinningIndex: pinningIndex + offset, messageIndex: index.messageIndex))
    } else {
        return index
    }
}

public struct ChatListContactPeer {
    public var peer: EnginePeer
    public var presence: EnginePeer.Presence
    
    public init(peer: EnginePeer, presence: EnginePeer.Presence) {
        self.peer = peer
        self.presence = presence
    }
}

// MARK: NAGRAM — locally replaced text and spoiler ranges share the stored message's stable version.
func nagramChatListPreviewMatches(_ lhs: EngineMessage?, _ rhs: EngineMessage?) -> Bool {
    if lhs?._asMessage() === rhs?._asMessage() {
        return true
    }
    return lhs?.stableVersion == rhs?.stableVersion && lhs?.text == rhs?.text && lhs?.textEntitiesAttribute?.entities == rhs?.textEntitiesAttribute?.entities
}

// MARK: NAGRAM — 对话列表预览复用聊天内正则过滤规则，仅改展示层消息副本。
func nagramChatListMessageIsHidden(_ message: EngineMessage, peerId: EnginePeer.Id?, accountPeerId: EnginePeer.Id) -> Bool {
    let isOutgoing = !message.effectivelyIncoming(accountPeerId)
    guard let matcher = NagramSettings.shared.regexFilterMatcher(peerId: peerId?.toInt64(), isOutgoing: isOutgoing) else {
        return false
    }
    return matcher.isHidden(text: message._asMessage().nagramRegexFilterText, authorPeerId: message.author?.id.id._internalGetInt64Value())
}

private func nagramFilteredChatListMessages(_ messages: [EngineMessage], peerId: EnginePeer.Id?, accountPeerId: EnginePeer.Id, presentationData: ChatListPresentationData) -> [EngineMessage] {
    let incomingMatcher = NagramSettings.shared.regexFilterMatcher(peerId: peerId?.toInt64(), isOutgoing: false)
    let outgoingMatcher = NagramSettings.shared.regexFilterMatcher(peerId: peerId?.toInt64(), isOutgoing: true)
    guard incomingMatcher != nil || outgoingMatcher != nil else {
        return messages
    }
    
    return messages.compactMap { engineMessage -> EngineMessage? in
        guard let nagramRegexFilterMatcher = engineMessage.effectivelyIncoming(accountPeerId) ? incomingMatcher : outgoingMatcher else {
            return engineMessage
        }
        var message = engineMessage._asMessage()
        // A rich message's text is in its blocks: it can be hidden, but its text is not rewritten.
        let isRichMessage = message.text.isEmpty && message.richText != nil
        switch nagramRegexFilterMatcher.apply(to: message.nagramRegexFilterText, authorPeerId: message.author?.id.id._internalGetInt64Value()) {
        case .hidden:
            return nil
        case .contentHidden:
            let text = ngI18n("Nagram.RegexFilters.ContentHidden", presentationData.strings.baseLanguageCode)
            let attributes = message.attributes.filter { !($0 is TextEntitiesMessageAttribute) && !($0 is RichTextMessageAttribute) }
            message = message.withUpdatedText(text).withUpdatedAttributes(attributes)
        case let .visible(text, spoilerRanges):
            if !isRichMessage && (text != message.text || !spoilerRanges.isEmpty) {
                let attributes = message.attributes.filter { !($0 is TextEntitiesMessageAttribute) }
                var textEntities: [MessageTextEntity] = []
                if text == message.text {
                    for attribute in message.attributes {
                        if let attribute = attribute as? TextEntitiesMessageAttribute {
                            textEntities = attribute.entities
                            break
                        }
                    }
                }
                for range in spoilerRanges {
                    textEntities.append(MessageTextEntity(range: range, type: .Spoiler))
                }
                let updatedAttributes: [EngineMessage.Attribute]
                if textEntities.isEmpty {
                    updatedAttributes = attributes
                } else {
                    updatedAttributes = attributes + [TextEntitiesMessageAttribute(entities: textEntities)]
                }
                message = message.withUpdatedText(text).withUpdatedAttributes(updatedAttributes)
            }
        }
        return EngineMessage(message)
    }
}

// MARK: NAGRAM — 只在当前列表条目已知的未读消息都被 hide 规则过滤时隐藏角标，避免吞掉仍可见的旧未读。
private func nagramShouldIgnoreRegexFilteredUnreadBadge(messages: [EngineMessage], readState: EnginePeerReadCounters?, peerId: EnginePeer.Id?, accountPeerId: EnginePeer.Id) -> Bool {
    guard let readState, readState.count > 0 else {
        return false
    }
    guard let nagramRegexFilterMatcher = NagramSettings.shared.regexFilterMatcher(peerId: peerId?.toInt64(), isOutgoing: false) else {
        return false
    }

    var hiddenUnreadCount: Int32 = 0
    for message in messages {
        if let peerId, message.id.peerId != peerId {
            continue
        }
        guard message.effectivelyIncoming(accountPeerId) else {
            continue
        }
        guard !readState.isIncomingMessageIndexRead(message.index) else {
            continue
        }
        if nagramRegexFilterMatcher.isHidden(text: message._asMessage().nagramRegexFilterText, authorPeerId: message.author?.id.id._internalGetInt64Value()) {
            hiddenUnreadCount += 1
        }
    }
    return hiddenUnreadCount > 0 && hiddenUnreadCount >= readState.count
}

/// Whether a chat-list item is pinned; false for an item not in the view.
private func chatListItemIsPinned(_ item: EngineChatList.Item?) -> Bool {
    if let item, case let .chatList(index) = item.index {
        return index.pinningIndex != nil
    }
    return false
}

public func chatListNodeEntriesForView(view: EngineChatList, state: ChatListNodeState, savedMessagesPeer: EnginePeer?, foundPeers: [(EnginePeer, EnginePeer?)], hideArchivedFolderByDefault: Bool, displayArchiveIntro: Bool, archiveGroupItem: EngineChatList.GroupItem? = nil, mode: ChatListNodeMode, chatListLocation: ChatListControllerLocation, contacts: [ChatListContactPeer], accountPeerId: EnginePeer.Id, isMainTab: Bool, showArchiveInFolders: Bool = false, peerRemarks: [Int64: String] = [:], hasRegexRules: Bool = true) -> (entries: [ChatListNodeEntry], loading: Bool) { // MARK: NAGRAM
    // MARK: NAGRAM — every row that previews a message, including pinned picker destinations and the archive.
    func previewMessages(_ messages: [EngineMessage], peerId: EnginePeer.Id?) -> [EngineMessage] {
        guard hasRegexRules, !messages.isEmpty else {
            return messages
        }
        return nagramFilteredChatListMessages(messages, peerId: peerId, accountPeerId: accountPeerId, presentationData: state.presentationData)
    }

    func ignoresUnreadBadge(_ messages: [EngineMessage], readState: EnginePeerReadCounters?, peerId: EnginePeer.Id?) -> Bool {
        return hasRegexRules && nagramShouldIgnoreRegexFilteredUnreadBadge(messages: messages, readState: readState, peerId: peerId, accountPeerId: accountPeerId)
    }

    var groupItems = view.groupItems
    let hasArchiveGroup = { () -> Bool in
        return groupItems.contains(where: { $0.id == .archive })
    }
    let appendArchiveGroup = { (item: EngineChatList.GroupItem?) in
        groupItems.append(item ?? EngineChatList.GroupItem(
            id: .archive,
            topMessage: nil,
            items: [],
            unreadCount: 0
        ))
    }
    if !isMainTab && showArchiveInFolders && (archiveGroupItem != nil || state.archiveStoryState != nil), case .chatList(.root) = chatListLocation, case .chatList = mode, !hasArchiveGroup() {
        appendArchiveGroup(archiveGroupItem)
    }
    if isMainTab && state.archiveStoryState != nil && groupItems.isEmpty {
        appendArchiveGroup(nil)
    }
    
    var result: [ChatListNodeEntry] = []
    
    var hasContacts = false
    if !view.hasEarlier {
        var existingPeerIds = Set<EnginePeer.Id>()
        for item in view.items {
            existingPeerIds.insert(item.renderedPeer.peerId)
        }
        
        for contact in contacts {
            if existingPeerIds.contains(contact.peer.id) {
                continue
            }
            result.append(.ContactEntry(ChatListNodeEntry.ContactEntryData(
                presentationData: state.presentationData,
                peer: contact.peer,
                presence: contact.presence
            )))
            hasContacts = true
        }
        if hasContacts {
            result.append(.SectionHeader(presentationData: state.presentationData, displayHide: !view.items.isEmpty))
        }
    }
    
    var pinnedIndexOffset: UInt16 = 0
    
    if !view.hasLater, case .chatList = mode {
        var groupEntryCount = 0
        for _ in groupItems {
            groupEntryCount += 1
        }
        pinnedIndexOffset += UInt16(groupEntryCount)
    }
    
    let filteredAdditionalItemEntries = view.additionalItems.filter { item -> Bool in
        return item.item.renderedPeer.peerId != state.hiddenPsaPeerId
    }
    
    var foundPeerIds = Set<EnginePeer.Id>()
    for peer in foundPeers {
        foundPeerIds.insert(peer.0.id)
    }
    
    if !view.hasLater && savedMessagesPeer == nil {
        pinnedIndexOffset += UInt16(filteredAdditionalItemEntries.count)
    }
    
    var hiddenGeneralThread: ChatListNodeEntry?
    
    var hasPinned = false
    
    // MARK: NAGRAM — 本地置顶的会话在 Postbox 视图里还会以未置顶身份出现一次；
    // 同一会话也可能同时是服务端置顶。每个会话只保留 pinningIndex 最小的那一条。
    var nagramPinnedIndexByPeerId: [EnginePeer.Id: UInt16] = [:]
    for entry in view.items {
        if case let .chatList(index) = entry.index, let pinningIndex = index.pinningIndex {
            let entryPeerId = index.messageIndex.id.peerId
            if let current = nagramPinnedIndexByPeerId[entryPeerId] {
                nagramPinnedIndexByPeerId[entryPeerId] = min(current, pinningIndex)
            } else {
                nagramPinnedIndexByPeerId[entryPeerId] = pinningIndex
            }
        }
    }
    
    // The chats a picker lists first (`savedMessagesPeer`, `foundPeers`), when they are in the view: their rows show the
    // chat's last message, unread and mute state and whether it is pinned (not its draft or typing).
    var savedMessagesItem: EngineChatList.Item?
    var foundPeerItems: [EnginePeer.Id: EngineChatList.Item] = [:]
    
    loop: for entry in view.items {
        var peerId: EnginePeer.Id?
        var threadId: Int64?
        var activityItemId: ChatListNodePeerInputActivities.ItemId?
        if case let .chatList(index) = entry.index {
            if let keptPinningIndex = nagramPinnedIndexByPeerId[index.messageIndex.id.peerId], index.pinningIndex != keptPinningIndex {
                continue loop
            }
            peerId = index.messageIndex.id.peerId
            activityItemId = ChatListNodePeerInputActivities.ItemId(peerId: index.messageIndex.id.peerId, threadId: nil)
        } else if case let .forum(_, _, threadIdValue, _, _) = entry.index, case let .forum(peerIdValue) = chatListLocation {
            peerId = peerIdValue
            activityItemId = ChatListNodePeerInputActivities.ItemId(peerId: peerIdValue, threadId: threadIdValue)
            threadId = threadIdValue
        }
        
        if let savedMessagesPeer = savedMessagesPeer, let peerId = peerId, savedMessagesPeer.id == peerId || foundPeerIds.contains(peerId) {
            if threadId == nil {
                if savedMessagesPeer.id == peerId {
                    savedMessagesItem = entry
                } else {
                    foundPeerItems[peerId] = entry
                }
            }
            continue loop
        }
        if let peerId = peerId, state.pendingRemovalItemIds.contains(ChatListNodeState.ItemId(peerId: peerId, threadId: threadId)) {
            continue loop
        }
        var updatedMessages = entry.messages
        var updatedCombinedReadState = entry.readCounters
        if let peerId = peerId, state.pendingClearHistoryPeerIds.contains(ChatListNodeState.ItemId(peerId: peerId, threadId: threadId)) {
            updatedMessages = []
            updatedCombinedReadState = nil
        }
        let nagramMessagePeerId: EnginePeer.Id?
        if let peer = entry.renderedPeer.peer, case .community = peer {
            nagramMessagePeerId = updatedMessages.last?.id.peerId ?? peerId
        } else {
            nagramMessagePeerId = peerId ?? updatedMessages.last?.id.peerId
        }
        let nagramIgnoreUnreadBadge = ignoresUnreadBadge(updatedMessages, readState: updatedCombinedReadState, peerId: nagramMessagePeerId) // MARK: NAGRAM — 聚合会话按来源会话应用过滤规则
        // MARK: NAGRAM — hide 规则把预览消息全部过滤掉时，条目会退化成"空会话"，
        // ChatListItem.selected 会走 peerSelected（该路径恒 activateInput=true）导致进入聊天时误弹键盘。
        var nagramSuppressActivateInput = false
        if !updatedMessages.isEmpty {
            updatedMessages = previewMessages(updatedMessages, peerId: nagramMessagePeerId)
            nagramSuppressActivateInput = updatedMessages.isEmpty // MARK: NAGRAM
        }

        var draftState: ChatListItemContent.DraftState?
        if let draft = entry.draft {
            draftState = ChatListItemContent.DraftState(draft: draft)
        }
                
        var hasActiveRevealControls = false
        if let peerId {
            hasActiveRevealControls = ChatListNodeState.ItemId(peerId: peerId, threadId: threadId) == state.peerIdWithRevealedOptions
        }
        var inputActivities: [(EnginePeer, PeerInputActivity)]?
        if let activityItemId {
            inputActivities = state.peerInputActivities?.activities[activityItemId]
        }
        
        var isSelected = false
        if let threadId, threadId != 0 {
            isSelected = state.selectedThreadIds.contains(threadId)
        } else if let peerId {
            isSelected = state.selectedPeerIds.contains(peerId)
        }
        
        var threadInfo: ChatListItemContent.ThreadInfo?
        if let threadData = entry.threadData, let threadId {
            threadInfo = ChatListItemContent.ThreadInfo(id: threadId, info: threadData.info, isOwnedByMe: threadData.isOwnedByMe, isClosed: threadData.isClosed, isHidden: threadData.isHidden, threadPeer: nil)
        }
        
        switch entry.index {
        case let .chatList(chatList):
            if chatList.pinningIndex != nil {
                hasPinned = true
            }
        case let .forum(pinnedIndex, _, _, _, _):
            if case .index = pinnedIndex {
                hasPinned = true
            }
        }

        var peerEntryData = ChatListNodeEntry.PeerEntryData(
            index: offsetPinnedIndex(entry.index, offset: pinnedIndexOffset),
            presentationData: state.presentationData,
            messages: updatedMessages,
            readState: updatedCombinedReadState,
            nagramIgnoreUnreadBadge: nagramIgnoreUnreadBadge,
            nagramPeerRemark: threadInfo == nil ? entry.renderedPeer.peer?.nagramPeerRemark(in: peerRemarks) : nil, // MARK: NAGRAM
            nagramSuppressActivateInput: nagramSuppressActivateInput,
            isRemovedFromTotalUnreadCount: entry.isMuted,
            draftState: draftState,
            mediaDraftContentType: entry.mediaDraftContentType,
            peer: entry.renderedPeer,
            threadInfo: threadInfo,
            presence: entry.presence,
            hasUnseenMentions: entry.hasUnseenMentions,
            hasUnseenReactions: entry.hasUnseenReactions,
            hasUnseenPollVotes: entry.hasUnseenPollVotes,
            editing: state.editing,
            hasActiveRevealControls: hasActiveRevealControls,
            selected: isSelected,
            inputActivities: inputActivities,
            promoInfo: nil,
            hasFailedMessages: entry.hasFailed,
            isContact: entry.isContact,
            autoremoveTimeout: entry.autoremoveTimeout,
            forumTopicData: entry.forumTopicData,
            topForumTopicItems: entry.topForumTopicItems,
            revealed: threadId == 1 && (state.hiddenItemShouldBeTemporaryRevealed || state.editing),
            storyState: entry.renderedPeer.peerId == accountPeerId ? nil : entry.storyStats.flatMap { stats -> ChatListNodeState.StoryState in
                return ChatListNodeState.StoryState(
                    stats: stats,
                    hasUnseenCloseFriends: stats.hasUnseenCloseFriends
                )
            },
            requiresPremiumForMessaging: entry.isPremiumRequiredToMessage,
            displayAsTopicList: entry.displayAsTopicList
        )
        peerEntryData.isSpam = entry.isSpam
        let entry: ChatListNodeEntry = .PeerEntry(peerEntryData)
        
        if let threadInfo, threadInfo.isHidden {
            hiddenGeneralThread = entry
        } else {
            result.append(entry)
        }
    }
    
    if let hiddenGeneralThread {
        result.append(hiddenGeneralThread)
    }
    
    if !view.hasLater {
        var pinningIndex: UInt16 = UInt16(pinnedIndexOffset == 0 ? 0 : (pinnedIndexOffset - 1))
        
        if let savedMessagesPeer = savedMessagesPeer {
            if !foundPeers.isEmpty {
                var foundPinningIndex: UInt16 = UInt16(foundPeers.count)
                for peer in foundPeers.reversed() {
                    var peers: [EnginePeer.Id: EnginePeer] = [peer.0.id: peer.0]
                    if let chatPeer = peer.1 {
                        peers[chatPeer.id] = chatPeer
                    }
                    
                    // MARK: NAGRAM — Selecting a peer from search adds it above the other forwarding destinations.
                    let renderedPeer = EngineRenderedPeer(peerId: peer.0.id, peers: peers, associatedMedia: [:])
                    let messageIndex = EngineMessage.Index(id: EngineMessage.Id(peerId: peer.0.id, namespace: 0, id: 0), timestamp: 1)
                    let foundPeerItem = foundPeerItems[peer.0.id]
                    let messages = foundPeerItem?.messages ?? []
                    let previewPeerId: EnginePeer.Id
                    if case .community = renderedPeer.peer {
                        previewPeerId = messages.last?.id.peerId ?? peer.0.id
                    } else {
                        previewPeerId = peer.0.id
                    }
                    var foundPeerEntry = ChatListNodeEntry.PeerEntryData(
                        index: .chatList(EngineChatList.Item.Index.ChatList(pinningIndex: foundPinningIndex, messageIndex: messageIndex)),
                        presentationData: state.presentationData,
                        messages: previewMessages(messages, peerId: previewPeerId),
                        readState: foundPeerItem?.readCounters,
                        nagramIgnoreUnreadBadge: ignoresUnreadBadge(messages, readState: foundPeerItem?.readCounters, peerId: previewPeerId),
                        nagramPeerRemark: renderedPeer.peer?.nagramPeerRemark(in: peerRemarks),
                        isRemovedFromTotalUnreadCount: foundPeerItem?.isMuted ?? false,
                        draftState: nil,
                        mediaDraftContentType: foundPeerItem?.mediaDraftContentType,
                        peer: renderedPeer,
                        threadInfo: nil,
                        presence: foundPeerItem?.presence,
                        hasUnseenMentions: foundPeerItem?.hasUnseenMentions ?? false,
                        hasUnseenReactions: foundPeerItem?.hasUnseenReactions ?? false,
                        hasUnseenPollVotes: foundPeerItem?.hasUnseenPollVotes ?? false,
                        editing: state.editing,
                        hasActiveRevealControls: false,
                        selected: state.selectedPeerIds.contains(peer.0.id),
                        inputActivities: nil,
                        promoInfo: nil,
                        hasFailedMessages: foundPeerItem?.hasFailed ?? false,
                        isContact: foundPeerItem?.isContact ?? false,
                        autoremoveTimeout: foundPeerItem?.autoremoveTimeout,
                        forumTopicData: foundPeerItem?.forumTopicData,
                        topForumTopicItems: [],
                        revealed: false,
                        storyState: nil,
                        requiresPremiumForMessaging: false,
                        displayAsTopicList: false
                    )
                    foundPeerEntry.displaysAsPinned = chatListItemIsPinned(foundPeerItem)
                    result.append(.PeerEntry(foundPeerEntry))
                    if foundPinningIndex != 0 {
                        foundPinningIndex -= 1
                        hasPinned = true
                    }
                }
            }
            
            let savedMessages = savedMessagesItem?.messages ?? [] // MARK: NAGRAM
            var savedMessagesEntry = ChatListNodeEntry.PeerEntryData(
                index: .chatList(EngineChatList.Item.Index.ChatList.absoluteUpperBound.predecessor),
                presentationData: state.presentationData,
                messages: previewMessages(savedMessages, peerId: savedMessagesPeer.id),
                readState: savedMessagesItem?.readCounters,
                nagramIgnoreUnreadBadge: ignoresUnreadBadge(savedMessages, readState: savedMessagesItem?.readCounters, peerId: savedMessagesPeer.id),
                isRemovedFromTotalUnreadCount: savedMessagesItem?.isMuted ?? false,
                draftState: nil,
                mediaDraftContentType: savedMessagesItem?.mediaDraftContentType,
                peer: EngineRenderedPeer(peerId: savedMessagesPeer.id, peers: [savedMessagesPeer.id: savedMessagesPeer], associatedMedia: [:]),
                threadInfo: nil,
                presence: nil,
                hasUnseenMentions: savedMessagesItem?.hasUnseenMentions ?? false,
                hasUnseenReactions: savedMessagesItem?.hasUnseenReactions ?? false,
                hasUnseenPollVotes: savedMessagesItem?.hasUnseenPollVotes ?? false,
                editing: state.editing,
                hasActiveRevealControls: false,
                selected: state.selectedPeerIds.contains(savedMessagesPeer.id),
                inputActivities: nil,
                promoInfo: nil,
                hasFailedMessages: savedMessagesItem?.hasFailed ?? false,
                isContact: false,
                autoremoveTimeout: nil,
                forumTopicData: nil,
                topForumTopicItems: [],
                revealed: false,
                storyState: nil,
                requiresPremiumForMessaging: false,
                displayAsTopicList: false
            )
            savedMessagesEntry.displaysAsPinned = chatListItemIsPinned(savedMessagesItem)
            result.append(.PeerEntry(savedMessagesEntry))
        } else {
            if !filteredAdditionalItemEntries.isEmpty {
                for item in filteredAdditionalItemEntries.reversed() {
                    guard case let .chatList(index) = item.item.index else {
                        continue
                    }
                    
                    let promoInfo: ChatListNodeEntryPromoInfo
                    switch item.promoInfo.content {
                    case .proxy where NagramSettings.shared.hideSponsoredMessages: // MARK: NAGRAM — 已缓存的代理赞助频道入口也要隐藏。
                        continue
                    case .proxy:
                        promoInfo = .proxy
                    case let .psa(type, message):
                        promoInfo = .psa(type: type, message: message)
                    }
                    let draftState = item.item.draft.flatMap(ChatListItemContent.DraftState.init)
                    
                    let peerId = index.messageIndex.id.peerId
                    let isSelected = state.selectedPeerIds.contains(peerId)
                    let nagramIgnoreUnreadBadge = ignoresUnreadBadge(item.item.messages, readState: item.item.readCounters, peerId: peerId)
                    let nagramFilteredMessages = previewMessages(item.item.messages, peerId: peerId) // MARK: NAGRAM
                    
                    var threadId: Int64 = 0
                    switch item.item.index {
                    case let .forum(_, _, threadIdValue, _, _):
                        threadId = threadIdValue
                    default:
                        break
                    }
                    result.append(.PeerEntry(ChatListNodeEntry.PeerEntryData(
                        index: .chatList(EngineChatList.Item.Index.ChatList(pinningIndex: pinningIndex, messageIndex: index.messageIndex)),
                        presentationData: state.presentationData,
                        messages: nagramFilteredMessages,
                        readState: item.item.readCounters,
                        nagramIgnoreUnreadBadge: nagramIgnoreUnreadBadge,
                        nagramPeerRemark: item.item.renderedPeer.peer?.nagramPeerRemark(in: peerRemarks), // MARK: NAGRAM
                        nagramSuppressActivateInput: !item.item.messages.isEmpty && nagramFilteredMessages.isEmpty, // MARK: NAGRAM
                        isRemovedFromTotalUnreadCount: item.item.isMuted,
                        draftState: draftState,
                        mediaDraftContentType: item.item.mediaDraftContentType,
                        peer: item.item.renderedPeer,
                        threadInfo: item.item.threadData.flatMap {
                            return ChatListItemContent.ThreadInfo(id: threadId, info: $0.info, isOwnedByMe: $0.isOwnedByMe, isClosed: $0.isClosed, isHidden: $0.isHidden, threadPeer: nil)
                        },
                        presence: item.item.presence,
                        hasUnseenMentions: item.item.hasUnseenMentions,
                        hasUnseenReactions: item.item.hasUnseenReactions,
                        hasUnseenPollVotes: item.item.hasUnseenPollVotes,
                        editing: state.editing,
                        hasActiveRevealControls: ChatListNodeState.ItemId(peerId: peerId, threadId: threadId) == state.peerIdWithRevealedOptions,
                        selected: isSelected,
                        inputActivities: state.peerInputActivities?.activities[ChatListNodePeerInputActivities.ItemId(peerId: peerId, threadId: nil)],
                        promoInfo: promoInfo,
                        hasFailedMessages: item.item.hasFailed,
                        isContact: item.item.isContact,
                        autoremoveTimeout: item.item.autoremoveTimeout,
                        forumTopicData: item.item.forumTopicData,
                        topForumTopicItems: item.item.topForumTopicItems,
                        revealed: state.hiddenItemShouldBeTemporaryRevealed || state.editing,
                        storyState: nil,
                        requiresPremiumForMessaging: false,
                        displayAsTopicList: false
                    )))
                    if pinningIndex != 0 {
                        pinningIndex -= 1
                        hasPinned = true
                    }
                }
            }
        }
        
        if !view.hasLater, case .chatList = mode {
            for groupReference in groupItems {
                let messageIndex = EngineMessage.Index(id: EngineMessage.Id(peerId: EnginePeer.Id(0), namespace: 0, id: 0), timestamp: 1)
                var mappedStoryState: ChatListNodeState.StoryState?
                if let archiveStoryState = state.archiveStoryState {
                    mappedStoryState = archiveStoryState
                }
                result.append(.GroupReferenceEntry(ChatListNodeEntry.GroupReferenceEntryData(
                    index: .chatList(EngineChatList.Item.Index.ChatList(pinningIndex: pinningIndex, messageIndex: messageIndex)),
                    presentationData: state.presentationData,
                    groupId: groupReference.id,
                    peers: groupReference.items,
                    message: groupReference.topMessage.flatMap { message in // MARK: NAGRAM
                        return previewMessages([message], peerId: message.id.peerId).first
                    },
                    editing: state.editing,
                    unreadCount: groupReference.unreadCount,
                    revealed: state.hiddenItemShouldBeTemporaryRevealed,
                    hiddenByDefault: hideArchivedFolderByDefault,
                    appearsPinned: hasPinned,
                    storyState: mappedStoryState
                )))
                if pinningIndex != 0 {
                    pinningIndex -= 1
                    hasPinned = true
                }
            }
            
            if displayArchiveIntro {
                //result.append(.ArchiveIntro(presentationData: state.presentationData))
            } else if !contacts.isEmpty && !result.contains(where: { entry in
                if case .PeerEntry = entry {
                    return true
                } else {
                    return false
                }
            }) {
                result.append(.EmptyIntro(presentationData: state.presentationData))
            }
            
            result.append(.HeaderEntry)
        }
        
        if !view.hasLater {
            if case let .peers(_, _, additionalCategories, topPeers, _, _, _) = mode {
                var index = 0
                for category in additionalCategories.reversed() {
                    result.append(.AdditionalCategory(index: index, id: category.id, title: category.title, image: category.icon, appearance: category.appearance, selected: state.selectedAdditionalCategoryIds.contains(category.id), presentationData: state.presentationData))
                    index += 1
                }
                
                index = 0
                for topPeer in topPeers.reversed() {
                    result.append(.TopPeer(index: index, peer: topPeer))
                    index += 1
                }
            } else if case let .peerType(types, hasCreate, _, _) = mode, !result.isEmpty && hasCreate {
                for type in types {
                    switch type {
                    case .group:
                        result.append(.AdditionalCategory(index: 0, id: 0, title: state.presentationData.strings.RequestPeer_CreateNewGroup, image: PresentationResourcesItemList.createGroupIcon(state.presentationData.theme), appearance: .action, selected: false, presentationData: state.presentationData))
                    case .channel:
                        result.append(.AdditionalCategory(index: 0, id: 0, title: state.presentationData.strings.RequestPeer_CreateNewChannel, image: PresentationResourcesItemList.createGroupIcon(state.presentationData.theme), appearance: .action, selected: false, presentationData: state.presentationData))
                    default:
                        break
                    }
                }
            }
        }
    }

    if result.count >= 1, case .HoleEntry = result[result.count - 1] {
        return ([.HeaderEntry], true)
    } else if result.count == 1, case .HoleEntry = result[0] {
        return ([.HeaderEntry], true)
    }
    return (result, view.isLoading)
}

/// The chat side list's "All Messages" row for a Saved Messages list: the parent's own chat, previewing the latest
/// message of any of its sub-chats, placed first (just below the header entry).
public func chatListSideListAllThreadsEntry(entries: [ChatListNodeEntry], parentPeer: EngineRenderedPeer) -> ChatListNodeEntry? {
    var latest: ChatListNodeEntry.PeerEntryData?
    for entry in entries {
        guard case let .PeerEntry(peerEntry) = entry, let message = peerEntry.messages.last else {
            continue
        }
        if let current = latest, let currentMessage = current.messages.last, currentMessage.index >= message.index {
            continue
        }
        latest = peerEntry
    }
    guard var data = latest else {
        return nil
    }
    data.index = .chatList(EngineChatList.Item.Index.ChatList.absoluteUpperBound.predecessor)
    data.nagramPeerRemark = nil // MARK: NAGRAM — “All Messages” has its own title.
    data.peer = parentPeer
    data.avatarPeer = nil
    data.readState = nil
    data.hasUnseenMentions = false
    data.hasUnseenReactions = false
    data.hasUnseenPollVotes = false
    data.draftState = nil
    data.mediaDraftContentType = nil
    data.inputActivities = nil
    data.editing = false
    data.hasActiveRevealControls = false
    data.selected = false
    data.storyState = nil
    data.isSideListAllThreadsItem = true
    return .PeerEntry(data)
}
