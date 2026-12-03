import Foundation
import CoreGraphics

/// A root list's folder: All Chats or a chat folder (`ChatListFilterTabEntryId`).
public enum ChatListV2FolderId: Hashable {
    case all
    case filter(Int32)
}

/// The folders in the order the tabs and the pager show them (`ChatListControllerImpl.reloadFilters`): the server's
/// order, except that a non-premium account has All Chats first; All Chats is added first when the server's list lacks
/// it (`ChatListContainerNode.updateAvailableFilters`).
///
/// MARK: NAGRAM — `hidesAll` leaves All Chats out while another folder exists (`hideAllChatsFolder`, CLC:4103-4119,
/// 4185-4202); alone it stays.
public func chatListV2FolderOrder(items: [ChatListV2FolderId], isPremium: Bool?, hidesAll: Bool = false) -> [ChatListV2FolderId] {
    let hidesAll = hidesAll && items.contains(where: { $0 != .all })
    var result: [ChatListV2FolderId] = []
    for item in items {
        if hidesAll, case .all = item {
            continue
        }
        if case .all = item, isPremium == false, !result.isEmpty {
            result.insert(item, at: 0)
        } else {
            result.append(item)
        }
    }
    if !hidesAll && !result.contains(.all) {
        result.insert(.all, at: 0)
    }
    return result
}

/// MARK: NAGRAM — The folder to fall back to when the wanted one is not among the folders: All Chats while it is one of
/// them, else the first folder (All Chats hidden, `resolvedItems.first?.id ?? .all`, CLC:4162-4175).
public func chatListV2FallbackFolder(order: [ChatListV2FolderId]) -> ChatListV2FolderId {
    if order.contains(.all) {
        return .all
    }
    return order.first ?? .all
}

/// The folder selected after the folders changed: the server's first folder at the first update; the selected one while
/// it exists; else the nearest folder before it that still exists, else All Chats. (`reloadFilters` searches from two
/// before the removed folder, skipping the one just before it, and traps when the removed folder was first; v2 takes the
/// nearest.)
///
/// MARK: NAGRAM — `first` may be a configured startup folder that no longer exists, and All Chats may be hidden: both
/// fall back as `chatListV2FallbackFolder` does.
public func chatListV2ResolvedFolderSelection(selected: ChatListV2FolderId?, previousOrder: [ChatListV2FolderId], order: [ChatListV2FolderId], first: ChatListV2FolderId) -> ChatListV2FolderId {
    guard let selected else {
        return order.contains(first) ? first : chatListV2FallbackFolder(order: order)
    }
    if order.contains(selected) {
        return selected
    }
    if let index = previousOrder.firstIndex(of: selected) {
        for candidate in previousOrder[..<index].reversed() {
            if order.contains(candidate) {
                return candidate
            }
        }
    }
    return chatListV2FallbackFolder(order: order)
}

/// The pages that exist: the selected folder and its neighbours (`ChatListContainerNode`, CLCN:1170-1183).
public func chatListV2PageIds(order: [ChatListV2FolderId], selected: ChatListV2FolderId) -> [ChatListV2FolderId] {
    guard let index = order.firstIndex(of: selected) else {
        return []
    }
    return Array(order[max(0, index - 1) ... min(order.count - 1, index + 1)])
}

/// Which way the pager's swipe may go (`InteractiveTransitionGestureRecognizerDirections`).
public enum ChatListV2PagerDirections: Equatable {
    case none
    /// Both ways from the middle (`[.leftCenter, .rightCenter]`).
    case both
    /// Only towards the next folder, the finger moving left (`[.leftCenter]`); for the tab bar's swipe, towards the
    /// next tab.
    case towardsNext
    /// Only with the finger moving right (`[.rightCenter]`): towards the previous folder; for the tab bar's swipe,
    /// towards the previous tab.
    case towardsPrevious
    /// Only rightwards from the left edge, the story camera (`[.rightEdge]`).
    case rightFromLeftEdge
}

/// The pager's directions at touch-down (CLCN:559-589): none unless there is more than one folder or story posting is
/// available outside a call; root only; none while the list is pulled past the strip, or in edit mode; while the list
/// moves, only towards the next folder from the first, and none with one folder; one folder swipes only from the left
/// edge.
///
/// Where the list is a tab and the tab bar takes swipes (`leavesOutwardSwipesToTabs`), the swipe away from the other
/// folders at the first and the last folder (`lastFolderSelected`) is the tab bar's swipe between tabs
/// (`chatListV2TabSwipeDirections`), and so is every swipe with one folder: the story camera's swipe gives way to it
/// (`chatListV2PagerOpensStoryCamera` needs a rightward direction, which the first folder no longer has). On the last
/// folder a free account may switch to, with locked ones after it, the swipe on stays the pager's: it shows the folders
/// limit (that folder is not the order's last).
public func chatListV2PagerDirections(folderCount: Int, storyPostingAvailable: Bool, hasActiveCall: Bool, isRoot: Bool, offset: ChatListV2ScrollOffset, storiesInset: CGFloat, isListMoving: Bool, firstFolderSelected: Bool, isEditing: Bool, lastFolderSelected: Bool = false, leavesOutwardSwipesToTabs: Bool = false) -> ChatListV2PagerDirections {
    if leavesOutwardSwipesToTabs {
        if isEditing || !isRoot || folderCount <= 1 {
            return .none
        }
        if case let .known(value) = offset, value < -storiesInset {
            return .none
        }
        if firstFolderSelected {
            return .towardsNext
        } else if lastFolderSelected {
            return .towardsPrevious
        }
        return .both
    }
    if isEditing || !isRoot {
        return .none
    }
    if !(folderCount > 1 || (storyPostingAvailable && !hasActiveCall)) {
        return .none
    }
    if case let .known(value) = offset, value < -storiesInset {
        return .none
    }
    if isListMoving {
        if folderCount <= 1 {
            return .none
        } else if firstFolderSelected {
            return .towardsNext
        }
    }
    return folderCount > 1 ? .both : .rightFromLeftEdge
}

