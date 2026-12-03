import Foundation

/// A shared-media kind's state in the profile's local history view: messages present, known empty, or still loading
/// (the view has a gap to fill).
public enum PeerInfoPaneLoadState: Equatable {
    case present
    case empty
    case loading
}

/// The profile's tabs, all or nothing (`peerInfoAvailableMediaPanes`; the user's decision of 2026-11-12 keeps it for v2):
/// before the first full load, nil while any kind is still loading, so no partial strip is shown; then the present kinds
/// in order, also while a kind loads again later.
public func peerInfoAvailablePanes(_ states: [(PeerInfoPaneKey, PeerInfoPaneLoadState)], loadedOnce: Bool) -> [PeerInfoPaneKey]? {
    var result: [PeerInfoPaneKey] = []
    var hasNonLoaded = false
    for (key, state) in states {
        switch state {
        case .present:
            result.append(key)
        case .empty:
            break
        case .loading:
            hasNonLoaded = true
        }
    }
    if !hasNonLoaded || loadedOnce {
        return result
    } else {
        return nil
    }
}

/// Whether the profile has stories, for its tabs: the cached answer when there is one. A story list never cached (nil)
/// is unknown while the screen waits for it (today's screen, whose `ready` waits on it), and no stories otherwise (v2:
/// the user's decision of 2026-11-12, "If a profile's story list has never been cached, then don't wait"); Posts is then
/// inserted when the stories arrive.
public func peerInfoStoriesKnown(_ hasStories: Bool?, waitsForUncachedStories: Bool) -> Bool? {
    if let hasStories {
        return hasStories
    }
    return waitsForUncachedStories ? nil : false
}

/// Whether the profile data reads a story list state. A `PeerStoryListContext` publishes states before its local read
/// (`isCacheRead` false), which `peerInfoStoriesKnown` would take for "never cached": v2 skips them, so a cached list is
/// in the first data. The read is local, never a network wait, and every state after it carries `isCacheRead`, so a
/// subscriber that attaches late (it sees only the latest state) never waits for the server. Today's screen reads every
/// state, as before.
public func peerInfoUsesStoryListState(isCacheRead: Bool, waitsForUncachedStories: Bool) -> Bool {
    return waitsForUncachedStories || isCacheRead
}

/// What the profile's tabs do when Posts appears among them while another tab is open.
public enum PeerInfoStoriesAppearing: Equatable {
    /// Posts becomes the open tab (today's screen, since 2023's stories).
    case select
    /// The open tab stays open and selected (v2, the user's decision of 2026-11-12).
    case keepOpenTab
    /// A profile opened on a story album: Posts becomes the open tab until the user switches tabs, then as `.keepOpenTab`.
    case selectUntilUserSwitchesTabs
}

public func peerInfoSelectsAppearingStories(_ rule: PeerInfoStoriesAppearing, userSwitchedTabs: Bool) -> Bool {
    switch rule {
    case .select:
        return true
    case .keepOpenTab:
        return false
    case .selectUntilUserSwitchesTabs:
        return !userSwitchedTabs
    }
}

/// v2's rule for Posts appearing: the open tab stays, except for an entry that opens on Posts (a story album), which
/// lands there when Posts arrives after the first data.
public func profileStoriesAppearing(entry: ProfileEntry) -> PeerInfoStoriesAppearing {
    if profileInitialPaneKey(entry: entry, availablePanes: [.stories]) == .stories {
        return .selectUntilUserSwitchesTabs
    }
    return .keepOpenTab
}

// MARK: NAGRAM — select an explicit destination if its content arrives after the profile opens.
public func profileLatePaneKey(entry: ProfileEntry, initialPaneKey: PeerInfoPaneKey?) -> PeerInfoPaneKey? {
    return initialPaneKey == nil ? profileRequestedPaneKey(entry: entry) : nil
}

public enum ProfileLatePanePinStep: Equatable {
    case keepWaiting
    case pin
    case stopWaiting
}

/// The first available tab may be a fallback. A swipe or a later change to a different tab ends the wait.
public func profileLatePanePinStep(target: PeerInfoPaneKey, previousPaneKey: PeerInfoPaneKey?, currentPaneKey: PeerInfoPaneKey?, reportedByTheTabs: Bool) -> ProfileLatePanePinStep {
    if currentPaneKey == previousPaneKey {
        return reportedByTheTabs ? .stopWaiting : .keepWaiting
    }
    if currentPaneKey == target {
        return .pin
    }
    if previousPaneKey == nil {
        return .keepWaiting
    }
    return .stopWaiting
}

/// Whether a coloured profile's colour reaches a tab: every tab but the chat panes (Saved Messages, its chats, Polls),
/// which keep their own background (the user's decision of 2026-11-12).
public func profilePaneUsesProfileColor(_ key: PeerInfoPaneKey) -> Bool {
    switch key {
    case .savedMessages, .savedMessagesChats, .polls:
        return false
    default:
        return true
    }
}
