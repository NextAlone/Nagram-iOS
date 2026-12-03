import Foundation
import AsyncDisplayKit
import SearchUI
import SearchBarNode

// MARK: NAGRAM — the tab bar's search field as a chat list search's bar (CLC:4896-4899). Both chat list screens open the
// search with an external bar and hand it the tab bar's field (`ViewController.currentTabBarSearchNode`); this keeps
// `SearchBarNode` out of the modules that only pass the node along. Returns whether the node was a search bar.
@discardableResult
public func nagramAttachTabBarSearchBar(_ node: ASDisplayNode?, to searchDisplayController: SearchDisplayController) -> Bool {
    guard let searchBarNode = node as? SearchBarNode else {
        return false
    }
    searchDisplayController.setSearchBar(searchBarNode)
    searchBarNode.activate()
    return true
}