/// What the pager leaves to the tab bar's swipe between tabs (`ViewController.tabBarSwipeAllowedDirections`) where the
/// list is a tab and the tab bar takes swipes, under the pager's own conditions (the root list, not in edit mode, not
/// pulled past the strip) and with the pager's own drag over: both ways with one folder, to the previous tab at the
/// first folder and to the next one at the last, nothing in between.
public func chatListV2TabSwipeDirections(folderCount: Int, isRoot: Bool, offset: ChatListV2ScrollOffset, storiesInset: CGFloat, firstFolderSelected: Bool, lastFolderSelected: Bool, isEditing: Bool, isPagerMoving: Bool) -> ChatListV2PagerDirections {
    if isEditing || !isRoot || isPagerMoving {
        return .none
    }
    if case let .known(value) = offset, value < -storiesInset {
        return .none
    }
    if folderCount <= 1 || (firstFolderSelected && lastFolderSelected) {
        return .both
    } else if firstFolderSelected {
        return .towardsPrevious
    } else if lastFolderSelected {
        return .towardsNext
    }
    return .none
}

/// The drag's resistance past the first or last folder (CLCN:673-678).
public func chatListV2PagerRubberBand(_ offset: CGFloat) -> CGFloat {
    let range: CGFloat = 600.0
    let coefficient: CGFloat = 0.4
    return (1.0 - (1.0 / ((offset * coefficient / range) + 1.0))) * range
}

/// Whether the pager's drag can open the story camera (CLCN:620-624): a compact screen on its first folder, a swipe that
/// may go right, story posting available, no call.
public func chatListV2PagerOpensStoryCamera(isCompact: Bool, firstFolderSelected: Bool, allowsRightward: Bool, storyPostingAvailable: Bool, hasActiveCall: Bool) -> Bool {
    return isCompact && firstFolderSelected && allowsRightward && storyPostingAvailable && !hasActiveCall
}

/// The pager's fraction for a drag (positive: the finger moved right, towards the previous folder). With the story
/// camera (`chatListV2PagerOpensStoryCamera`) a rightward drag on the first folder is the camera's: the pages stay.
public func chatListV2PagerFraction(translation: CGFloat, width: CGFloat, selectedIndex: Int, maxIndex: Int, storyCamera: Bool = false) -> CGFloat {
    guard width > 0.0 else {
        return 0.0
    }
    if selectedIndex <= 0 && translation > 0.0 {
        if storyCamera {
            return 0.0
        }
        return chatListV2PagerRubberBand(translation) / width
    }
    if selectedIndex >= maxIndex && translation < 0.0 {
        return -chatListV2PagerRubberBand(-translation) / width
    }
    return translation / width
}

/// The folder a release settles on (CLCN:746-801): a velocity above 10 pt/s decides in the direction of travel (and
/// against it keeps the folder); otherwise past half the width switches.
///
/// MARK: NAGRAM — `wraps`: towards the next folder from the last one settles on the first (`chatListFolderSwipeWraps`,
/// CLCN:925-931).
public func chatListV2PagerReleaseIndex(translation: CGFloat, velocity: CGFloat, width: CGFloat, selectedIndex: Int, maxIndex: Int, wraps: Bool = false) -> Int {
    var towardsNext: Bool?
    if abs(velocity) > 10.0 {
        if translation < 0.0 {
            towardsNext = velocity < 0.0 ? true : nil
        } else {
            towardsNext = velocity > 0.0 ? false : nil
        }
    } else if abs(translation) > width / 2.0 {
        towardsNext = translation < 0.0
    }
    guard let towardsNext else {
        return selectedIndex
    }
    if towardsNext {
        if wraps && maxIndex > 0 && selectedIndex >= maxIndex {
            return 0
        }
        return min(selectedIndex + 1, maxIndex)
    } else {
        return max(selectedIndex - 1, 0)
    }
}

/// The offset a page that is not current goes to so that switching to it leaves the header as it is (CLCN:825-842,
/// `ChatListNavigationOffset`), or nil to leave it: with the header unfolded, the header's own offset (loading the
/// page's top when it is scrolled past it); with the header folded, the fold for a page inside it.
///
/// MARK: NAGRAM — `searchFold`: the screen's fold, 0 for a header without a search field. Such a header is never
/// unfolded by a positive offset: a page keeps its place, as the old list leaves it (CLN:4121-4125), unless the stories
/// strip is open (the header's own offset) or the page itself is above its top (back to it).
public func chatListV2MatchedOffset(current: ChatListV2ScrollOffset, other: ChatListV2ScrollOffset, searchFold: CGFloat = ChatListV2HeaderMetrics.searchFold) -> CGFloat? {
    if case .none = other {
        return nil
    }
    let header = chatListV2HeaderInput(current, searchFold: searchFold)
    if header < searchFold {
        if case let .known(value) = other, abs(value - header) < 0.5 {
            return nil
        }
        return header
    }
    if case let .known(value) = other, value < searchFold {
        return searchFold
    }
    return nil
}
