import AsyncDisplayKit
import ContextUI
import Display
import Foundation
import TelegramCore
import UIKit
// MARK: NAGRAM
import NagramSettingsUI

extension PeerInfoScreenNode {
    func openNagramAccountInfoContextMenu(copyItems: [PeerInfoNagramAccountInfoCopyItem], node: ASDisplayNode, gesture: ContextGesture?) {
        guard let controller = self.controller, let sourceNode = node as? ContextExtractedContentContainingNode else { return }
        NagramProfileAccountInfo.presentCopyMenu(copyItems, source: PeerInfoContextExtractedContentSource(sourceNode: sourceNode), gesture: gesture, presentationData: self.presentationData, controller: controller)
    }

    func tapNagramOriginalName(peer: EnginePeer) {
        guard let controller = self.controller else { return }
        NagramContactOriginalNameService.shared.handleTap(peer: peer, context: self.context, presentationData: self.presentationData, controller: controller)
    }

    func openNagramOriginalNameContextMenu(peer: EnginePeer, node: ASDisplayNode, gesture: ContextGesture?) {
        guard let controller = self.controller, let sourceNode = node as? ContextExtractedContentContainingNode else { return }
        NagramContactOriginalNameService.shared.presentContextMenu(peer: peer, source: PeerInfoContextExtractedContentSource(sourceNode: sourceNode), gesture: gesture, context: self.context, presentationData: self.presentationData, controller: controller)
    }
}
