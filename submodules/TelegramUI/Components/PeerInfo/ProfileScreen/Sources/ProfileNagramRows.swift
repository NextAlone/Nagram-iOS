import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import TelegramStringFormatting
import AccountContext
import TranslateUI
import PeerInfoData
import PeerInfoPaneNode
import ProfileModel
import NagramSettings
import NagramStrings

// MARK: NAGRAM
// The fork's additions to profile v2's page, ported from the legacy screen (`PeerInfoProfileItems.swift`,
// `PeerInfoScreen.swift`): the profile tabs' customisation, the account info row (ID / DC / registration date), the
// common groups' messages row, the chat's own switches and the group settings shortcuts' mapping.

/// A group's or channel's local remark (`nagramPeerRemarkSignal`) and whether its editor is available.
struct ProfileNagramPeerRemark: Equatable {
    var text: String?
    var canEdit: Bool = false
}

/// The title's long press takes only touches on the name (`shouldReceive`), as the legacy screen's recognizer delegate.
final class ProfileNagramTitleGestureDelegate: NSObject, UIGestureRecognizerDelegate {
    var shouldReceive: ((UITouch) -> Bool)?

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        return self.shouldReceive?(touch) ?? false
    }
}

/// The tab an entry names, whether the data has it or not (the legacy screen's `initialPaneKey`): an explicit open shows
/// it for this visit even when the tab is hidden.
func profileNagramEntryPaneKey(_ entry: ProfileEntry) -> PeerInfoPaneKey? {
    let allPanes: [PeerInfoPaneKey] = [.botPreview, .members, .stories, .gifts, .media, .savedMessagesChats, .savedMessages, .files, .music, .voice, .links, .gifs, .polls, .groupsInCommon, .similarChannels, .similarBots, .storyArchive]
    return profileInitialPaneKey(entry: entry, availablePanes: allPanes)
}

/// The legacy screen's `applyProfilePaneSettings(to:)`: the scope's tab order and hidden tabs applied to the data, once
/// per settings value. Returns whether the data's tabs were set.
func profileNagramApplyPaneSettings(to data: PeerInfoScreenData, settingsByScope: [NagramProfilePaneScope: NagramProfilePaneSettings], revealedPane: inout PeerInfoPaneKey?) -> Bool {
    guard let scope = data.profilePaneScope else {
        return false
    }
    let settings = settingsByScope[scope] ?? NagramSettings.shared.profilePaneSettings(for: scope)
    guard data.profilePaneSettings != settings else {
        return false
    }
    if let pane = revealedPane, !settings.isHidden(pane.nagramProfilePane) {
        revealedPane = nil
    }
    data.applyProfilePaneSettings(settings, revealing: revealedPane)
    return true
}

private func nagramFormattedRegistrationMonth(_ registrationDate: String, strings: PresentationStrings) -> String? {
    let components = registrationDate.components(separatedBy: ".")
    guard components.count == 2, let month = Int32(components[0]), let year = Int32(components[1]) else {
        return nil
    }
    return stringForMonth(strings: strings, month: month - 1, ofYear: year - 1900)
}

private func nagramFormattedRegistrationDate(_ result: NagramRegistrationDateResult, languageCode: String) -> String {
    switch result.kind {
    case .approximately:
        return NagramLocalization.shared.localizedString("Nagram.RegDate.Approximately", languageCode, args: result.date)
    case .newerThan:
        return NagramLocalization.shared.localizedString("Nagram.RegDate.Newer", languageCode, args: result.date)
    case .olderThan:
        return NagramLocalization.shared.localizedString("Nagram.RegDate.Older", languageCode, args: result.date)
    }
}

private func nagramRegistrationDateDisplayText(userId: Int64, fallbackRegistrationDate: String?, strings: PresentationStrings) -> (displayText: String, copyText: String?) {
    let languageCode = strings.baseLanguageCode
    if let table = NagramRegistrationDateTable.shared {
        let text = nagramFormattedRegistrationDate(table.estimate(userId: userId), languageCode: languageCode)
        return (text, text)
    }
    if let fallbackText = fallbackRegistrationDate.flatMap({ nagramFormattedRegistrationMonth($0, strings: strings) }) {
        return (NagramLocalization.shared.localizedString("Nagram.RegDate.LoadFailedWithFallback", languageCode, args: fallbackText), fallbackText)
    } else {
        return (ngI18n("Nagram.RegDate.LoadFailed", languageCode), nil)
    }
}

