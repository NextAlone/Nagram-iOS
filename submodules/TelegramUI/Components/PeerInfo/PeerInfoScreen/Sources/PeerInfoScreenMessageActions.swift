import Foundation
import UIKit
import Display
import AccountContext
import SwiftSignalKit
import TelegramCore
import TextFormat
import UndoUI
import ChatInterfaceState
import AlertComponent
import NagramSettings // MARK: NAGRAM

extension PeerInfoScreenNode {
    func deleteMessages(messageIds: Set<EngineMessage.Id>?) {
        if let messageIds = messageIds ?? self.state.selectedMessageIds, !messageIds.isEmpty {
            self.activeActionDisposable.set((self.context.sharedContext.chatAvailableMessageActions(engine: self.context.engine, accountPeerId: self.context.account.peerId, messageIds: messageIds, keepUpdated: false)
            |> deliverOnMainQueue).startStrict(next: { [weak self] actions in
                if let strongSelf = self, let peer = strongSelf.data?.peer, !actions.options.isEmpty {
                    let presentationData = strongSelf.presentationData
                    var items: [AlertScreen.Action] = []
                    var personalPeerName: String?
                    var isChannel = false
                    if case .user = peer {
                        personalPeerName = peer.compactDisplayTitle
                    } else if case let .channel(channel) = peer, case .broadcast = channel.info {
                        isChannel = true
                    }
                    
                    if actions.options.contains(.deleteGlobally) {
                        let globalTitle: String
                        if isChannel {
                            globalTitle = strongSelf.presentationData.strings.Conversation_DeleteMessagesForMe
                        } else if let personalPeerName = personalPeerName {
                            globalTitle = strongSelf.presentationData.strings.Conversation_DeleteMessagesFor(personalPeerName).string
                        } else {
                            globalTitle = strongSelf.presentationData.strings.Conversation_DeleteMessagesForEveryone
                        }
                        items.append(AlertScreen.Action(title: globalTitle, type: .destructive, action: {
                            if let strongSelf = self {
                                strongSelf.performNavigationButtonAction?(.selectionDone, nil, nil)
                                let _ = strongSelf.context.engine.messages.deleteMessagesInteractively(messageIds: Array(messageIds), type: .forEveryone).startStandalone()
                            }
                        }))
                    }
                    if actions.options.contains(.deleteLocally) {
                        var localOptionText = strongSelf.presentationData.strings.Conversation_DeleteMessagesForMe
                        if strongSelf.context.account.peerId == strongSelf.peerId {
                            if messageIds.count == 1 {
                                localOptionText = strongSelf.presentationData.strings.Conversation_Moderate_Delete
                            } else {
                                localOptionText = strongSelf.presentationData.strings.Conversation_DeleteManyMessages
                            }
                        }
                        items.append(AlertScreen.Action(title: localOptionText, type: .destructive, action: {
                            if let strongSelf = self {
                                strongSelf.performNavigationButtonAction?(.selectionDone, nil, nil)
                                let _ = strongSelf.context.engine.messages.deleteMessagesInteractively(messageIds: Array(messageIds), type: .forLocalPeer).startStandalone()
                            }
                        }))
                    }
                    items.append(AlertScreen.Action(title: presentationData.strings.Common_Cancel))
                    let alertController = AlertScreen(
                        configuration: AlertScreen.Configuration(actionAlignment: .vertical),
                        title: presentationData.strings.PeerInfo_DeleteMessagesConfirmation_Title(Int32(messageIds.count)),
                        text: "",
                        actions: items,
                        updatedPresentationData: (initial: presentationData, signal: .single(presentationData))
                    )
                    strongSelf.view.endEditing(true)
                    strongSelf.controller?.present(alertController, in: .window(.root))
                }
            }))
        }
    }
    
