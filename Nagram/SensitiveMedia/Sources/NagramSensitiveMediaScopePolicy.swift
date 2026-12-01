import AccountContext
import Foundation
import NagramSettings
import NagramSettingsSignal
import SwiftSignalKit
import TelegramCore

public enum NagramSensitiveMediaSurface: Equatable {
    case chat
    case instantView
    case story
}

public extension TelegramMediaWebpageLoadedContent {
    var sensitiveMediaPreviewSurface: NagramSensitiveMediaSurface {
        if self.story != nil { return .story }
        return self.instantPage == nil ? .chat : .instantView
    }
}

public extension EngineMessage {
    /// A page cover rendered as a plain photo or file still follows the linked content's setting.
    func sensitiveMediaSurface(forPreview preview: EngineMedia?) -> NagramSensitiveMediaSurface {
        guard let id = preview?.id else { return .chat }
        var surface = NagramSensitiveMediaSurface.chat
        for attachment in self.media {
            if attachment.id == id { return .chat }
            if let page = attachment as? TelegramMediaWebpage, case let .Loaded(content) = page.content,
               content.image?.imageId == id || content.file?.fileId == id || content.file?.videoCover?.imageId == id {
                surface = content.sensitiveMediaPreviewSurface
            }
        }
        return surface
    }
}

/// A nil result keeps the media covered until its chat's category is known.
final class NagramSensitiveMediaScopePolicy {
    static let shared = NagramSensitiveMediaScopePolicy()
    private typealias Scopes = Set<NagramSensitiveMediaScope>
    private let selection = Promise(initializeOnFirstAccess: nagramSensitiveMediaScopesSignal())
    private let contentTypes = Promise(initializeOnFirstAccess: nagramSensitiveMediaContentTypesSignal())
    // All visible previews from one chat share one live Postbox view. The last subscriber releases it.
    private let peers = NSMapTable<NSString, Promise<Scopes>>.strongToWeakObjects()

    func includes(context: AccountContext, peerId: EnginePeer.Id?, surface: NagramSensitiveMediaSurface) -> Signal<Bool?, NoError> {
        let contentType: NagramSensitiveMediaContentType
        switch surface {
        case .chat: return self.includesChat(context: context, peerId: peerId)
        case .instantView: contentType = .instantView
        case .story: contentType = .stories
        }
        return self.contentTypes.get()
        |> map { $0.contains(contentType) }
        |> distinctUntilChanged
        |> deliverOnMainQueue
        |> mapToSignal { enabled -> Signal<Bool?, NoError> in
            guard enabled, peerId != nil else { return .single(enabled) }
            return self.includesChat(context: context, peerId: peerId)
        }
        |> distinctUntilChanged
    }

    private func includesChat(context: AccountContext, peerId: EnginePeer.Id?) -> Signal<Bool?, NoError> {
        let selection = self.selection.get() |> deliverOnMainQueue
        guard let peerId else {
            // Unattributed ordinary media retains its original all-chats behavior.
            return selection |> map { $0 == Scopes(NagramSensitiveMediaScope.allCases) } |> distinctUntilChanged
        }
        if peerId == context.account.peerId {
            return selection |> map { $0.contains(.savedMessages) } |> distinctUntilChanged
        }
        let regular: Scopes
        switch peerId.namespace {
        case Namespaces.Peer.CloudUser, Namespaces.Peer.SecretChat:
            regular = [.privateChats]
        case Namespaces.Peer.CloudGroup:
            regular = [.groups]
        default:
            // Channels and supergroups share a peer namespace.
            regular = [.groups, .channels]
        }
        let possible = regular.union([.archivedChats])
        return selection |> mapToSignal { selected -> Signal<Bool?, NoError> in
            if let included = Self.includes(possible, in: selected) {
                return .single(included)
            }
            let key = "\(context.account.id.int64):\(peerId.toInt64())" as NSString
            let chat: Promise<Scopes>
            if let existing = self.peers.object(forKey: key) {
                chat = existing
            } else {
                let updates = context.engine.data.subscribe(
                    TelegramEngine.EngineData.Item.Messages.ChatListGroup(id: peerId),
                    TelegramEngine.EngineData.Item.Peer.Peer(id: peerId)
                ) |> map { group, peer -> Scopes in
                    if group == .archive { return [.archivedChats] }
                    switch peer {
                    case .user?, .secretChat?: return [.privateChats]
                    case .legacyGroup?, .community?: return [.groups]
                    case let .channel(channel)?:
                        if case .broadcast = channel.info { return [.channels] }
                        return [.groups]
                    case nil: return regular
                    }
                }
                chat = Promise(initializeOnFirstAccess: .single(possible) |> then(updates |> deliverOnMainQueue |> distinctUntilChanged))
                self.peers.setObject(chat, forKey: key)
            }
            return chat.get() |> map { Self.includes($0, in: selected) }
        } |> distinctUntilChanged
    }

    private static func includes(_ possible: Scopes, in selected: Scopes) -> Bool? {
        if possible.isDisjoint(with: selected) { return false }
        if possible.isSubset(of: selected) { return true }
        return nil
    }
}
