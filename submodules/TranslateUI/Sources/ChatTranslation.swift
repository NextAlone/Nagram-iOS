import Foundation
import NaturalLanguage
// MARK: NAGRAM — Nagram translation provider facade.
import NagramSettings
import NagramSettingsSignal
import NagramTranslate
import SwiftSignalKit
import TelegramCore
import AccountContext
import TelegramUIPreferences

public struct ChatTranslationState: Codable, Equatable {
    enum CodingKeys: String, CodingKey {
        case baseLang
        case fromLang
        case timestamp
        case toLang
        case isEnabled
    }
    
    public let baseLang: String
    public let fromLang: String
    public let timestamp: Int32?
    public let toLang: String?
    public let isEnabled: Bool
    
    public init(
        baseLang: String,
        fromLang: String,
        timestamp: Int32?,
        toLang: String?,
        isEnabled: Bool
    ) {
        self.baseLang = baseLang
        self.fromLang = fromLang
        self.timestamp = timestamp
        self.toLang = toLang
        self.isEnabled = isEnabled
    }
    
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        
        self.baseLang = try container.decode(String.self, forKey: .baseLang)
        self.fromLang = try container.decode(String.self, forKey: .fromLang)
        self.timestamp = try container.decodeIfPresent(Int32.self, forKey: .timestamp)
        self.toLang = try container.decodeIfPresent(String.self, forKey: .toLang)
        self.isEnabled = try container.decode(Bool.self, forKey: .isEnabled)
    }
    
    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)

        try container.encode(self.baseLang, forKey: .baseLang)
        try container.encode(self.fromLang, forKey: .fromLang)
        try container.encodeIfPresent(self.timestamp, forKey: .timestamp)
        try container.encodeIfPresent(self.toLang, forKey: .toLang)
        try container.encode(self.isEnabled, forKey: .isEnabled)
    }

    public func withToLang(_ toLang: String?) -> ChatTranslationState {
        return ChatTranslationState(
            baseLang: self.baseLang,
            fromLang: self.fromLang,
            timestamp: self.timestamp,
            toLang: toLang,
            isEnabled: self.isEnabled
        )
    }
    
    public func withIsEnabled(_ isEnabled: Bool) -> ChatTranslationState {
        return ChatTranslationState(
            baseLang: self.baseLang,
            fromLang: self.fromLang,
            timestamp: self.timestamp,
            toLang: self.toLang,
            isEnabled: isEnabled
        )
    }
}

/// Whether to translate a chat and into which language: the user's choice, as opposed to the language a chat is
/// detected to be in. A peer with threads (forum topics, a discussion group's comment threads) has one choice that every
/// thread and the peer's own chat share, so enabling translation in one topic enables it in all of them; the detected
/// language stays each location's own (`ChatTranslationState.fromLang`), so a topic in an ignored language shows no
/// translation without turning it off for the others.
public struct ChatTranslationPeerChoice: Codable, Equatable {
    public let isEnabled: Bool
    public let toLang: String?
    
    public init(isEnabled: Bool, toLang: String?) {
        self.isEnabled = isEnabled
        self.toLang = toLang
    }
    
    public init(_ state: ChatTranslationState) {
        self.init(isEnabled: state.isEnabled, toLang: state.toLang)
    }
}

/// Whether a peer's locations share one `ChatTranslationPeerChoice`. A monoforum's threads are separate conversations,
/// each with a different user, so each keeps its own choice, as separate private chats do.
public func chatTranslationSharesPeerChoice(peer: EnginePeer?) -> Bool {
    if let peer, peer.isMonoForum {
        return false
    }
    return true
}

/// The choice to store for a peer that has none yet, from the state of one of its locations: translation was stored
/// per topic before the choice was shared, so a location translated then enables the whole peer.
public func chatTranslationPeerChoiceToMigrate(locationState: ChatTranslationState, peerChoice: ChatTranslationPeerChoice?) -> ChatTranslationPeerChoice? {
    if peerChoice == nil && locationState.isEnabled {
        return ChatTranslationPeerChoice(locationState)
    }
    return nil
}

/// Whether discarding a location's state (its language added to "Do not translate") discards the peer's choice too. In a
/// chat without topics the location is the whole peer, so its choice goes with it and the chat comes back untranslated,
/// as before the choice was shared; in a forum the other topics, in other languages, keep translating.
public func chatTranslationDiscardsPeerChoice(peer: EnginePeer?, threadId: Int64?) -> Bool {
    if threadId != nil {
        return false
    }
    if let peer, peer._asPeer().isForum {
        return false
    }
    return true
}

