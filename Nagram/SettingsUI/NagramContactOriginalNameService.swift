import AccountContext
import ContextUI
import Display
import Foundation
import NagramSettings
import NagramStrings
import PresentationDataUtils
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import UIKit
import UndoUI

public final class NagramContactOriginalNameService {
    public enum Source: Equatable {
        case tMe
        case bot
    }

    public enum ErrorCode: Equatable {
        case noUsername
        case tMeFailed
        case proxyUnsupported
        case botResolveFailed
        case botTimeout
        case botNotFound
        case botCooldown
        case botBusy
        case invalidBotUsername
    }

    public struct LookupResult: Equatable {
        public let firstName: String
        public let lastName: String
        public let fullName: String
        public let source: Source
        public let sourceLabel: String
        public let fetchedAt: TimeInterval
    }

    public struct DisplayModel: Equatable {
        public enum ValueStyle: Equatable {
            case primary
            case accent
            case secondary
        }

        public let label: String
        public let text: String
        public let style: ValueStyle
        public let isLoading: Bool
        public let result: LookupResult?
    }

    private enum ProxyResolution {
        case direct
        case socks5(host: String, port: Int32)
        case unsupported
    }

    private struct ParsedBotReply {
        let firstName: String
        let lastName: String
        let notFound: Bool
    }

    public static let shared = NagramContactOriginalNameService()
    public static let didChangeNotification = Notification.Name("NagramContactOriginalNameDidChange")

    private static let cacheTTL: TimeInterval = 24.0 * 60.0 * 60.0
    private static let cacheMaxEntries = 200
    private static let tMeTimeout: TimeInterval = 8.0
    private static let botTimeout: TimeInterval = 8.0
    private static let botCooldown: TimeInterval = 3.0
    private static let lateDeleteWindow: TimeInterval = 2.5

    private var cache: [Int64: LookupResult] = [:]
    private var loadingUserIds: Set<Int64> = []
    private var errorsByUserId: [Int64: ErrorCode] = [:]
    private var autoTriggeredUserIds: Set<Int64> = []

    private var botQueryInFlight = false
    private var lastBotQueryAt: TimeInterval = 0.0
    private var activeDisposables: [Int64: Disposable] = [:]
    private var lateCleanupDisposables: [UUID: Disposable] = [:]
    private var restoreDisposables: [Int64: Disposable] = [:]

    private init() {}

