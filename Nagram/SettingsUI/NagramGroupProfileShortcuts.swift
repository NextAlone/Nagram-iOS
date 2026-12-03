import NagramSettings
import ProfileModel

/// Keep the edit page's permission checks, ordering, and comments when showing selected settings on a group profile.
public func nagramGroupProfileShortcutSections(_ facts: ProfileGroupEditFacts, visible: Set<NagramGroupProfileSettingItem>) -> [[ProfileEditRow]] {
    guard !visible.isEmpty else { return [] }
    return profileGroupEditSections(facts).compactMap { section in
        let rows = section.filter { visible.contains(nagramGroupSetting($0)) }
        return rows.isEmpty ? nil : rows
    }
}

private func nagramGroupSetting(_ row: ProfileEditRow) -> NagramGroupProfileSettingItem {
    switch row {
    case .groupType: return .groupType
    case .groupChatHistory: return .history
    case .groupInviteLinks: return .inviteLinks
    case .groupLinkedChannel: return .linkedChannel
    case .groupReactions: return .reactions
    case .groupAppearance: return .appearance
    case .groupTopics, .groupTopicsInfo: return .topics
    case .groupMembers: return .members
    case .groupPermissions: return .permissions
    case .groupAdmins: return .admins
    case .groupMemberRequests: return .memberRequests
    case .groupRemovedUsers: return .removedUsers
    case .groupRecentActions: return .recentActions
    case .groupCommunity, .groupRemoveFromCommunity, .groupAddToCommunity, .groupAddToCommunityInfo: return .community
    case .deleteGroup: return .deleteGroup
    default: return .other
    }
}