/// The account info row's text and what its menu copies (`nagram.showProfileId`, `nagram.showDC`, `nagram.showRegDate`):
/// a user's ID, DC and registration date; a group's or channel's ID in the Bot API's form (-100… / -…) and DC.
struct ProfileNagramAccountInfo {
    var text: String
    var copyItems: [(title: String, value: String)]
}

func profileNagramAccountInfo(data: PeerInfoScreenData, strings: PresentationStrings) -> ProfileNagramAccountInfo? {
    guard let peer = data.peer else {
        return nil
    }
    let settings = NagramSettings.shared
    let languageCode = strings.baseLanguageCode
    var components: [String] = []
    var copyItems: [(title: String, value: String)] = []
    func add(id: String, photo: TelegramMediaImageRepresentation?) {
        if settings.showProfileId {
            components.append(id)
            copyItems.append((ngI18n("Nagram.AccountInfo.CopyId", languageCode), id))
        }
        if settings.showDC, let cloudResource = photo?.resource as? CloudPeerPhotoSizeMediaResource {
            let dataCenter = "DC\(cloudResource.datacenterId)"
            components.append(dataCenter)
            copyItems.append((ngI18n("Nagram.AccountInfo.CopyDC", languageCode), dataCenter))
        }
    }
    switch peer {
    case let .user(user):
        let userId = user.id.id._internalGetInt64Value()
        add(id: "\(userId)", photo: user.smallProfileImage)
        if settings.showRegDate {
            let registrationDate = nagramRegistrationDateDisplayText(userId: userId, fallbackRegistrationDate: (data.cachedData as? CachedUserData)?.peerStatusSettings?.registrationDate, strings: strings)
            components.append(registrationDate.displayText)
            if let copyText = registrationDate.copyText {
                copyItems.append((ngI18n("Nagram.AccountInfo.CopyRegDate", languageCode), copyText))
            }
        }
    case let .channel(channel):
        add(id: "-100\(channel.id.id._internalGetInt64Value())", photo: channel.smallProfileImage)
    case let .legacyGroup(group):
        add(id: "-\(group.id.id._internalGetInt64Value())", photo: group.smallProfileImage)
    default:
        break
    }
    guard !components.isEmpty else {
        return nil
    }
    return ProfileNagramAccountInfo(text: components.joined(separator: " · "), copyItems: copyItems)
}

/// Which of the user's choices (Nagram ▸ group profile settings) a group's edit row belongs to: the legacy screen's
/// `nagramGroupProfileSettingItem`, by row instead of by item id. v2 has no location row.
func profileNagramGroupSettingItem(_ row: ProfileEditRow) -> NagramGroupProfileSettingItem {
    switch row {
    case .groupType:
        return .groupType
    case .groupInviteLinks:
        return .inviteLinks
    case .groupLinkedChannel:
        return .linkedChannel
    case .groupChatHistory:
        return .history
    case .groupMembers:
        return .members
    case .groupPermissions:
        return .permissions
    case .groupAdmins:
        return .admins
    case .groupMemberRequests:
        return .memberRequests
    case .groupRemovedUsers:
        return .removedUsers
    case .groupRecentActions:
        return .recentActions
    case .deleteGroup:
        return .deleteGroup
    case .groupReactions:
        return .reactions
    case .groupTopics, .groupTopicsInfo:
        return .topics
    case .groupAppearance:
        return .appearance
    case .groupCommunity, .groupRemoveFromCommunity, .groupAddToCommunity, .groupAddToCommunityInfo:
        return .community
    default:
        return .other
    }
}

/// A group's edit sections cut down to the rows the user chose to show on the group's page; empty sections dropped.
func profileNagramGroupShortcutSections(_ sections: [[ProfileEditRow]]) -> [[ProfileEditRow]] {
    let settings = NagramSettings.shared
    return sections.compactMap { section -> [ProfileEditRow]? in
        let rows = section.filter { settings.isGroupProfileSettingItemVisible(profileNagramGroupSettingItem($0)) }
        return rows.isEmpty ? nil : rows
    }
}

extension ProfileScreenComponent {
    static let nagramAccountInfoRowId = "nagram.accountInfo"
    static let nagramCommonGroupMessagesRowId = "nagram.commonGroupMessages"
    static let nagramRegexFilterRowId = "nagram.regexFilter"
    static let nagramAutoTranslateRowId = "nagram.autoTranslate"