public extension ChatTranslationState {
    /// The state with the peer's choice in place of the location's own one, if the peer has a choice.
    func withPeerChoice(_ peerChoice: ChatTranslationPeerChoice?) -> ChatTranslationState {
        guard let peerChoice else {
            return self
        }
        return self.withToLang(peerChoice.toLang).withIsEnabled(peerChoice.isEnabled)
    }
}

/// A location's state under the peer's choice. When the choice's target language is the language the location is
/// detected to be in (a topic already in the language the forum is translated into), the location has nothing to
/// translate into it: it is shown untranslated, offering the base language, so its bar still lets the user translate it
/// or pick another language.
// MARK: NAGRAM — allowSameLanguage keeps mixed-language chats with explicit Nagram auto-translate enabled.
public func effectiveChatTranslationState(_ locationState: ChatTranslationState, peerChoice: ChatTranslationPeerChoice?, allowSameLanguage: Bool = false) -> ChatTranslationState {
    guard let peerChoice else {
        return locationState
    }
    let toLang = normalizeTranslationLanguage(peerChoice.toLang ?? locationState.baseLang)
    if !allowSameLanguage && toLang == normalizeTranslationLanguage(locationState.fromLang) {
        return locationState.withToLang(nil).withIsEnabled(false)
    }
    return locationState.withPeerChoice(peerChoice)
}

/// A location's state: the peer's own chat, or one of its threads.
func chatTranslationStateKey(peerId: EnginePeer.Id, threadId: Int64?) -> EngineDataBuffer {
    let key: EngineDataBuffer
    if let threadId {
        key = EngineDataBuffer(length: 16)
        key.setInt64(0, value: peerId.id._internalGetInt64Value())
        key.setInt64(8, value: threadId)
    } else {
        key = EngineDataBuffer(length: 8)
        key.setInt64(0, value: peerId.id._internalGetInt64Value())
    }
    return key
}

/// The peer's `ChatTranslationPeerChoice`, in the same collection (so resetting translation states clears it too), under
/// a key length no location's key has.
func chatTranslationPeerChoiceKey(peerId: EnginePeer.Id) -> EngineDataBuffer {
    let key = EngineDataBuffer(length: 12)
    key.setInt64(0, value: peerId.id._internalGetInt64Value())
    key.setInt32(8, value: peerId.namespace._internalGetInt32Value())
    return key
}

private func cachedChatTranslationState(engine: TelegramEngine, peerId: EnginePeer.Id, threadId: Int64?) -> Signal<ChatTranslationState?, NoError> {
    let key = chatTranslationStateKey(peerId: peerId, threadId: threadId)
    
    return engine.data.subscribe(TelegramEngine.EngineData.Item.ItemCache.Item(collectionId: ApplicationSpecificItemCacheCollectionId.translationState, id: key))
    |> map { entry -> ChatTranslationState? in
        return entry?.get(ChatTranslationState.self)
    }
}

private func updateChatTranslationState(engine: TelegramEngine, peerId: EnginePeer.Id, threadId: Int64?, state: ChatTranslationState?) -> Signal<Never, NoError> {
    let key = chatTranslationStateKey(peerId: peerId, threadId: threadId)
    
    if let state {
        return engine.itemCache.put(collectionId: ApplicationSpecificItemCacheCollectionId.translationState, id: key, item: state)
    } else {
        return engine.itemCache.remove(collectionId: ApplicationSpecificItemCacheCollectionId.translationState, id: key)
    }
}

// MARK: NAGRAM — chats where the user picked "Show Original" while per-chat auto translate is on. The choice holds until they translate again or the app restarts; without it auto translate re-enabled the state on every cache update (#I0040).
private struct NagramShowOriginalKey: Hashable {
    let accountPeerId: EnginePeer.Id
    let peerId: EnginePeer.Id
    let threadId: Int64?
}

private let nagramShowOriginalKeys = Atomic<Set<NagramShowOriginalKey>>(value: Set())