    public static func normalizeBotUsername(_ raw: String) -> String {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasPrefix("@") {
            trimmed.removeFirst()
        }
        return trimmed.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func isValidBotUsername(_ clean: String) -> Bool {
        guard clean.count >= 4, clean.count <= 32, let first = clean.first else {
            return false
        }
        guard first.isASCII && first.isLetter else {
            return false
        }
        return clean.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") }
    }

    public static func shouldShow(peer: EnginePeer, isContact: Bool, isMyProfile: Bool, accountPeerId: EnginePeer.Id) -> Bool {
        guard NagramSettings.shared.showContactOriginalName, !isMyProfile, isContact else {
            return false
        }
        guard case let .user(user) = peer else {
            return false
        }
        if user.botInfo != nil || user.isDeleted || user.id == accountPeerId {
            return false
        }
        return true
    }

    public static func isSameAsCurrent(user: TelegramUser, result: LookupResult) -> Bool {
        let currentFull = buildFullName(firstName: user.firstName, lastName: user.lastName)
        return currentFull == result.fullName
    }

    public func displayModel(
        peer: EnginePeer,
        isContact: Bool,
        isMyProfile: Bool,
        context: AccountContext,
        presentationData: PresentationData
    ) -> DisplayModel? {
        guard Self.shouldShow(peer: peer, isContact: isContact, isMyProfile: isMyProfile, accountPeerId: context.account.peerId) else {
            return nil
        }
        guard case let .user(user) = peer else {
            return nil
        }
        let userId = user.id.toInt64()
        let lang = presentationData.strings.baseLanguageCode
        let cached = self.getCached(userId: userId)
        let isLoading = self.loadingUserIds.contains(userId)

        if !isLoading,
           cached == nil,
           self.errorsByUserId[userId] == nil,
           NagramSettings.shared.autoFetchContactOriginalName,
           !self.autoTriggeredUserIds.contains(userId),
           let username = Self.publicUsername(for: user) {
            self.autoTriggeredUserIds.insert(userId)
            Queue.mainQueue().async {
                self.queryFromTMe(userId: userId, username: username, context: context)
            }
        }

        if isLoading {
            return DisplayModel(
                label: ngI18n("Nagram.ContactOriginalName.Label", lang),
                text: ngI18n("Nagram.ContactOriginalName.Querying", lang),
                style: .secondary,
                isLoading: true,
                result: nil
            )
        }
        if let result = cached {
            let label: String
            if Self.isSameAsCurrent(user: user, result: result) {
                label = ngI18n("Nagram.ContactOriginalName.SameAsCurrent", lang)
            } else {
                label = NagramLocalization.shared.localizedString("Nagram.ContactOriginalName.From", lang, args: result.sourceLabel)
            }
            return DisplayModel(
                label: label,
                text: result.fullName,
                style: .primary,
                isLoading: false,
                result: result
            )
        }
        if let error = self.errorsByUserId[userId] {
            let reason = self.errorText(for: error, lang: lang)
            return DisplayModel(
                label: "\(ngI18n("Nagram.ContactOriginalName.Label", lang)) · \(reason)",
                text: ngI18n("Nagram.ContactOriginalName.FailedRetry", lang),
                style: .accent,
                isLoading: false,
                result: nil
            )
        }
        return DisplayModel(
            label: ngI18n("Nagram.ContactOriginalName.Label", lang),
            text: ngI18n("Nagram.ContactOriginalName.TapToQuery", lang),
            style: .accent,
            isLoading: false,
            result: nil
        )
    }

    public func handleTap(
        peer: EnginePeer,
        context: AccountContext,
        presentationData: PresentationData,
        controller: ViewController
    ) {
        guard case let .user(user) = peer else {
            return
        }
        let userId = user.id.toInt64()
        let lang = presentationData.strings.baseLanguageCode
        if self.loadingUserIds.contains(userId) {
            return
        }
        if let result = self.getCached(userId: userId) {
            UIPasteboard.general.string = result.fullName
            controller.present(
                UndoOverlayController(
                    presentationData: presentationData,
                    content: .copy(text: ngI18n("Nagram.ContactOriginalName.Copied", lang)),
                    elevatedLayout: false,
                    animateInAsReplacement: false,
                    action: { _ in false }
                ),
                in: .current
            )
            return
        }
        self.startLookup(user: user, forceRefresh: false, context: context, presentationData: presentationData, controller: controller)
    }

    public func presentContextMenu(
        peer: EnginePeer,
        source: ContextExtractedContentSource,
        gesture: ContextGesture?,
        context: AccountContext,
        presentationData: PresentationData,
        controller: ViewController
    ) {
        guard case let .user(user) = peer else {
            gesture?.cancel()
            return
        }
        let userId = user.id.toInt64()
        if self.loadingUserIds.contains(userId) {
            gesture?.cancel()
            return
        }
        let lang = presentationData.strings.baseLanguageCode
        var items: [ContextMenuItem] = []

        if let result = self.getCached(userId: userId) {
            items.append(.action(ContextMenuActionItem(
                text: ngI18n("Nagram.ContactOriginalName.Copy", lang),
                icon: { theme in
                    generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Copy"), color: theme.contextMenu.primaryColor)
                },
                action: { [weak controller] menu, _ in
                    menu?.dismiss {
                        UIPasteboard.general.string = result.fullName
                        controller?.present(
                            UndoOverlayController(
                                presentationData: presentationData,
                                content: .copy(text: ngI18n("Nagram.ContactOriginalName.Copied", lang)),
                                elevatedLayout: false,
                                animateInAsReplacement: false,
                                action: { _ in false }
                            ),
                            in: .current
                        )
                    }
                }
            )))

            if !Self.isSameAsCurrent(user: user, result: result) {
                items.append(.action(ContextMenuActionItem(
                    text: ngI18n("Nagram.ContactOriginalName.Restore", lang),
                    icon: { theme in
                        generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Edit"), color: theme.contextMenu.primaryColor)
                    },
                    action: { [weak controller] menu, _ in
                        menu?.dismiss {
                            guard let controller else { return }
                            self.restoreContactName(user: user, result: result, context: context, presentationData: presentationData, controller: controller)
                        }
                    }
                )))
            }
        }

        items.append(.action(ContextMenuActionItem(
            text: ngI18n("Nagram.ContactOriginalName.Refresh", lang),
            icon: { theme in
                generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Reload"), color: theme.contextMenu.primaryColor)
            },
            action: { [weak controller] menu, _ in
                menu?.dismiss {
                    guard let controller else { return }
                    self.clearCache(userId: userId)
                    self.startLookup(user: user, forceRefresh: true, context: context, presentationData: presentationData, controller: controller)
                }
            }
        )))

        if NagramSettings.shared.allowBotContactOriginalName {
            items.append(.action(ContextMenuActionItem(
                text: ngI18n("Nagram.ContactOriginalName.QueryViaBot", lang),
                icon: { theme in
                    generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Bots"), color: theme.contextMenu.primaryColor)
                },
                action: { [weak controller] menu, _ in
                    menu?.dismiss {
                        guard let controller else { return }
                        self.clearCache(userId: userId)
                        self.requestBotLookup(user: user, context: context, presentationData: presentationData, controller: controller)
                    }
                }
            )))
        }

        let menu = makeContextController(
            presentationData: presentationData,
            source: .extracted(source),
            items: .single(ContextController.Items(content: .list(items))),
            gesture: gesture
        )
        controller.present(menu, in: .window(.root))
    }

    private func startLookup(
        user: TelegramUser,
        forceRefresh: Bool,
        context: AccountContext,
        presentationData: PresentationData,
        controller: ViewController
    ) {
        let userId = user.id.toInt64()
        if !forceRefresh, self.getCached(userId: userId) != nil {
            self.notifyChanged(userId: userId)
            return
        }
        if let username = Self.publicUsername(for: user) {
            self.queryFromTMe(userId: userId, username: username, context: context)
        } else if NagramSettings.shared.allowBotContactOriginalName {
            self.requestBotLookup(user: user, context: context, presentationData: presentationData, controller: controller)
        } else {
            self.errorsByUserId[userId] = .noUsername
            self.notifyChanged(userId: userId)
            let lang = presentationData.strings.baseLanguageCode
            controller.present(
                UndoOverlayController(
                    presentationData: presentationData,
                    content: .info(title: nil, text: self.errorText(for: .noUsername, lang: lang), timeout: nil, customUndoText: nil),
                    elevatedLayout: false,
                    animateInAsReplacement: false,
                    action: { _ in false }
                ),
                in: .current
            )
        }
    }

    private func queryFromTMe(userId: Int64, username: String, context: AccountContext) {
        let cleanUsername = username.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "@"))
        guard !cleanUsername.isEmpty else {
            self.errorsByUserId[userId] = .noUsername
            self.notifyChanged(userId: userId)
            return
        }

