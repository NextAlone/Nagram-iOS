import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import AccountContext
import ContextUI
import AvatarNode
import NagramSettings

// MARK: NAGRAM — 最近会话返回菜单
// Moved here from `PeerInfoScreenImpl` (which still forwards to it) so the chat, the legacy profile and profile v2
// share one implementation.
extension PeerInfoChatMenus {
    public static func displayNagramRecentChatsMenu(context: AccountContext, parentController: ViewController, sourceView: UIView, navigationController: NavigationController, gesture: ContextGesture, useBackAnimation: Bool, excludePeerId: EnginePeer.Id?, fallback: @escaping () -> Void) {
        guard NagramSettings.shared.recentChatsEnabled else {
            fallback()
            return
        }
        
        let peerIds = Array(NagramSettings.shared.recentChatIds(accountPeerId: context.account.peerId.toInt64()).map(EnginePeer.Id.init).filter { peerId in
            if let excludePeerId {
                return peerId != excludePeerId
            }
            return true
        }.prefix(25))
        guard !peerIds.isEmpty else {
            fallback()
            return
        }
        
        let peerMap = EngineDataMap(
            Set(peerIds).map(TelegramEngine.EngineData.Item.Peer.Peer.init)
        )
        let _ = (context.engine.data.get(
            peerMap
        )
        |> deliverOnMainQueue).startStandalone(next: { [weak parentController, weak sourceView, weak navigationController] peerMap in
            guard let parentController, let sourceView else {
                return
            }
            
            let presentationData = context.sharedContext.currentPresentationData.with { $0 }
            let avatarSize = CGSize(width: 28.0, height: 28.0)
            var items: [ContextMenuItem] = []
            
            for peerId in peerIds {
                guard let maybePeer = peerMap[peerId], let peer = maybePeer else {
                    continue
                }
                
                let isSavedMessages = peer.id == context.account.peerId
                let title: String
                let iconSource: ContextMenuActionItemIconSource?
                if isSavedMessages {
                    title = presentationData.strings.DialogList_SavedMessages
                    iconSource = nil
                } else {
                    title = peer.displayTitle(strings: presentationData.strings, displayOrder: presentationData.nameDisplayOrder)
                    iconSource = ContextMenuActionItemIconSource(size: avatarSize, signal: peerAvatarCompleteImage(account: context.account, peer: peer, size: avatarSize))
                }
                
                items.append(.action(ContextMenuActionItem(text: title, icon: { _ in
                    if isSavedMessages {
                        return generateAvatarImage(size: avatarSize, icon: savedMessagesIcon, iconScale: 0.5, color: .blue)
                    }
                    return nil
                }, iconSource: iconSource, action: { _, f in
                    f(.default)
                    
                    guard let navigationController else {
                        return
                    }
                    
                    context.sharedContext.navigateToChatController(NavigateToChatControllerParams(
                        navigationController: navigationController,
                        context: context,
                        chatLocation: .peer(peer),
                        useBackAnimation: useBackAnimation,
                        animated: true
                    ))
                })))
            }
            
            if items.isEmpty {
                fallback()
                return
            }
            
            let contextController = makeContextController(presentationData: presentationData, source: .reference(PeerInfoControllerContextReferenceContentSource(controller: parentController, sourceView: sourceView, insets: UIEdgeInsets(), contentInsets: UIEdgeInsets(top: 0.0, left: -15.0, bottom: 0.0, right: -15.0))), items: .single(ContextController.Items(content: .list(items))), gesture: gesture)
            parentController.presentInGlobalOverlay(contextController)
        })
    }
}