private func cachedChatTranslationPeerChoice(engine: TelegramEngine, peerId: EnginePeer.Id) -> Signal<ChatTranslationPeerChoice?, NoError> {
    return engine.data.subscribe(TelegramEngine.EngineData.Item.ItemCache.Item(collectionId: ApplicationSpecificItemCacheCollectionId.translationState, id: chatTranslationPeerChoiceKey(peerId: peerId)))
    |> map { entry -> ChatTranslationPeerChoice? in
        return entry?.get(ChatTranslationPeerChoice.self)
    }
    |> distinctUntilChanged
}

private func updateChatTranslationPeerChoice(engine: TelegramEngine, peerId: EnginePeer.Id, choice: ChatTranslationPeerChoice) -> Signal<Never, NoError> {
    return engine.itemCache.put(collectionId: ApplicationSpecificItemCacheCollectionId.translationState, id: chatTranslationPeerChoiceKey(peerId: peerId), item: choice)
}
// MARK: NAGRAM — Keep the per-chat override and Telegram's translation state in sync on both profile screens.
public func nagramSetProfileAutoTranslate(_ enabled: Bool, context: AccountContext, peerId: EnginePeer.Id, threadId: Int64?) {
    NagramSettings.shared.setAutoTranslateEnabled(enabled, accountPeerId: context.account.peerId.toInt64(), peerId: peerId.toInt64(), threadId: threadId)
    let _ = updateChatTranslationStateInteractively(engine: context.engine, peerId: peerId, threadId: threadId, { $0?.withIsEnabled(enabled) }).startStandalone()
    if enabled {
        let _ = context.engine.messages.togglePeerMessagesTranslationHidden(peerId: peerId, hidden: false).startStandalone()
        let _ = (chatTranslationState(context: context, peerId: peerId, threadId: threadId) |> take(1)).startStandalone()
    }
}

public func updateChatTranslationStateInteractively(engine: TelegramEngine, peerId: EnginePeer.Id, threadId: Int64?, _ f: @escaping (ChatTranslationState?) -> ChatTranslationState?) -> Signal<Never, NoError> {
    return engine.data.get(
        TelegramEngine.EngineData.Item.ItemCache.Item(collectionId: ApplicationSpecificItemCacheCollectionId.translationState, id: chatTranslationStateKey(peerId: peerId, threadId: threadId)),
        TelegramEngine.EngineData.Item.ItemCache.Item(collectionId: ApplicationSpecificItemCacheCollectionId.translationState, id: chatTranslationPeerChoiceKey(peerId: peerId)),
        TelegramEngine.EngineData.Item.Peer.Peer(id: peerId)
    )
    |> mapToSignal { entry, peerChoiceEntry, peer -> Signal<Never, NoError> in
        if let current = entry?.get(ChatTranslationState.self) {
            let sharesPeerChoice = chatTranslationSharesPeerChoice(peer: peer)
            let peerChoice = sharesPeerChoice ? peerChoiceEntry?.get(ChatTranslationPeerChoice.self) : nil
            // MARK: NAGRAM
            let allowSameLanguage = NagramSettings.shared.isAutoTranslateEnabled(accountPeerId: engine.account.peerId.toInt64(), peerId: peerId.toInt64(), threadId: threadId)
            let updated = f(effectiveChatTranslationState(current, peerChoice: peerChoice, allowSameLanguage: allowSameLanguage))
            // MARK: NAGRAM — record the choice before the cache update is observed.
            let showOriginalKey = NagramShowOriginalKey(accountPeerId: engine.account.peerId, peerId: peerId, threadId: threadId)
            let _ = nagramShowOriginalKeys.modify { keys in
                var keys = keys
                if let updated, !updated.isEnabled {
                    keys.insert(showOriginalKey)
                } else {
                    keys.remove(showOriginalKey)
                }
                return keys
            }
            // The choice is written first: readers take it over the location's own, so the toggle shows at once.
            if sharesPeerChoice, let updated {
                return updateChatTranslationPeerChoice(engine: engine, peerId: peerId, choice: ChatTranslationPeerChoice(updated))
                |> then(updateChatTranslationState(engine: engine, peerId: peerId, threadId: threadId, state: updated))
            } else if sharesPeerChoice, chatTranslationDiscardsPeerChoice(peer: peer, threadId: threadId) {
                // The location goes first, so that no reader sees it still enabled with no choice and migrates it back.
                return updateChatTranslationState(engine: engine, peerId: peerId, threadId: threadId, state: updated)
                |> then(engine.itemCache.remove(collectionId: ApplicationSpecificItemCacheCollectionId.translationState, id: chatTranslationPeerChoiceKey(peerId: peerId)))
            } else {
                return updateChatTranslationState(engine: engine, peerId: peerId, threadId: threadId, state: updated)
            }
        } else {
            return .never()
        }
    }
}