        self.loadingUserIds.insert(userId)
        self.errorsByUserId.removeValue(forKey: userId)
        self.notifyChanged(userId: userId)

        let disposable = (context.sharedContext.accountManager.sharedData(keys: [SharedDataKeys.proxySettings])
        |> take(1)
        |> deliverOnMainQueue).startStandalone(next: { [weak self] sharedData in
            guard let self else { return }
            self.activeDisposables.removeValue(forKey: userId)
            let proxySettings = sharedData.entries[SharedDataKeys.proxySettings]?.get(ProxySettings.self)
            let resolution = self.resolveProxy(proxySettings)
            switch resolution {
            case .unsupported:
                self.loadingUserIds.remove(userId)
                self.errorsByUserId[userId] = .proxyUnsupported
                self.notifyChanged(userId: userId)
            case .direct:
                self.performTMeRequest(userId: userId, username: cleanUsername, proxy: nil)
            case let .socks5(host, port):
                self.performTMeRequest(userId: userId, username: cleanUsername, proxy: (host, port))
            }
        })
        self.activeDisposables[userId]?.dispose()
        self.activeDisposables[userId] = disposable
    }

    private func performTMeRequest(userId: Int64, username: String, proxy: (String, Int32)?) {
        guard let url = URL(string: "https://t.me/\(username)") else {
            self.loadingUserIds.remove(userId)
            self.errorsByUserId[userId] = .tMeFailed
            self.notifyChanged(userId: userId)
            return
        }

        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = Self.tMeTimeout
        config.timeoutIntervalForResource = Self.tMeTimeout
        if let (host, port) = proxy {
            config.connectionProxyDictionary = [
                "SOCKSEnable": 1,
                "SOCKSProxy": host,
                "SOCKSPort": Int(port)
            ]
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1", forHTTPHeaderField: "User-Agent")
        request.setValue("en-US,en;q=0.9", forHTTPHeaderField: "Accept-Language")

        let session = URLSession(configuration: config)
        let task = session.dataTask(with: request) { [weak self] data, response, error in
            defer { session.finishTasksAndInvalidate() }
            guard let self else { return }
            let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard error == nil, (200...299).contains(statusCode), let data else {
                Queue.mainQueue().async {
                    self.loadingUserIds.remove(userId)
                    self.errorsByUserId[userId] = .tMeFailed
                    self.notifyChanged(userId: userId)
                }
                return
            }

            let cappedData = data.count > 131072 ? data.prefix(131072) : data
            let html = String(data: cappedData, encoding: .utf8) ?? String(decoding: cappedData, as: UTF8.self)
            let parsedName = Self.parseTMeTitle(html: html, username: username)

            Queue.mainQueue().async {
                self.loadingUserIds.remove(userId)
                if let name = parsedName, !name.isEmpty {
                    let result = LookupResult(
                        firstName: name,
                        lastName: "",
                        fullName: name,
                        source: .tMe,
                        sourceLabel: "t.me",
                        fetchedAt: Date().timeIntervalSince1970
                    )
                    self.putCache(userId: userId, result: result)
                    self.errorsByUserId.removeValue(forKey: userId)
                } else {
                    self.errorsByUserId[userId] = .tMeFailed
                }
                self.notifyChanged(userId: userId)
            }
        }
        task.resume()
    }

    private func requestBotLookup(
        user: TelegramUser,
        context: AccountContext,
        presentationData: PresentationData,
        controller: ViewController
    ) {
        if NagramSettings.shared.contactOriginalNameBotConfirmed {
            self.queryFromBot(user: user, context: context)
            return
        }
        let lang = presentationData.strings.baseLanguageCode
        let normalized = Self.normalizeBotUsername(NagramSettings.shared.contactOriginalNameBot)
        let botHandle = "@\(normalized.isEmpty ? "MissRose_bot" : normalized)"
        let userIdString = String(user.id.id._internalGetInt64Value())
        let title = NagramLocalization.shared.localizedString("Nagram.ContactOriginalName.BotConfirm.Title", lang, args: botHandle)
        let text = NagramLocalization.shared.localizedString("Nagram.ContactOriginalName.BotConfirm.Text", lang, args: botHandle, userIdString)
        let alert = textAlertController(
            context: context,
            title: title,
            text: text,
            actions: [
                TextAlertAction(type: .genericAction, title: presentationData.strings.Common_Cancel, action: {}),
                TextAlertAction(type: .defaultAction, title: ngI18n("Nagram.ContactOriginalName.BotConfirm.Action", lang), action: {
                    NagramSettings.shared.contactOriginalNameBotConfirmed = true
                    self.queryFromBot(user: user, context: context)
                })
            ]
        )
        controller.present(alert, in: .window(.root))
    }

    private func queryFromBot(user: TelegramUser, context: AccountContext) {
        let userId = user.id.toInt64()
        let rawNumericId = user.id.id._internalGetInt64Value()
        let cleanBot = Self.normalizeBotUsername(NagramSettings.shared.contactOriginalNameBot)
        guard Self.isValidBotUsername(cleanBot) else {
            self.errorsByUserId[userId] = .invalidBotUsername
            self.notifyChanged(userId: userId)
            return
        }
        let now = Date().timeIntervalSince1970
        if now - self.lastBotQueryAt < Self.botCooldown {
            self.errorsByUserId[userId] = .botCooldown
            self.notifyChanged(userId: userId)
            return
        }
        if self.botQueryInFlight {
            self.errorsByUserId[userId] = .botBusy
            self.notifyChanged(userId: userId)
            return
        }

        self.botQueryInFlight = true
        self.lastBotQueryAt = now
        self.loadingUserIds.insert(userId)
        self.errorsByUserId.removeValue(forKey: userId)
        self.notifyChanged(userId: userId)

        let deleteTemp = NagramSettings.shared.deleteBotContactOriginalNameMessages
        let disposable = (context.engine.peers.resolvePeerByName(name: cleanBot, referrer: nil)
        |> mapToSignal { result -> Signal<EnginePeer?, NoError> in
            switch result {
            case .progress:
                return .complete()
            case let .result(peer):
                return .single(peer)
            }
        }
        |> take(1)
        |> deliverOnMainQueue).startStandalone(next: { [weak self] resolvedPeer in
            guard let self else { return }
            self.activeDisposables.removeValue(forKey: userId)
            guard case let .user(botUser) = resolvedPeer, botUser.botInfo != nil else {
                self.botQueryInFlight = false
                self.loadingUserIds.remove(userId)
                self.errorsByUserId[userId] = .botResolveFailed
                self.notifyChanged(userId: userId)
                return
            }
            self.sendBotInfoQuery(
                targetUserId: userId,
                targetNumericId: rawNumericId,
                botPeerId: botUser.id,
                cleanBotUsername: cleanBot,
                deleteTempMessages: deleteTemp,
                context: context
            )
        })
        self.activeDisposables[userId]?.dispose()
        self.activeDisposables[userId] = disposable
    }

    private func sendBotInfoQuery(
        targetUserId: Int64,
        targetNumericId: Int64,
        botPeerId: EnginePeer.Id,
        cleanBotUsername: String,
        deleteTempMessages: Bool,
        context: AccountContext
    ) {
        let commandText = "/info \(targetNumericId)"
        var baselineIds: Set<EngineMessage.Id>?
        var sentCloudIds: Set<EngineMessage.Id> = []
        var finished = false
        let queryDisposable = MetaDisposable()

        let timeoutTimer = SwiftSignalKit.Timer(timeout: Self.botTimeout, repeat: false, completion: { [weak self] in
            guard let self, !finished else { return }
            finished = true
            queryDisposable.dispose()
            self.activeDisposables.removeValue(forKey: targetUserId)
            self.botQueryInFlight = false
            self.loadingUserIds.remove(targetUserId)
            self.errorsByUserId[targetUserId] = .botTimeout
            self.deleteMessagesIfNeeded(Array(sentCloudIds), deleteTempMessages: deleteTempMessages, context: context)
            self.notifyChanged(userId: targetUserId)
        }, queue: Queue.mainQueue())
        timeoutTimer.start()

        let historyDisposable = (context.engine.messages.nagramLatestPeerMessages(peerId: botPeerId, count: 12)
        |> deliverOnMainQueue).startStandalone(next: { [weak self] messages in
            guard let self, !finished else { return }
            if baselineIds == nil {
                baselineIds = Set(messages.map(\.id))
                let _ = context.engine.messages.nagramSendTextMessage(peerId: botPeerId, text: commandText).startStandalone()
                return
            }
            guard let initialIds = baselineIds else { return }

            for msg in messages {
                if initialIds.contains(msg.id) { continue }
                if !msg.isIncoming && msg.isCloud && msg.text == commandText {
                    sentCloudIds.insert(msg.id)
                }
            }

            for msg in messages.reversed() {
                if initialIds.contains(msg.id) || !msg.isIncoming { continue }
                let trimmed = msg.text.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.isEmpty { continue }
                guard let parsed = Self.parseBotInfoReply(text: trimmed, targetNumericId: targetNumericId) else {
                    continue
                }

                finished = true
                timeoutTimer.invalidate()
                queryDisposable.dispose()
                self.activeDisposables.removeValue(forKey: targetUserId)
                self.botQueryInFlight = false
                self.loadingUserIds.remove(targetUserId)

                var toDelete = Array(sentCloudIds)
                if msg.isCloud {
                    toDelete.append(msg.id)
                }
                self.deleteMessagesIfNeeded(toDelete, deleteTempMessages: deleteTempMessages, context: context)
                if deleteTempMessages && sentCloudIds.isEmpty {
                    self.scheduleLateSentMessageCleanup(
                        botPeerId: botPeerId,
                        commandText: commandText,
                        initialIds: initialIds,
                        context: context
                    )
                }

                if parsed.notFound {
                    self.errorsByUserId[targetUserId] = .botNotFound
                } else {
                    let fullName = Self.buildFullName(firstName: parsed.firstName, lastName: parsed.lastName)
                    let result = LookupResult(
                        firstName: parsed.firstName,
                        lastName: parsed.lastName,
                        fullName: fullName,
                        source: .bot,
                        sourceLabel: "@\(cleanBotUsername)",
                        fetchedAt: Date().timeIntervalSince1970
                    )
                    self.putCache(userId: targetUserId, result: result)
                    self.errorsByUserId.removeValue(forKey: targetUserId)
                }
                self.notifyChanged(userId: targetUserId)
                return
            }
        })

        queryDisposable.set(ActionDisposable {
            timeoutTimer.invalidate()
            historyDisposable.dispose()
        })
        self.activeDisposables[targetUserId]?.dispose()
        self.activeDisposables[targetUserId] = queryDisposable
    }

    private func scheduleLateSentMessageCleanup(
        botPeerId: EnginePeer.Id,
        commandText: String,
        initialIds: Set<EngineMessage.Id>,
        context: AccountContext
    ) {
        let token = UUID()
        var cleaned = false
        let cleanupDisposable = MetaDisposable()

        let expireTimer = SwiftSignalKit.Timer(timeout: Self.lateDeleteWindow, repeat: false, completion: { [weak self] in
            guard let self, !cleaned else { return }
            cleaned = true
            cleanupDisposable.dispose()
            self.lateCleanupDisposables.removeValue(forKey: token)
        }, queue: Queue.mainQueue())
        expireTimer.start()

        let sub = (context.engine.messages.nagramLatestPeerMessages(peerId: botPeerId, count: 12)
        |> deliverOnMainQueue).startStandalone(next: { [weak self] messages in
            guard let self, !cleaned else { return }
            let matched = messages.filter { !initialIds.contains($0.id) && !$0.isIncoming && $0.isCloud && $0.text == commandText }
            guard !matched.isEmpty else { return }
            cleaned = true
            expireTimer.invalidate()
            cleanupDisposable.dispose()
            self.lateCleanupDisposables.removeValue(forKey: token)
            self.deleteMessagesIfNeeded(matched.map(\.id), deleteTempMessages: true, context: context)
        })

        cleanupDisposable.set(ActionDisposable {
            expireTimer.invalidate()
            sub.dispose()
        })
        self.lateCleanupDisposables[token] = cleanupDisposable
    }

    private func deleteMessagesIfNeeded(_ messageIds: [EngineMessage.Id], deleteTempMessages: Bool, context: AccountContext) {
        guard deleteTempMessages, !messageIds.isEmpty else { return }
        Queue.mainQueue().after(0.3) {
            let _ = context.engine.messages.deleteMessagesInteractively(messageIds: messageIds, type: .forEveryone).startStandalone()
        }
    }

    private func restoreContactName(
        user: TelegramUser,
        result: LookupResult,
        context: AccountContext,
        presentationData: PresentationData,
        controller: ViewController
    ) {
        let userId = user.id.toInt64()
        let lang = presentationData.strings.baseLanguageCode
        let disposable = (context.engine.contacts.updateContactName(
            peerId: user.id,
            firstName: result.firstName,
            lastName: result.lastName
        )
        |> deliverOnMainQueue).startStandalone(
            error: { [weak self, weak controller] _ in
                self?.restoreDisposables.removeValue(forKey: userId)
                controller?.present(
                    UndoOverlayController(
                        presentationData: presentationData,
                        content: .info(title: nil, text: ngI18n("Nagram.ContactOriginalName.RestoreFailed", lang), timeout: nil, customUndoText: nil),
                        elevatedLayout: false,
                        animateInAsReplacement: false,
                        action: { _ in false }
                    ),
                    in: .current
                )
            },
            completed: { [weak self, weak controller] in
                self?.restoreDisposables.removeValue(forKey: userId)
                self?.notifyChanged(userId: userId)
                controller?.present(
                    UndoOverlayController(
                        presentationData: presentationData,
                        content: .succeed(text: ngI18n("Nagram.ContactOriginalName.Restored", lang), timeout: nil, customUndoText: nil),
                        elevatedLayout: false,
                        animateInAsReplacement: false,
                        action: { _ in false }
                    ),
                    in: .current
                )
            }
        )
        self.restoreDisposables[userId]?.dispose()
        self.restoreDisposables[userId] = disposable
    }

    private func getCached(userId: Int64) -> LookupResult? {
        guard let entry = self.cache[userId] else { return nil }
        if Date().timeIntervalSince1970 - entry.fetchedAt > Self.cacheTTL {
            self.cache.removeValue(forKey: userId)
            return nil
        }
        return entry
    }

    private func clearCache(userId: Int64) {
        self.cache.removeValue(forKey: userId)
        self.errorsByUserId.removeValue(forKey: userId)
    }

    private func putCache(userId: Int64, result: LookupResult) {
        if self.cache.count >= Self.cacheMaxEntries {
            let now = Date().timeIntervalSince1970
            self.cache = self.cache.filter { now - $0.value.fetchedAt <= Self.cacheTTL }
            if self.cache.count >= Self.cacheMaxEntries, let oldest = self.cache.min(by: { $0.value.fetchedAt < $1.value.fetchedAt })?.key {
                self.cache.removeValue(forKey: oldest)
            }
        }
        self.cache[userId] = result
    }

    private func notifyChanged(userId: Int64) {
        NotificationCenter.default.post(name: Self.didChangeNotification, object: nil, userInfo: ["userId": userId])
    }

    private func resolveProxy(_ proxySettings: ProxySettings?) -> ProxyResolution {
        guard let proxySettings, let server = proxySettings.effectiveActiveServer else {
            return .direct
        }
        switch server.connection {
        case let .socks5(username, password):
            let hasAuth = !(username ?? "").isEmpty || !(password ?? "").isEmpty
            if hasAuth || server.host.isEmpty || server.port <= 0 {
                return .unsupported
            }
            return .socks5(host: server.host, port: server.port)
        case .mtp, .web:
            return .unsupported
        }
    }

    private func errorText(for code: ErrorCode, lang: String) -> String {
        switch code {
        case .noUsername:
            return ngI18n("Nagram.ContactOriginalName.Error.NoUsername", lang)
        case .tMeFailed:
            return ngI18n("Nagram.ContactOriginalName.Error.TMe", lang)
        case .proxyUnsupported:
            return ngI18n("Nagram.ContactOriginalName.Error.ProxyUnsupported", lang)
        case .botNotFound:
            return ngI18n("Nagram.ContactOriginalName.Error.BotNotFound", lang)
        case .botTimeout:
            return ngI18n("Nagram.ContactOriginalName.Error.BotTimeout", lang)
        case .botResolveFailed:
            return ngI18n("Nagram.ContactOriginalName.Error.BotResolve", lang)
        case .botCooldown:
            return ngI18n("Nagram.ContactOriginalName.Error.BotCooldown", lang)
        case .botBusy:
            return ngI18n("Nagram.ContactOriginalName.Error.BotBusy", lang)
        case .invalidBotUsername:
            return ngI18n("Nagram.ContactOriginalName.Error.InvalidBot", lang)
        }
    }

    private static func publicUsername(for user: TelegramUser) -> String? {
        if let name = user.addressName, !name.isEmpty {
            return name
        }
        if let active = user.usernames.first(where: { $0.isActive && !$0.username.isEmpty }) {
            return active.username
        }
        return nil
    }

    private static func buildFullName(firstName: String?, lastName: String?) -> String {
        let f = (firstName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let l = (lastName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !f.isEmpty && !l.isEmpty {
            return "\(f) \(l)"
        }
        return f.isEmpty ? l : f
    }

    private static func parseTMeTitle(html: String, username: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: #"<div\s+class="tgme_page_title"[^>]*>(.*?)</div>"#, options: [.caseInsensitive, .dotMatchesLineSeparators]) else {
            return nil
        }
        let nsHtml = html as NSString
        let range = NSRange(location: 0, length: nsHtml.length)
        guard let match = regex.firstMatch(in: html, options: [], range: range), match.numberOfRanges >= 2 else {
            return nil
        }
        let inner = nsHtml.substring(with: match.range(at: 1))
        let stripped = stripHTMLTags(inner)
        let decoded = decodeHTMLEntities(stripped).replacingOccurrences(of: "\u{00A0}", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        if decoded.isEmpty {
            return nil
        }
        if decoded.caseInsensitiveCompare("Telegram: Contact @\(username)") == .orderedSame {
            return nil
        }
        if decoded.caseInsensitiveCompare("@\(username)") == .orderedSame {
            return nil
        }
        return decoded
    }

    private static func stripHTMLTags(_ input: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: "<[^>]+>", options: []) else {
            return input
        }
        let range = NSRange(location: 0, length: (input as NSString).length)
        return regex.stringByReplacingMatches(in: input, options: [], range: range, withTemplate: "")
    }

    private static func decodeHTMLEntities(_ input: String) -> String {
        guard input.contains("&") else { return input }
        var output = input
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&nbsp;", with: " ")

        if let hexRegex = try? NSRegularExpression(pattern: "&#x([0-9A-Fa-f]+);", options: []) {
            output = replaceNumericEntities(in: output, regex: hexRegex, radix: 16)
        }
        if let decRegex = try? NSRegularExpression(pattern: "&#([0-9]+);", options: []) {
            output = replaceNumericEntities(in: output, regex: decRegex, radix: 10)
        }
        return output
    }

    private static func replaceNumericEntities(in input: String, regex: NSRegularExpression, radix: Int) -> String {
        let ns = input as NSString
        let matches = regex.matches(in: input, options: [], range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return input }
        var result = input
        for match in matches.reversed() {
            guard match.numberOfRanges >= 2, let range = Range(match.range, in: result), let valueRange = Range(match.range(at: 1), in: result) else {
                continue
            }
            if let codePoint = UInt32(result[valueRange], radix: radix), let scalar = UnicodeScalar(codePoint) {
                result.replaceSubrange(range, with: String(scalar))
            }
        }
        return result
    }

    private static func parseBotInfoReply(text: String, targetNumericId: Int64) -> ParsedBotReply? {
        if let idRegex = try? NSRegularExpression(pattern: #"(?im)^\s*(?:user\s*)?id\s*[:：]\s*(\d+)\b"#, options: []) {
            let ns = text as NSString
            if let match = idRegex.firstMatch(in: text, options: [], range: NSRange(location: 0, length: ns.length)), match.numberOfRanges >= 2 {
                let idStr = ns.substring(with: match.range(at: 1))
                if let foundId = Int64(idStr), foundId != targetNumericId {
                    return nil
                }
            }
        }

        let firstName = firstMatchGroup(pattern: #"(?im)^\s*(?:first\s*name|名|名字)\s*[:：]\s*(.+?)\s*$"#, in: text) ?? ""
        let lastName = firstMatchGroup(pattern: #"(?im)^\s*(?:last\s*name|姓|姓氏)\s*[:：]\s*(.+?)\s*$"#, in: text) ?? ""
        if !firstName.isEmpty || !lastName.isEmpty {
            return ParsedBotReply(firstName: firstName, lastName: lastName, notFound: false)
        }

        let lower = text.lowercased()
        let notFoundMarkers = [
            "don't know",
            "not found",
            "couldn't find",
            "could not find",
            "no user",
            "invalid",
            "找不到",
            "未找到",
            "不存在"
        ]
        if notFoundMarkers.contains(where: { lower.contains($0) }) {
            return ParsedBotReply(firstName: "", lastName: "", notFound: true)
        }
        return nil
    }

    private static func firstMatchGroup(pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else {
            return nil
        }
        let ns = text as NSString
        guard let match = regex.firstMatch(in: text, options: [], range: NSRange(location: 0, length: ns.length)), match.numberOfRanges >= 2 else {
            return nil
        }
        return ns.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