    /// The fork's section at the page's end (the legacy `InfoSection.nagram`): the account info row with its copy menu,
    /// a user's messages in the groups in common, and, opened from the chat, the chat's regex filter and auto-translate
    /// switches. `contents` keeps the custom rows' contents across layouts, keyed by row id.
    static func nagramRows(data: PeerInfoScreenData, context: AccountContext, isOpenedFromChat: Bool, isMyProfile: Bool, threadId: Int64?, rowsContext c: ProfileBotRowsContext, contents: inout [String: ProfileInfoRowCustomContent]) -> [(row: ProfileInfoCardView.Row, interaction: ProfileRowInteraction)] {
        var result: [(row: ProfileInfoCardView.Row, interaction: ProfileRowInteraction)] = []
        let strings = c.strings
        let languageCode = strings.baseLanguageCode

        if let accountInfo = profileNagramAccountInfo(data: data, strings: strings) {
            let label = ngI18n("Nagram.AccountInfo", languageCode)
            let menu: [ProfileMenuEntry] = accountInfo.copyItems.map { item in
                return .item(ProfileMenuItem(kind: .nagramCopyAccountInfo(title: item.title), action: .nagramCopyText(item.value)))
            }
            let row = ProfileInfoCardView.Row(
                id: ProfileScreenComponent.nagramAccountInfoRowId,
                label: label,
                value: NSAttributedString(string: accountInfo.text, attributes: ProfileInfoCardView.valueAttributes(color: ProfileInfoCardView.textSentinels.value)),
                hasTap: false,
                hasMenu: !menu.isEmpty,
                accessibilityLabel: "\(label), \(accountInfo.text)",
                accessibilityMoreLabel: strings.Common_More
            )
            result.append((row, ProfileRowInteraction(tap: .none, menu: menu)))
        }

        if case .user = data.peer, NagramSettings.shared.showCommonGroupMessages, !isMyProfile, data.groupsInCommon != nil, let commonGroupCount = (data.cachedData as? CachedUserData)?.commonGroupCount, commonGroupCount > 0 {
            let row = ProfileScreenComponent.disclosureRow(id: ProfileScreenComponent.nagramCommonGroupMessagesRowId, icon: nil, title: ngI18n("Nagram.CommonGroupMessages", languageCode), value: .text("\(commonGroupCount)"), rowsContext: c, contents: &contents)
            result.append((row, ProfileRowInteraction(tap: .perform(.nagramOpenCommonGroupMessages), menu: [])))
        }

        if isOpenedFromChat, let peer = data.peer {
            let accountPeerId = context.account.peerId.toInt64()
            let peerId = peer.id.toInt64()
            func switchRow(id: String, title: String, isOn: Bool, onToggle: @escaping (Bool) -> Void) {
                let content = (contents[id] as? ProfileSwitchRowContent) ?? ProfileSwitchRowContent()
                contents[id] = content
                content.state = ProfileSwitchRowContent.State(icon: nil, title: title, isOn: isOn, titleColor: c.colors.value, frameColor: c.theme.list.itemSwitchColors.frameColor, contentColor: c.theme.list.itemSwitchColors.contentColor, accessibilityOn: strings.VoiceOver_Common_On, accessibilityOff: strings.VoiceOver_Common_Off, accessibilityHint: strings.VoiceOver_Common_SwitchHint)
                content.onToggle = onToggle
                result.append((ProfileInfoCardView.Row(id: id, label: "", value: NSAttributedString(), hasTap: false, hasMenu: false, accessibilityLabel: title, custom: content), ProfileRowInteraction(tap: .none, menu: [])))
            }
            switchRow(id: ProfileScreenComponent.nagramRegexFilterRowId, title: ngI18n("Nagram.RegexFilters.CurrentChat", languageCode), isOn: NagramSettings.shared.isRegexFilteringEnabled(peerId: peerId), onToggle: { value in
                NagramSettings.shared.setRegexFilteringEnabled(value, peerId: peerId)
            })
            switchRow(id: ProfileScreenComponent.nagramAutoTranslateRowId, title: ngI18n("Nagram.AutoTranslate.CurrentChat", languageCode), isOn: NagramSettings.shared.isAutoTranslateEnabled(accountPeerId: accountPeerId, peerId: peerId, threadId: threadId), onToggle: { value in
                NagramSettings.shared.setAutoTranslateEnabled(value, accountPeerId: accountPeerId, peerId: peerId, threadId: threadId)
                let _ = updateChatTranslationStateInteractively(engine: context.engine, peerId: peer.id, threadId: threadId, { current in
                    return current?.withIsEnabled(value)
                }).startStandalone()
                if value {
                    let _ = context.engine.messages.togglePeerMessagesTranslationHidden(peerId: peer.id, hidden: false).startStandalone()
                    let _ = (chatTranslationState(context: context, peerId: peer.id, threadId: threadId) |> take(1)).startStandalone()
                }
            })
        }
        return result
    }
}