@available(iOS 12.0, *)
private let languageRecognizer = NLLanguageRecognizer()

// MARK: NAGRAM — skip auto-translating messages whose dominant language is already the target or an ignored language.
public func nagramShouldSkipAutoTranslatingText(stableId: UInt32, text: String, toLang: String, ignoredLanguages: Set<String> = []) -> Bool {
    guard !text.isEmpty else {
        return false
    }
    guard let language = NagramMessageLanguage.dominantLanguage(key: "\(stableId)-\(text.hashValue)", text: text) else {
        return false
    }
    let normalizedTarget = NagramMessageLanguage.normalizedTranslationLanguage(toLang)
    return language == normalizedTarget || ignoredLanguages.contains(language)
}

public func translateMessageIds(context: AccountContext, messageIds: [EngineMessage.Id], fromLang: String?, toLang: String, forceRefresh: Bool = false) -> Signal<Never, NoError> {
    // MARK: NAGRAM — route through configured provider; target language remains Telegram's native choice.
    let translationService = NagramTranslateService(context: context)
    let effectiveToLang = toLang
    let effectiveFromLang: String?
    if let fromLang, !fromLang.isEmpty, NagramMessageLanguage.normalizedTranslationLanguage(fromLang) != NagramMessageLanguage.normalizedTranslationLanguage(effectiveToLang) {
        effectiveFromLang = fromLang
    } else {
        effectiveFromLang = nil
    }
    return context.sharedContext.accountManager.sharedData(keys: [ApplicationSpecificSharedDataKeys.translationSettings])
    |> take(1)
    |> mapToSignal { sharedData -> Signal<Never, NoError> in
        let translationSettings = sharedData.entries[ApplicationSpecificSharedDataKeys.translationSettings]?.get(TranslationSettings.self) ?? TranslationSettings.defaultSettings
        let ignoredLanguages = Set(effectiveIgnoredTranslationLanguages(context: context, ignoredLanguages: translationSettings.ignoredLanguages).map(NagramMessageLanguage.normalizedTranslationLanguage))
        let normalizedEffectiveToLang = NagramMessageLanguage.normalizedTranslationLanguage(effectiveToLang) // MARK: NAGRAM
        return context.account.postbox.transaction { transaction -> Signal<Never, NoError> in
            var messageIdsToTranslate: [EngineMessage.Id] = []
            var messageIdsSet = Set<EngineMessage.Id>()
            for messageId in messageIds {
                if let message = transaction.getMessage(messageId) {
                    if let replyAttribute = message.attributes.first(where: { $0 is ReplyMessageAttribute }) as? ReplyMessageAttribute, let replyMessage = message.associatedMessages[replyAttribute.messageId] {
                        if !replyMessage.text.isEmpty, !nagramShouldSkipAutoTranslatingText(stableId: replyMessage.stableId, text: replyMessage.text, toLang: effectiveToLang, ignoredLanguages: ignoredLanguages) {
                            if !forceRefresh, let translation = replyMessage.attributes.first(where: { $0 is TranslationMessageAttribute }) as? TranslationMessageAttribute, NagramMessageLanguage.normalizedTranslationLanguage(translation.toLang) == normalizedEffectiveToLang { // MARK: NAGRAM
                            } else {
                                if !messageIdsSet.contains(replyMessage.id) {
                                    messageIdsToTranslate.append(replyMessage.id)
                                    messageIdsSet.insert(replyMessage.id)
                                }
                            }
                        }
                    }
                    guard message.author?.id != context.account.peerId else {
                        continue
                    }
                    if !forceRefresh, let translation = message.attributes.first(where: { $0 is TranslationMessageAttribute }) as? TranslationMessageAttribute, NagramMessageLanguage.normalizedTranslationLanguage(translation.toLang) == normalizedEffectiveToLang { // MARK: NAGRAM
                        continue
                    }
                    
                    if !message.text.isEmpty {
                        if !nagramShouldSkipAutoTranslatingText(stableId: message.stableId, text: message.text, toLang: effectiveToLang, ignoredLanguages: ignoredLanguages) {
                            if !messageIdsSet.contains(messageId) {
                                messageIdsToTranslate.append(messageId)
                                messageIdsSet.insert(messageId)
                            }
                        }
                    } else if let _ = message.richText {
                        if !messageIdsSet.contains(messageId) {
                            messageIdsToTranslate.append(messageId)
                            messageIdsSet.insert(messageId)
                        }
                    } else if let _ = message.media.first(where: { $0 is TelegramMediaPoll }) {
                        if !messageIdsSet.contains(messageId) {
                            messageIdsToTranslate.append(messageId)
                            messageIdsSet.insert(messageId)
                        }
                    } else if let audioTranscription = message.attributes.first(where: { $0 is AudioTranscriptionMessageAttribute }) as? AudioTranscriptionMessageAttribute, !audioTranscription.text.isEmpty && !audioTranscription.isPending {
                        if !messageIdsSet.contains(messageId) {
                            messageIdsToTranslate.append(messageId)
                            messageIdsSet.insert(messageId)
                        }
                    }
                } else {
                    if !messageIdsSet.contains(messageId) {
                        messageIdsToTranslate.append(messageId)
                        messageIdsSet.insert(messageId)
                    }
                }
            }
            
            guard !messageIdsToTranslate.isEmpty else {
                return .complete()
            }
            
            let translationConfiguration = TranslationConfiguration.with(appConfiguration: context.currentAppConfiguration.with { $0 })
            var enableLocalIfPossible = false
            switch translationConfiguration.auto {
            case .system:
                if #available(iOS 18.0, *) {
                    enableLocalIfPossible = true
                }
            default:
                break
            }
            // MARK: NAGRAM — route chat translation through the Nagram provider facade while preserving TelegramUI's NoError entry contract.
            return translationService.translateMessages(messageIds: messageIdsToTranslate, fromLang: effectiveFromLang, toLang: effectiveToLang, enableLocalIfPossible: enableLocalIfPossible)
            |> `catch` { _ -> Signal<Never, NoError> in
                return .complete()
            }
        } |> switchToLatest
    }
}

