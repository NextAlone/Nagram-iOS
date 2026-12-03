import Foundation
import UIKit
import Display
import AsyncDisplayKit
import ContextUI
// MARK: NAGRAM
import NagramSettingsUI

extension PeerInfoScreenNode {
    func openNagramAccountInfoContextMenu(copyItems: [PeerInfoNagramAccountInfoCopyItem], node: ASDisplayNode, gesture: ContextGesture?) {
        guard let controller = self.controller, let sourceNode = node as? ContextExtractedContentContainingNode else { return }
        NagramProfileAccountInfo.presentCopyMenu(copyItems, source: PeerInfoContextExtractedContentSource(sourceNode: sourceNode), gesture: gesture, presentationData: self.presentationData, controller: controller)
    }
}