    // MARK: NAGRAM - Shared by peer selection and the direct save button.
    func saveMessagesToSavedMessages(messageIds: Set<EngineMessage.Id>) {
        guard !messageIds.isEmpty, messageIds.allSatisfy({ $0.peerId.namespace != Namespaces.Peer.SecretChat }) else {
            return
        }
        Queue.mainQueue().after(0.88) {
            self.hapticFeedback.success()
        }
        
        let presentationData = self.context.sharedContext.currentPresentationData.with { $0 }
        self.controller?.present(UndoOverlayController(presentationData: presentationData, content: .forward(savedMessages: true, text: messageIds.count == 1 ? presentationData.strings.Conversation_ForwardTooltip_SavedMessages_One : presentationData.strings.Conversation_ForwardTooltip_SavedMessages_Many), elevatedLayout: false, animateInAsReplacement: true, action: { [weak self] action in
            if let self, action == .info {
                let _ = (self.context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: self.context.account.peerId))
                |> deliverOnMainQueue).start(next: { [weak self] peer in
                    guard let self, let peer else {
                        return
                    }
                    guard let navigationController = self.controller?.navigationController as? NavigationController else {
                        return
                    }
                    self.context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: self.context, chatLocation: .peer(peer)))
                })
            }
            return false
        }), in: .current)
        
        self.performNavigationButtonAction?(.selectionDone, nil, nil)
        
        let _ = (enqueueMessages(account: self.context.account, peerId: self.context.account.peerId, messages: messageIds.sorted().map { id -> EnqueueMessage in
            return .forward(source: id, threadId: nil, grouping: .auto, attributes: [], correlationId: nil)
        })
        |> deliverOnMainQueue).startStandalone(next: { [weak self] messageIds in
            if let self {
                let signals: [Signal<Bool, NoError>] = messageIds.compactMap({ id -> Signal<Bool, NoError>? in
                    guard let id = id else {
                        return nil
                    }
                    return self.context.account.pendingMessageManager.pendingMessageStatus(id)
                        |> mapToSignal { status, _ -> Signal<Bool, NoError> in
                            if status != nil {
                                return .never()
                            } else {
                                return .single(true)
                            }
                        }
                        |> take(1)
                })
                self.activeActionDisposable.set((combineLatest(signals)
                |> deliverOnMainQueue).startStrict())
            }
        })
    }

    func forwardMessages(messageIds: Set<EngineMessage.Id>?) {
        if let messageIds = messageIds ?? self.state.selectedMessageIds, !messageIds.isEmpty {
            let sortedMessageIds = messageIds.sorted()
            // MARK: NAGRAM — 资料页转发按用户配置支持切换为底部头像宫格，并在列表模式下补齐文件夹/联系人/转发预览
            if NagramSettings.shared.resolvedForwardPickerStyle(for: .chatForward) == .gridSheet {
                let _ = (self.context.engine.data.get(
                    EngineDataList(sortedMessageIds.map(TelegramEngine.EngineData.Item.Messages.Message.init))
                )
                |> deliverOnMainQueue).startStandalone(next: { [weak self] fetched in
                    guard let strongSelf = self else { return }
                    let rawMessages = fetched.compactMap { $0?._asMessage() }
                    guard !rawMessages.isEmpty else { return }
                    let shareController = strongSelf.context.sharedContext.makeShareScreen(context: strongSelf.context, params: ShareControllerParams(
                        subject: .messages(rawMessages),
                        updatedPresentationData: strongSelf.controller?.updatedPresentationData,
                        completed: { [weak self] _ in
                            self?.performNavigationButtonAction?(.selectionDone, nil, nil)
                        }
                    ))
                    strongSelf.controller?.present(shareController, in: .window(.root))
                })
                return
            }

            let defaultForwardOptions: ChatInterfaceForwardOptionsState? = NagramSettings.shared.forwardHideSenderNamesByDefault ? ChatInterfaceForwardOptionsState(hideNames: true, hideCaptions: false, unhideNamesOnCaptionChange: false) : nil
            let peerSelectionController = self.context.sharedContext.makePeerSelectionController(PeerSelectionControllerParams(context: self.context, updatedPresentationData: self.controller?.updatedPresentationData, filter: [.onlyWriteable, .excludeDisabled, .doNotSearchMessages, .displaySearchPeerDetails, .displayChatListRows], hasFilters: NagramSettings.shared.showFoldersInShareSheet, hasContactSelector: NagramSettings.shared.forwardPickerShowContacts, multipleSelection: true, forwardedMessageIds: sortedMessageIds, forwardOptionsState: defaultForwardOptions, selectForumThreads: true))
            peerSelectionController.multiplePeersSelected = { [weak self, weak peerSelectionController] peers, peerMap, messageText, mode, forwardOptions, _ in
                guard let strongSelf = self, let strongController = peerSelectionController else {
                    return
                }
                strongController.dismiss()

                var result: [EnqueueMessage] = []
                if messageText.string.count > 0 {
                    let inputText = convertMarkdownToAttributes(messageText)
                    for text in breakChatInputText(trimChatInputText(inputText)) {
                        if text.length != 0 {
                            var attributes: [EngineMessage.Attribute] = []
                            let entities = generateTextEntities(text.string, enabledTypes: .all, currentEntities: generateChatInputTextEntities(text))
                            if !entities.isEmpty {
                                attributes.append(TextEntitiesMessageAttribute(entities: entities))
                            }
                            result.append(.message(text: text.string, attributes: attributes, inlineStickers: [:], mediaReference: nil, threadId: nil, replyToMessageId: nil, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: []))
                        }
                    }
                }
                
                var attributes: [EngineMessage.Attribute] = []
                attributes.append(ForwardOptionsMessageAttribute(hideNames: forwardOptions?.hideNames == true, hideCaptions: forwardOptions?.hideCaptions == true))
                
                result.append(contentsOf: messageIds.map { messageId -> EnqueueMessage in
                    return .forward(source: messageId, threadId: nil, grouping: .auto, attributes: attributes, correlationId: nil)
                })
                
                var displayPeers: [EnginePeer] = []
                for peer in peers {
                    let _ = (enqueueMessages(account: strongSelf.context.account, peerId: peer.id, messages: result)
                    |> deliverOnMainQueue).startStandalone(next: { messageIds in
                        if let strongSelf = self {
                            let signals: [Signal<Bool, NoError>] = messageIds.compactMap({ id -> Signal<Bool, NoError>? in
                                guard let id = id else {
                                    return nil
                                }
                                return strongSelf.context.account.pendingMessageManager.pendingMessageStatus(id)
                                |> mapToSignal { status, _ -> Signal<Bool, NoError> in
                                    if status != nil {
                                        return .never()
                                    } else {
                                        return .single(true)
                                    }
                                }
                                |> take(1)
                            })
                            if strongSelf.shareStatusDisposable == nil {
                                strongSelf.shareStatusDisposable = MetaDisposable()
                            }
                            strongSelf.shareStatusDisposable?.set((combineLatest(signals)
                            |> deliverOnMainQueue).startStrict())
                        }
                    })
                    
                    if case let .secretChat(secretPeer) = peer {
                        if let peer = peerMap[secretPeer.regularPeerId] {
                            displayPeers.append(peer)
                        }
                    } else {
                        displayPeers.append(peer)
                    }
                }
                    
                let presentationData = strongSelf.context.sharedContext.currentPresentationData.with { $0 }
                let text: String
                var savedMessages = false
                if displayPeers.count == 1, let peerId = displayPeers.first?.id, peerId == strongSelf.context.account.peerId {
                    text = messageIds.count == 1 ? presentationData.strings.Conversation_ForwardTooltip_SavedMessages_One : presentationData.strings.Conversation_ForwardTooltip_SavedMessages_Many
                    savedMessages = true
                } else {
                    if displayPeers.count == 1, let peer = displayPeers.first {
                        var peerName = peer.id == strongSelf.context.account.peerId ? presentationData.strings.DialogList_SavedMessages : peer.displayTitle(strings: presentationData.strings, displayOrder: presentationData.nameDisplayOrder)
                        peerName = peerName.replacingOccurrences(of: "**", with: "")
                        text = messageIds.count == 1 ? presentationData.strings.Conversation_ForwardTooltip_Chat_One(peerName).string : presentationData.strings.Conversation_ForwardTooltip_Chat_Many(peerName).string
                    } else if displayPeers.count == 2, let firstPeer = displayPeers.first, let secondPeer = displayPeers.last {
                        var firstPeerName = firstPeer.id == strongSelf.context.account.peerId ? presentationData.strings.DialogList_SavedMessages : firstPeer.displayTitle(strings: presentationData.strings, displayOrder: presentationData.nameDisplayOrder)
                        firstPeerName = firstPeerName.replacingOccurrences(of: "**", with: "")
                        var secondPeerName = secondPeer.id == strongSelf.context.account.peerId ? presentationData.strings.DialogList_SavedMessages : secondPeer.displayTitle(strings: presentationData.strings, displayOrder: presentationData.nameDisplayOrder)
                        secondPeerName = secondPeerName.replacingOccurrences(of: "**", with: "")
                        text = messageIds.count == 1 ? presentationData.strings.Conversation_ForwardTooltip_TwoChats_One(firstPeerName, secondPeerName).string : presentationData.strings.Conversation_ForwardTooltip_TwoChats_Many(firstPeerName, secondPeerName).string
                    } else if let peer = displayPeers.first {
                        var peerName = peer.displayTitle(strings: presentationData.strings, displayOrder: presentationData.nameDisplayOrder)
                        peerName = peerName.replacingOccurrences(of: "**", with: "")
                        text = messageIds.count == 1 ? presentationData.strings.Conversation_ForwardTooltip_ManyChats_One(peerName, "\(displayPeers.count - 1)").string : presentationData.strings.Conversation_ForwardTooltip_ManyChats_Many(peerName, "\(displayPeers.count - 1)").string
                    } else {
                        text = ""
                    }
                }

                strongSelf.controller?.present(UndoOverlayController(presentationData: presentationData, content: .forward(savedMessages: savedMessages, text: text), elevatedLayout: false, animateInAsReplacement: true, action: { action in
                    if savedMessages, let self, action == .info {
                        let _ = (self.context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: self.context.account.peerId))
                        |> deliverOnMainQueue).start(next: { [weak self] peer in
                            guard let self, let peer else {
                                return
                            }
                            guard let navigationController = self.controller?.navigationController as? NavigationController else {
                                return
                            }
                            self.context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: self.context, chatLocation: .peer(peer), forceOpenChat: true))
                        })
                    }
                    return false
                }), in: .current)
            }
            peerSelectionController.peerSelected = { [weak self, weak peerSelectionController] peer, threadId in
                let peerId = peer.id
                
                if let strongSelf = self, let _ = peerSelectionController {
                    if peerId == strongSelf.context.account.peerId {
                        // MARK: NAGRAM
                        strongSelf.saveMessagesToSavedMessages(messageIds: messageIds)
                        if let peerSelectionController = peerSelectionController {
                            peerSelectionController.dismiss()
                        }
                    } else if NagramSettings.shared.forwardPickerDirectSendOnSingleTap {
                        // MARK: NAGRAM — 列表单选直接发送
                        var attributes: [EngineMessage.Attribute] = []
                        if let defaultForwardOptions {
                            attributes.append(ForwardOptionsMessageAttribute(hideNames: defaultForwardOptions.hideNames, hideCaptions: defaultForwardOptions.hideCaptions))
                        }
                        let result = sortedMessageIds.map { messageId -> EnqueueMessage in
                            return .forward(source: messageId, threadId: threadId, grouping: .auto, attributes: attributes, correlationId: nil)
                        }
                        let _ = (enqueueMessages(account: strongSelf.context.account, peerId: peerId, messages: result)
                        |> deliverOnMainQueue).startStandalone()
                        let presentationData = strongSelf.context.sharedContext.currentPresentationData.with { $0 }
                        let peerName = peer.displayTitle(strings: presentationData.strings, displayOrder: presentationData.nameDisplayOrder).replacingOccurrences(of: "**", with: "")
                        let text = sortedMessageIds.count == 1 ? presentationData.strings.Conversation_ForwardTooltip_Chat_One(peerName).string : presentationData.strings.Conversation_ForwardTooltip_Chat_Many(peerName).string
                        strongSelf.controller?.present(UndoOverlayController(presentationData: presentationData, content: .forward(savedMessages: false, text: text), elevatedLayout: false, animateInAsReplacement: true, action: { _ in return false }), in: .current)
                        strongSelf.performNavigationButtonAction?(.selectionDone, nil, nil)
                        peerSelectionController?.dismiss()
                    } else {
                        let _ = (ChatInterfaceState.update(engine: strongSelf.context.engine, peerId: peerId, threadId: threadId, { currentState in
                            return currentState.withUpdatedForwardMessageIds(sortedMessageIds).withUpdatedForwardOptionsState(defaultForwardOptions)
                        })
                        |> deliverOnMainQueue).startStandalone(completed: {
                            if let strongSelf = self {
                                let proceed: (ChatController) -> Void = { chatController in
                                    strongSelf.performNavigationButtonAction?(.selectionDone, nil, nil)
                                    
                                    if let navigationController = strongSelf.controller?.navigationController as? NavigationController {
                                        var viewControllers = navigationController.viewControllers
                                        if threadId != nil {
                                            viewControllers.insert(chatController, at: viewControllers.count - 2)
                                        } else {
                                            viewControllers.insert(chatController, at: viewControllers.count - 1)
                                        }
                                        navigationController.setViewControllers(viewControllers, animated: false)
                                        
                                        strongSelf.activeActionDisposable.set((chatController.ready.get()
                                        |> filter { $0 }
                                        |> take(1)
                                        |> deliverOnMainQueue).startStrict(next: { [weak navigationController] _ in
                                            viewControllers.removeAll(where: { $0 is PeerSelectionController })
                                            navigationController?.setViewControllers(viewControllers, animated: true)
                                        }))
                                    }
                                }
                                
                                if let threadId = threadId {
                                    let _ = (strongSelf.context.sharedContext.chatControllerForForumThread(context: strongSelf.context, peerId: peerId, threadId: threadId)
                                    |> deliverOnMainQueue).startStandalone(next: { chatController in
                                        proceed(chatController)
                                    })
                                } else {
                                    let chatController = strongSelf.context.sharedContext.makeChatController(context: strongSelf.context, chatLocation: .peer(id: peerId), subject: .none, botStart: nil, mode: .standard(.default), params: nil)
                                    proceed(chatController)
                                }
                            }
                        })
                    }
                }
            }
            self.controller?.push(peerSelectionController)
        }
    }
}