// MARK: NAGRAM — the comments thread of a channel post follows the channel's per-chat auto translate switch (#I0032).
public extension ChatLocation {
    var nagramAutoTranslateInheritedPeerId: EnginePeer.Id? {
        if case let .replyThread(message) = self, message.isChannelPost, let channelMessageId = message.channelMessageId {
            return channelMessageId.peerId
        }
        return nil
    }
}

public func chatTranslationState(context: AccountContext, peerId: EnginePeer.Id, threadId: Int64?, nagramAutoTranslateInheritedPeerId: EnginePeer.Id? = nil) -> Signal<ChatTranslationState?, NoError> {
    let sharesPeerChoice = context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
    |> map { peer -> Bool in
        return chatTranslationSharesPeerChoice(peer: peer)
    }
    
    return chatTranslationLocationState(context: context, peerId: peerId, threadId: threadId, nagramAutoTranslateInheritedPeerId: nagramAutoTranslateInheritedPeerId)
    |> mapToSignal { locationResult -> Signal<ChatTranslationState?, NoError> in
        guard let (state, nagramAutoTranslateEnabled) = locationResult else {
            return .single(nil)
        }
        return combineLatest(sharesPeerChoice, cachedChatTranslationPeerChoice(engine: context.engine, peerId: peerId))
        |> map { sharesPeerChoice, peerChoice -> ChatTranslationState? in
            guard sharesPeerChoice else {
                return state
            }
            if let migratedChoice = chatTranslationPeerChoiceToMigrate(locationState: state, peerChoice: peerChoice) {
                // Every subscriber of the chat (its bar, its history) may write the same choice; the writes are idempotent.
                let _ = updateChatTranslationPeerChoice(engine: context.engine, peerId: peerId, choice: migratedChoice).start()
            }
            // MARK: NAGRAM — allow explicit auto-translate to stay active even when the chat's dominant language equals the target language.
            let effective = effectiveChatTranslationState(state, peerChoice: peerChoice, allowSameLanguage: nagramAutoTranslateEnabled)
            if nagramAutoTranslateEnabled && state.isEnabled && !effective.isEnabled {
                return effective.withIsEnabled(true)
            }
            return effective
        }
    }
    |> distinctUntilChanged
}

private func chatTranslationLocationState(context: AccountContext, peerId: EnginePeer.Id, threadId: Int64?, nagramAutoTranslateInheritedPeerId: EnginePeer.Id?) -> Signal<(ChatTranslationState, Bool)?, NoError> {
    if peerId.id == EnginePeer.Id.Id._internalFromInt64Value(777000) {
        return .single(nil)
    }
    
    guard canTranslateChats(context: context) else {
        return .single(nil)
    }
    
    let loggingEnabled = context.sharedContext.immediateExperimentalUISettings.logLanguageRecognition
    
    if #available(iOS 12.0, *) {
        var baseLang = context.sharedContext.currentPresentationData.with { $0 }.strings.baseLanguageCode
        let rawSuffix = "-raw"
        if baseLang.hasSuffix(rawSuffix) {
            baseLang = String(baseLang.dropLast(rawSuffix.count))
        }

        let translationSettings: Signal<TranslationSettings, NoError> = context.sharedContext.accountManager.sharedData(keys: [ApplicationSpecificSharedDataKeys.translationSettings])
        |> map { sharedData -> TranslationSettings in
            return sharedData.entries[ApplicationSpecificSharedDataKeys.translationSettings]?.get(TranslationSettings.self) ?? TranslationSettings.defaultSettings
        }
        // Only what is read below: the Translation sheet stores its language here while a chat is on screen.
        |> distinctUntilChanged(isEqual: { lhs, rhs in
            return lhs.translateChats == rhs.translateChats && lhs.ignoredLanguages == rhs.ignoredLanguages
        })

        return combineLatest(
            translationSettings,
            context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.AutoTranslateEnabled(id: peerId)),
            // MARK: NAGRAM
            nagramAutoTranslateSignal(accountPeerId: context.account.peerId.toInt64(), peerId: peerId.toInt64(), threadId: threadId, inheritedPeerId: nagramAutoTranslateInheritedPeerId?.toInt64())
        )
        |> mapToSignal { settings, autoTranslateEnabled, nagramAutoTranslateEnabled in
            if !settings.translateChats && !autoTranslateEnabled && !nagramAutoTranslateEnabled {
                return .single(nil)
            }
            
            var dontTranslateLanguages = Set<String>()
            if let ignoredLanguages = settings.ignoredLanguages {
                dontTranslateLanguages = Set(ignoredLanguages)
            } else {
                dontTranslateLanguages.insert(baseLang)
                for language in systemLanguageCodes() {
                    dontTranslateLanguages.insert(language)
                }
            }
            
            return cachedChatTranslationState(engine: context.engine, peerId: peerId, threadId: threadId)
            |> mapToSignal { cached in
                let currentTime = Int32(CFAbsoluteTimeGetCurrent() + kCFAbsoluteTimeIntervalSince1970)
                // MARK: NAGRAM — auto translate turns translation on unless the user chose "Show Original" in this chat.
                let nagramShowOriginalKey = NagramShowOriginalKey(accountPeerId: context.account.peerId, peerId: peerId, threadId: threadId)
                let nagramForceEnabled = nagramAutoTranslateEnabled && !nagramShowOriginalKeys.with { $0.contains(nagramShowOriginalKey) }
                if let cached, let timestamp = cached.timestamp, cached.baseLang == baseLang && currentTime - timestamp < 60 * 60 {
                    var effectiveCached = cached
                    if nagramForceEnabled && !cached.isEnabled {
                        effectiveCached = cached.withIsEnabled(true)
                        let _ = updateChatTranslationState(engine: context.engine, peerId: peerId, threadId: threadId, state: effectiveCached).start()
                    }
                    // MARK: NAGRAM — explicit auto-translate works in mixed-language chats even if the chat's dominant language is ignored.
                    if nagramAutoTranslateEnabled || !dontTranslateLanguages.contains(effectiveCached.fromLang) {
                        return .single((effectiveCached, nagramAutoTranslateEnabled))
                    } else {
                        return .single(nil)
                    }
                } else {
                    return .single(nil)
                    |> then(
                        context.account.viewTracker.aroundMessageHistoryViewForLocation(.peer(peerId: peerId, threadId: threadId), index: .upperBound, anchorIndex: .upperBound, count: 32, fixedCombinedReadStates: nil)
                        |> filter { messageHistoryView -> Bool in
                            return messageHistoryView.0.entries.count > 1
                        }
                        |> take(1)
                        |> map { messageHistoryView, _, _ -> (ChatTranslationState, Bool)? in
                            let messages = messageHistoryView.entries.map(\.message)
                            
                            if loggingEnabled {
                                Logger.shared.log("ChatTranslation", "Start language recognizing for \(peerId)")
                            }
                            var fromLangs: [String: Int] = [:]
                            var count = 0
                            for message in messages {
                                if message.effectivelyIncoming(context.account.peerId), message.text.count >= 10 {
                                    if let summaryAttribute = message.attributes.first(where: { $0 is SummarizationMessageAttribute }) as? SummarizationMessageAttribute, !summaryAttribute.fromLang.isEmpty {
                                        let fromLang = normalizeTranslationLanguage(summaryAttribute.fromLang)
                                        if supportedTranslationLanguages.contains(fromLang) {
                                            fromLangs[fromLang] = (fromLangs[fromLang] ?? 0) + message.text.count
                                            count += 1
                                        }
                                    } else {
                                        var text = String(message.text.prefix(256))
                                        if var entities = message.textEntitiesAttribute?.entities.filter({ entity in
                                            switch entity.type {
                                            case .Pre, .Code, .Url, .Email, .Mention, .Hashtag, .BotCommand:
                                                return true
                                            default:
                                                return false
                                            }
                                        }) {
                                            entities = entities.sorted(by: { $0.range.lowerBound > $1.range.lowerBound })
                                            var ranges: [Range<String.Index>] = []
                                            for entity in entities {
                                                if entity.range.lowerBound > text.count || entity.range.upperBound > text.count {
                                                    continue
                                                }
                                                ranges.append(text.index(text.startIndex, offsetBy: entity.range.lowerBound) ..< text.index(text.startIndex, offsetBy: entity.range.upperBound))
                                            }
                                            for range in ranges {
                                                if range.upperBound < text.endIndex {
                                                    text.removeSubrange(range)
                                                }
                                            }
                                        }
                                        
                                        if message.text.count < 10 {
                                            continue
                                        }
                                        
                                        languageRecognizer.processString(text)
                                        let hypotheses = languageRecognizer.languageHypotheses(withMaximum: 4)
                                        languageRecognizer.reset()
                                        
                                        let filteredLanguages = hypotheses.filter { supportedTranslationLanguages.contains(normalizeTranslationLanguage($0.key.rawValue)) }.sorted(by: { $0.value > $1.value })
                                        if let language = filteredLanguages.first {
                                            let fromLang = normalizeTranslationLanguage(language.key.rawValue)
                                            if loggingEnabled && !["en", "ru"].contains(fromLang) && !dontTranslateLanguages.contains(fromLang) {
                                                Logger.shared.log("ChatTranslation", "\(text)")
                                                Logger.shared.log("ChatTranslation", "Recognized as: \(fromLang), other hypotheses: \(hypotheses.map { $0.key.rawValue }.joined(separator: ",")) ")
                                            }
                                            fromLangs[fromLang] = (fromLangs[fromLang] ?? 0) + message.text.count
                                            count += 1
                                        }
                                    }
                                }
                                if count >= 16 {
                                    break
                                }
                            }
                                                        
                            var mostFrequent: (String, Int)?
                            for (lang, count) in fromLangs {
                                if let current = mostFrequent {
                                    if count > current.1 {
                                        mostFrequent = (lang, count)
                                    }
                                } else {
                                    mostFrequent = (lang, count)
                                }
                            }
                            let fromLang = mostFrequent?.0 ?? ""
                            if loggingEnabled {
                                Logger.shared.log("ChatTranslation", "Ended with: \(fromLang)")
                            }
                            
                            let isEnabled: Bool
                            if nagramForceEnabled {
                                isEnabled = true
                            } else if let currentIsEnabled = cached?.isEnabled {
                                isEnabled = currentIsEnabled
                            } else if autoTranslateEnabled {
                                isEnabled = true
                            } else {
                                isEnabled = false
                            }
                            
                            let state = ChatTranslationState(
                                baseLang: baseLang,
                                fromLang: fromLang,
                                timestamp: currentTime,
                                toLang: cached?.toLang,
                                isEnabled: isEnabled
                            )
                            let _ = updateChatTranslationState(engine: context.engine, peerId: peerId, threadId: threadId, state: state).start()
                            // MARK: NAGRAM — explicit auto-translate works in mixed-language chats even if the chat's dominant language is ignored.
                            if nagramAutoTranslateEnabled || !dontTranslateLanguages.contains(fromLang) {
                                return (state, nagramAutoTranslateEnabled)
                            } else {
                                return nil
                            }
                        }
                    )
                }
            }
        }
    } else {
        return .single(nil)
    }
}
