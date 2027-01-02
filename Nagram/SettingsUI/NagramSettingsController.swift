import AccountContext
import Display
import FaceScanScreen
import Foundation
import ItemListUI
import LegacyMediaPickerUI
import NagramSensitiveMedia
import NagramSessionBackupUI
import NagramSettings
import NagramSettingsSignal
import NagramStrings
import PresentationDataUtils
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import TelegramUIPreferences
import UIKit
import UndoUI

// MARK: NAGRAM — 增强设置页 UI。
// 顶部分页使用 ItemListControllerTitle.sectionControl，页内按设置分组。
// 数据驱动:nagramGroups() 描述「tab → 段内分组(header/footer/行)」,加开关只改这张表。
// 行类型 NagramRow:toggle(开关)/ choice(disclosure + ActionSheet 弹选,下载加速)/ slider(行内百分比滑杆,贴纸尺寸)。
// 刷新机制:本地 updatePromise + bump()。toggle/choice 改值后调 bump() 触发列表重建(在 setter 返回之后,
// 不在 UserDefaults.didChange 同步回调内,故无 Swift 独占访问重入崩溃);slider 拖动时本节点自显示,不 bump。
// 文案全部走 ngI18n(key, lang) 本地化(zh-hans/en/zh-hant/ja)。
private enum NagramTab: Int32, CaseIterable {
    case interface
    case chats
    case messages
    case other
    case experimental

    var titleKey: String {
        switch self {
        case .interface: return "Nagram.Tab.Interface"
        case .chats: return "Nagram.Tab.Chats"
        case .messages: return "Nagram.Tab.Messages"
        case .other: return "Nagram.Tab.Other"
        case .experimental: return "Nagram.Section.Experimental"
        }
    }

    // 与 desktop 的 nasettings section 同名(interface/chats/messages)。
    var deepLinkSection: String {
        switch self {
        case .interface: return "interface"
        case .chats: return "chats"
        case .messages: return "messages"
        case .other: return "other"
        case .experimental: return "experimental"
        }
    }
}

private final class NagramSettingsRowTag: ItemListItemTag {
    let index: Int

    init(index: Int) {
        self.index = index
    }

    func isEqual(to other: ItemListItemTag) -> Bool {
        if let other = other as? NagramSettingsRowTag {
            return self.index == other.index
        }
        return false
    }
}

// 行类型:开关 / 单选(disclosure + ActionSheet) / 行内滑杆。
private enum NagramRow {
    case toggle(titleKey: String, get: () -> Bool, set: (Bool) -> Void, isVisible: () -> Bool = { true })
    case toggleWithEnabled(titleKey: String, get: () -> Bool, set: (Bool) -> Void, enabled: () -> Bool, enableInteractiveChanges: Bool)
    case choice(titleKey: String, prefix: String, options: [String], current: () -> String, set: (String) -> Void)
    case input(titleKey: String, placeholderKey: String, get: () -> String, set: (String) -> Void, isSecret: Bool, isVisible: () -> Bool)
    case startupFolder(titleKey: String)
    case coreMLModel
    case coreMLCategories
    case slider(titleKey: String?, minValue: Int32, maxValue: Int32, get: () -> Int32, set: (Int32) -> Void, isVisible: () -> Bool)
    case navigation(titleKey: String, action: () -> Void)
}

private struct NagramDeepLinkRequest {
    let section: String?
    let row: String?
}

private struct NagramDeepLinkTarget {
    let tab: NagramTab
    let rowIndex: Int?
}

private func normalizedNagramDeepLinkToken(_ value: String) -> String {
    return String(value.lowercased().filter { $0.isLetter || $0.isNumber })
}

private func nagramRowTitleKey(_ row: NagramRow) -> String {
    switch row {
    case let .toggle(titleKey, _, _, _):
        return titleKey
    case let .toggleWithEnabled(titleKey, _, _, _, _):
        return titleKey
    case let .choice(titleKey, _, _, _, _):
        return titleKey
    case let .input(titleKey, _, _, _, _, _):
        return titleKey
    case let .startupFolder(titleKey):
        return titleKey
    case .coreMLModel:
        return "Nagram.MaskSensitiveMedia.Model.Import"
    case .coreMLCategories:
        return "Nagram.MaskSensitiveMedia.Model.Categories"
    case let .slider(titleKey, _, _, _, _, _):
        return titleKey ?? "Nagram.StickerSize"
    case let .navigation(titleKey, _):
        return titleKey
    }
}

private func nagramRowDeepLinkAliases(titleKey: String) -> [String] {
    switch titleKey {
    case "Nagram.HideTabBar":
        return ["MainTabsStyle", "TabStyle"]
    case "Nagram.BottomBarLayout":
        return ["MainTabsStyle", "TabStyle", "HideTabBar", "HideCallsTab", "HideCallTab", "HideContactsTab", "HideContactTab", "HideChatsTab", "HideChatListTab", "HideSettingsTab", "ShowSearchTab", "SearchTab", "WideTabBar", "HideChatListComposeButton"]
    case "Nagram.HideTabBarCalls":
        return ["HideCallsTab", "HideCallTab"]
    case "Nagram.HideTabBarContacts":
        return ["HideContactsTab", "HideContactTab"]
    case "Nagram.HideTabBarChatList":
        return ["HideChatsTab", "HideChatListTab"]
    case "Nagram.HideTabBarSettings":
        return ["HideSettingsTab"]
    case "Nagram.ShowTabBarSearch":
        return ["ShowSearchTab", "SearchTab"]
    case "Nagram.HideStories":
        return ["DisableStories"]
    case "Nagram.DisableGalleryCamera":
        return ["DisableInAppCamera", "inappCamera"]
    case "Nagram.DisableGalleryCameraPreview":
        return ["DisableCameraPreview"]
    case "Nagram.TranslationProvider":
        return ["TranslateProvider", "TranslationProvider"]
    case "Nagram.TranslationKeepFormatting":
        return ["KeepFormatting"]
    case "Nagram.TranslationLLMSettings":
        return ["LLM", "LLMSettings", "OpenAI", "Anthropic", "LLMEndpoint", "OpenAIEndpoint", "ChatCompletionsEndpoint"]
    case "Nagram.TranslationLLMEndpoint":
        return ["LLMEndpoint", "OpenAIEndpoint", "ChatCompletionsEndpoint"]
    case "Nagram.TranslationLLMModel":
        return ["LLMModel", "OpenAIModel"]
    case "Nagram.TranslationLLMAPIKey":
        return ["LLMApiKey", "OpenAIApiKey"]
    case "Nagram.STTProvider":
        return ["STT", "SpeechToText", "TranscriptionProvider"]
    case "Nagram.STTSettings":
        return ["STTSettings", "TranscriptionSettings", "STTAPI", "CustomSTT"]
    case "Nagram.DownloadSpeedBoost":
        return ["enhancedFileLoader", "downloadSpeedBoost"]
    case "Nagram.UploadSpeedBoost":
        return ["uploadSpeedBoost"]
    case "Nagram.SecondsInMessages":
        return ["showSeconds", "ShowSeconds"]
    case "Nagram.ShowForwardedMessageDate":
        return ["showForwardDate", "dateOfForwardedMsg"]
    case "Nagram.ShowMessageId":
        return ["showMessageID", "ShowMessageId", "MessageID"]
    case "Nagram.HideReactions":
        return ["disableReactionsWhenSelecting", "HideReactions"]
    case "Nagram.HideChannelBottomButton":
        return ["HideChannelBottomButton"]
    case "Nagram.HideSponsoredMessages":
        return ["HideSponsoredMessages", "DisableSponsoredMessages"]
    case "Nagram.StayAtLatestMessageAfterRefresh":
        return ["StayAtLatestMessageAfterRefresh", "KeepLatestMessageAfterRefresh", "ChatRefreshPosition"]
    case "Nagram.ChatListMessagePreviewStyle":
        return ["ChatListLines", "CompactMessagePreview", "MessagePreviewStyle"]
    case "Nagram.ChatListRowSize":
        return ["ChatListCompact", "Nagram.ChatListCompact", "CompactChatList", "CompactChatListLayout"]
    case "Nagram.PanguOnReceiving":
        return ["PanguOnReceiving", "PanguOnRecv", "PanguReceiving"]
    case "Nagram.PanguOnSending":
        return ["PanguOnSending", "PanguSending"]
    case "Nagram.PanguOnEditing":
        return ["PanguOnEditing", "PanguEditing"]
    case "Nagram.MessageMenu":
        return ["MessageMenu", "DisableActionBarButton"]
    case "Nagram.RegexFilters":
        return ["RegexFilters", "Filters", "MessageFilters"]
    case "Nagram.RegexFilters.GlobalEnabled":
        return ["RegexFiltersEnabled", "EnableRegexFilters", "MessageFiltersEnabled"]
    case "Nagram.RegexFilters.FilterOutgoing":
        return ["RegexFiltersFilterOutgoing", "FilterSelf", "FilterOutgoing", "FilterOwnMessages"]
    case "Nagram.RegexFilters.AutoReadHidden":
        return ["RegexFiltersAutoRead", "AutoReadFiltered", "MarkFilteredAsRead"]
    case "Nagram.StickerSize":
        return ["stickerSize"]
    case "Nagram.StickerTimestamp":
        return ["StickerTimestamp", "StickerTime"]
    case "Nagram.HideChannelForwardButton":
        return ["HideChannelForwardButton", "WideChannelPosts", "UnlockChannelMessageWidth"]
    case "Nagram.RecentStickerLimit":
        return ["RecentStickerLimit", "RecentStickersCount"]
    case "Nagram.DisableSendAsButton":
        return ["hideSendAsChannel", "DisableSendAsButton"]
    case "Nagram.TextStyleToolbar":
        return ["TextStyleToolbar", "FormattingToolbar", "RichTextToolbar"]
    case "Nagram.SendWithReturnKey":
        return ["SendWithReturnKey", "ReturnKeySend"]
    case "Nagram.HideRecordingButton":
        return ["HideRecordingButton", "HideRecordButton"]
    case "Nagram.RecentChats":
        return ["RecentChats", "recent_dialogs", "ShowRecentChatsInSidebar"]
    case "Nagram.ChatListSwipeAction":
        return ["ChatListSwipeAction"]
    case "Nagram.OpenArchiveOnPull":
        return ["OpenArchiveOnPull", "PullArchive", "PullDownArchive"]
    case "Nagram.KeepNewChatsVisibleAtTop":
        return ["KeepNewChatsVisibleAtTop", "NewChatsAtTop", "ChatListScrollToNew"]
    case "Nagram.ShowArchiveInFolders":
        return ["ShowArchiveInFolders", "ArchiveInFolders", "ShowArchiveInTabs"]
    case "Nagram.ChatListStartupFolder":
        return ["DefaultFolder", "StartupFolder", "RememberLastFolder"]
    case "Nagram.ChatListFolderTabDisplayMode":
        return ["TabMenu", "TabTitleType"]
    case "Nagram.ChatListFolderTabsCompact":
        return ["CompactFolderTabs"]
    case "Nagram.DisableScrollToNextChannel":
        return ["DisableScrollToNextChannel"]
    case "Nagram.DisableScrollToNextTopic":
        return ["DisableScrollToNextTopic"]
    case "Nagram.VideoPIPSwipeUp":
        return ["VideoPIPSwipeUp", "VideoPIPSwipeDirection"]
    case "Nagram.ShowProfileId":
        return ["ShowProfileId", "ShowId", "ShowIdAndDc"]
    case "Nagram.ShowDC":
        return ["ShowDC", "ShowDataCenter", "ShowIdAndDc"]
    case "Nagram.ShowAppBadge":
        return ["App Badge", "Dynamic Island", "灵动岛", "動態島", "ダイナミックアイランド"]
    case "Nagram.ControlHighlight":
        return ["ControlHighlight", "GlassHighlight", "LiquidGlassHighlight"]
    case "Nagram.HighRefreshRateScrolling":
        return ["HighRefreshRateScrolling", "HighFrameRateScrolling", "ProMotion", "120Hz"]
    case "Nagram.IgnoreChatThemesAndWallpapers":
        return ["IgnoreChatThemes", "IgnoreChatWallpapers", "ChatTheme", "ChatWallpaper", "CustomChatTheme", "CustomChatWallpaper"]
    case "Nagram.GlassTransparency":
        return ["GlassTransparency", "LiquidGlassTransparency", "GlassOpacity", "LiquidGlassOpacity", "LiquidGlass", "GlassTint"]
    case "Nagram.GlassTransparency.OverlayOpacity":
        return ["GlassOverlayOpacity", "LiquidGlassOverlayOpacity", "GlassTransparencyPercent", "LiquidGlassTransparencyPercent", "GlassTintStrength", "LiquidGlassTintStrength"]
    case "Nagram.ShowRegDate":
        return ["ShowRegDate", "RegistrationDate"]
    case "Nagram.HideContactsLimitedAccessBanner":
        return ["ContactsLimitedAccess", "LimitedContactsAccess", "ContactsPermissionBanner", "ContactsAccess"]
    case "Nagram.HidePhoneInSettings":
        return ["HidePhone", "hidePhoneInSettings"]
    case "Nagram.ConfirmCalls":
        return ["AskBeforeCalling", "ConfirmCalls"]
    case "Nagram.HideChannelStarsReaction":
        return ["HideChannelStarsReaction", "HideStarsReaction", "StarsReaction", "ChannelStars"]
    case "Nagram.ConfirmStarsReaction":
        return ["ConfirmStarsReaction", "AskBeforeStarsReaction", "StarsReaction"]
    case "Nagram.ConfirmUnpin":
        return ["ConfirmUnpin", "AskBeforeUnpin", "UnpinConfirmation"]
    case "Nagram.MemberAdminActionsOnAvatar":
        return ["AdminActions", "ShowAdminActions", "ChangePermissions", "BanUser", "KickUser", "AvatarLongPress"]
    case "Nagram.MemberAdminActionsOnUsername":
        return ["AdminActions", "ShowAdminActions", "ChangePermissions", "BanUser", "KickUser", "MentionLongPress", "UsernameLongPress"]
    case "Nagram.MemberAdminActionsOnMemberList":
        return ["AdminActions", "KickUser", "RemoveMember", "DeleteAllMessages", "KickAndDelete"]
    case "Nagram.DisableFiltering":
        return ["DisableFiltering"]
    case "Nagram.MaskSensitiveMedia":
        return ["NSFW", "SensitiveContentAnalysis"]
    case "Nagram.MaskSensitiveMedia.Backend":
        return ["Core ML", "SensitiveContentAnalysis"]
    case "Nagram.SkipSensitiveContentWarning":
        return ["AutoShowMaskedContent", "Spoiler", "剧透", "自動顯示受限媒體", "自动显示受限媒体", "AutoShowRestrictedMedia", "Skip18PlusConfirmation", "SkipAgeRestrictionAlert"]
    case "Nagram.ForceCopy":
        return ["ForceCopy", "ForceCopyEnabled"]
    default:
        return []
    }
}

private func nagramChatListStartupFolderLabel(accountPeerId: Int64, folderTitles: [Int32: String], strings: PresentationStrings, lang: String) -> String {
    switch NagramSettings.shared.chatListStartupFolderModeValue {
    case .telegramDefault:
        return ngI18n("Nagram.ChatListStartupFolder.telegram", lang)
    case .last:
        return ngI18n("Nagram.ChatListStartupFolder.last", lang)
    case .specific:
        guard let folderId = NagramSettings.shared.chatListStartupSpecificFolderId(accountPeerId: accountPeerId) else {
            return ngI18n("Nagram.ChatListStartupFolder.notSet", lang)
        }
        if folderId == NagramSettings.chatListAllChatsFolderId {
            return strings.ChatList_Tabs_AllChats
        }
        if let title = folderTitles[folderId] {
            return title
        }
        return "\(ngI18n("Nagram.ChatListStartupFolder.specific", lang)) #\(folderId)"
    }
}

private func nagramRowDeepLinkTokens(_ row: NagramRow) -> [String] {
    let titleKey = nagramRowTitleKey(row)
    var values = [titleKey]
    if titleKey.hasPrefix("Nagram.") {
        values.append(String(titleKey.dropFirst("Nagram.".count)))
    }
    values.append(contentsOf: nagramRowDeepLinkAliases(titleKey: titleKey))
    return values.map(normalizedNagramDeepLinkToken)
}

private func nagramRowDeepLinkKey(_ row: NagramRow) -> String {
    let titleKey = nagramRowTitleKey(row)
    if titleKey.hasPrefix("Nagram.") {
        return String(titleKey.dropFirst("Nagram.".count))
    }
    return titleKey
}

private func nagramSettingsDeepLink(tab: NagramTab, row: NagramRow) -> String {
    var components = URLComponents()
    components.scheme = "https"
    components.host = "t.me"
    components.path = "/nasettings/\(tab.deepLinkSection)"
    components.queryItems = [
        URLQueryItem(name: "p", value: "ios"),
        URLQueryItem(name: "r", value: nagramRowDeepLinkKey(row))
    ]
    return components.url?.absoluteString ?? "https://t.me/nasettings/\(tab.deepLinkSection)?p=ios&r=\(nagramRowDeepLinkKey(row))"
}

private func nagramTabForDeepLinkSection(_ section: String?) -> NagramTab? {
    guard let section else {
        return nil
    }
    switch normalizedNagramDeepLinkToken(section) {
    // general/chat 是四段拆分前生成的 section,仍按原 tab 的主体内容解析;带行 key 的链接由行反查 tab。
    case "interface", "i", "general", "g", "camera", "stories":
        return .interface
    case "chats", "chatlist", "folders", "gesture":
        return .chats
    case "messages", "message", "m", "chat", "c", "stickers", "compose", "menu", "media", "services", "rules":
        return .messages
    case "other", "o", "account", "a", "about", "privacy", "profile", "calls", "network", "config", "emoji":
        return .other
    case "experimental", "e":
        return .experimental
    default:
        return nil
    }
}

private func parseNagramDeepLinkRequest(_ deepLinkPath: String?) -> NagramDeepLinkRequest? {
    guard var raw = deepLinkPath?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
        return nil
    }
    if raw.lowercased().hasPrefix("nagram") {
        raw = String(raw.dropFirst("nagram".count))
        if raw.hasPrefix("/") {
            raw = String(raw.dropFirst())
        }
    }

    let urlString: String
    if raw.isEmpty {
        urlString = "nagram://settings"
    } else if raw.hasPrefix("?") {
        urlString = "nagram://settings\(raw)"
    } else {
        urlString = "nagram://settings/\(raw)"
    }

    guard let components = URLComponents(string: urlString) else {
        return nil
    }

    let pathComponents = components.path.split(separator: "/").map(String.init)
    let section = pathComponents.first
    var row: String?
    for item in components.queryItems ?? [] {
        switch item.name.lowercased() {
        case "r", "row":
            if let value = item.value, !value.isEmpty {
                row = value
            }
        default:
            break
        }
    }
    return NagramDeepLinkRequest(section: section, row: row)
}

private func nagramDeepLinkTarget(deepLinkPath: String?, groups: [NagramGroup]) -> NagramDeepLinkTarget {
    let request = parseNagramDeepLinkRequest(deepLinkPath)
    var selectedTab = nagramTabForDeepLinkSection(request?.section) ?? .interface
    var rowIndex: Int?

    let rowCandidates = [request?.row, request?.section].compactMap { value -> String? in
        guard let value, nagramTabForDeepLinkSection(value) == nil else {
            return nil
        }
        return normalizedNagramDeepLinkToken(value)
    }

    if !rowCandidates.isEmpty {
        var globalRowIndex = 0
        scan: for group in groups {
            for row in group.rows {
                let tokens = nagramRowDeepLinkTokens(row)
                if rowCandidates.contains(where: { tokens.contains($0) }) {
                    selectedTab = group.tab
                    rowIndex = globalRowIndex
                    break scan
                }
                globalRowIndex += 1
            }
        }
    }

    return NagramDeepLinkTarget(tab: selectedTab, rowIndex: rowIndex)
}

private struct NagramGroup {
    let tab: NagramTab
    let headerKey: String?
    let footerKeys: [String]
    let rows: [NagramRow]
}

private func nagramSensitiveMediaFooterKey() -> String {
    guard NagramSettings.shared.maskSensitiveMedia else { return "Nagram.MaskSensitiveMedia.Footer" }
    switch NagramSettings.shared.sensitiveMediaBackend {
    case .apple:
        guard #available(iOS 17.0, *) else { return "Nagram.MaskSensitiveMedia.Backend.RequiresIOS17" }
        guard Bundle.main.object(forInfoDictionaryKey: "NagramSensitiveContentAnalysisEnabled") as? Bool == true else {
            return "Nagram.MaskSensitiveMedia.MissingCapability"
        }
        if !nagramSensitiveMediaAnalysisAvailable { return "Nagram.MaskSensitiveMedia.Unavailable" }
    case .coreML:
        if nagramCoreMLModelLoadFailed { return "Nagram.MaskSensitiveMedia.Model.LoadFailed" }
        if !nagramCoreMLSensitiveMediaModelAvailable { return "Nagram.MaskSensitiveMedia.Backend.ModelUnavailable" }
        if !nagramCoreMLHasMaskingCategories { return "Nagram.MaskSensitiveMedia.Model.NoCategories" }
    }
    return "Nagram.MaskSensitiveMedia.Footer"
}

private func nagramGroups(
    isPremium: @escaping () -> Bool = { true },
    hideCalls: @escaping () -> Bool,
    setHideCalls: @escaping (Bool) -> Void,
    sensitiveContentConfiguration: @escaping () -> ContentSettingsConfiguration?,
    setSensitiveContentEnabled: @escaping (Bool) -> Void,
    setMaskSensitiveMedia: @escaping (Bool) -> Void,
    sensitiveMediaScopeAction: @escaping () -> Void,
    bottomBarLayoutAction: @escaping () -> Void,
    chatSwipeButtonsAction: @escaping () -> Void,
    settingsPageItemsAction: @escaping () -> Void,
    messageMenuAction: @escaping () -> Void,
    chatToolsAction: @escaping () -> Void,
    textStyleToolbarAction: @escaping () -> Void,
    textStyleMenuAction: @escaping () -> Void,
    forwardPickerSettingsAction: @escaping () -> Void,
    regexFiltersAction: @escaping () -> Void,
    inlineBotRulesAction: @escaping () -> Void,
    llmTranslationSettingsAction: @escaping () -> Void,
    sttSettingsAction: @escaping () -> Void,
    contactOriginalNameAction: @escaping () -> Void,
    groupProfileSettingsAction: @escaping () -> Void,
    profileTabsAction: @escaping () -> Void,
    sessionBackupAction: @escaping () -> Void
) -> [NagramGroup] {
    let sensitiveContentEnabled: () -> Bool = {
        return sensitiveContentConfiguration()?.sensitiveContentEnabled ?? false
    }
    let sensitiveContentCanAdjust: () -> Bool = {
        return sensitiveContentConfiguration()?.canAdjustSensitiveContent ?? false
    }
    return [
        // 界面
        NagramGroup(tab: .interface, headerKey: "Nagram.Section.Appearance", footerKeys: ["Nagram.GlassTransparency.Footer", "Nagram.HighRefreshRateScrolling.Footer", "Nagram.IgnoreChatThemesAndWallpapers.Footer"], rows: [
            .navigation(titleKey: "Nagram.BottomBarLayout", action: bottomBarLayoutAction),
            .navigation(titleKey: "Nagram.SettingsPageItems", action: settingsPageItemsAction),
            .toggle(titleKey: "Nagram.ShowAppBadge", get: { NagramSettings.shared.showAppBadge }, set: { NagramSettings.shared.showAppBadge = $0 }),
            .toggle(titleKey: "Nagram.HideTabBarPermissionWarnings", get: { NagramSettings.shared.hideTabBarPermissionWarnings }, set: { NagramSettings.shared.hideTabBarPermissionWarnings = $0 }),
            .toggle(titleKey: "Nagram.HideContactsLimitedAccessBanner", get: { NagramSettings.shared.hideContactsLimitedAccessBanner }, set: { NagramSettings.shared.hideContactsLimitedAccessBanner = $0 }),
            .choice(titleKey: "Nagram.GlassTransparency", prefix: "Nagram.GlassTransparency", options: ["system", "custom"], current: { NagramSettings.shared.glassTransparencyModeValue.rawValue }, set: { NagramSettings.shared.glassTransparencyMode = $0 }),
            .slider(titleKey: "Nagram.GlassTransparency.OverlayOpacity", minValue: 0, maxValue: 100, get: { NagramSettings.shared.glassTransparencyPercent }, set: { NagramSettings.shared.glassTransparencyPercent = $0 }, isVisible: { NagramSettings.shared.glassTransparencyModeValue == .custom }),
            .toggle(titleKey: "Nagram.ControlHighlight", get: { NagramSettings.shared.controlHighlightEnabled }, set: { NagramSettings.shared.controlHighlightEnabled = $0 }),
            .toggle(titleKey: "Nagram.HighRefreshRateScrolling", get: { NagramSettings.shared.highRefreshRateScrolling }, set: { NagramSettings.shared.highRefreshRateScrolling = $0 }),
            .toggle(titleKey: "Nagram.IgnoreChatThemesAndWallpapers", get: { NagramSettings.shared.ignoreChatThemesAndWallpapers }, set: { NagramSettings.shared.ignoreChatThemesAndWallpapers = $0 }),
        ]),
        NagramGroup(tab: .interface, headerKey: "Nagram.Section.OneHanded", footerKeys: ["Nagram.Section.OneHanded.Footer"], rows: [
            .toggle(titleKey: "Nagram.OneHanded.ChatSearchFieldAtBottom", get: { NagramSettings.shared.chatSearchFieldAtBottom }, set: { NagramSettings.shared.chatSearchFieldAtBottom = $0 }),
            .toggle(titleKey: "Nagram.OneHanded.GlobalSearchResults", get: { NagramSettings.shared.bottomUpGlobalSearchResults }, set: { NagramSettings.shared.bottomUpGlobalSearchResults = $0 }),
            .toggle(titleKey: "Nagram.OneHanded.ChatSearchResults", get: { NagramSettings.shared.bottomUpChatSearchResults }, set: { NagramSettings.shared.bottomUpChatSearchResults = $0 }),
        ]),
        NagramGroup(tab: .interface, headerKey: "Nagram.Section.Stories", footerKeys: [], rows: [
            .toggle(titleKey: "Nagram.HideStories", get: { NagramSettings.shared.hideStories }, set: { NagramSettings.shared.hideStories = $0 }),
            .toggle(titleKey: "Nagram.HideTopStories", get: { NagramSettings.shared.hideTopStories }, set: { NagramSettings.shared.hideTopStories = $0 }, isVisible: { !NagramSettings.shared.hideStories }),
            .toggle(titleKey: "Nagram.DisableStoryCameraSwipe", get: { NagramSettings.shared.disableStoryCameraSwipe }, set: { NagramSettings.shared.disableStoryCameraSwipe = $0 }, isVisible: { !NagramSettings.shared.hideStories }),
            .toggle(titleKey: "Nagram.DisableChatAvatarStories", get: { NagramSettings.shared.disableChatAvatarStories }, set: { NagramSettings.shared.disableChatAvatarStories = $0 }, isVisible: { !NagramSettings.shared.hideStories }),
        ]),
        NagramGroup(tab: .interface, headerKey: "Nagram.Section.Camera", footerKeys: ["Nagram.Section.Camera.Footer"], rows: [
            .toggle(titleKey: "Nagram.DisableGalleryCamera", get: { NagramSettings.shared.disableGalleryCamera }, set: { NagramSettings.shared.disableGalleryCamera = $0 }),
            .toggle(titleKey: "Nagram.DisableGalleryCameraPreview", get: { NagramSettings.shared.disableGalleryCameraPreview }, set: { NagramSettings.shared.disableGalleryCameraPreview = $0 }),
            .choice(titleKey: "Nagram.RoundVideoCamera", prefix: "Nagram.RoundVideoCamera", options: ["front", "back"], current: { NagramSettings.shared.roundVideoCameraValue.rawValue }, set: { NagramSettings.shared.roundVideoCamera = $0 }),
        ]),
        // 会话
        NagramGroup(tab: .chats, headerKey: "Nagram.Section.ChatList", footerKeys: [], rows: [
            .choice(titleKey: "Nagram.ChatListMessagePreviewStyle", prefix: "Nagram.ChatListMessagePreviewStyle", options: ["three", "two"], current: { NagramSettings.shared.chatListMessagePreviewStyleMode.rawValue }, set: { value in
                guard NagramSettings.shared.chatListRowSize.allowsThreeLinePreview else { return }
                NagramSettings.shared.chatListMessagePreviewStyle = value
            }),
            .choice(titleKey: "Nagram.ChatListRowSize", prefix: "Nagram.ChatListRowSize", options: NagramChatListRowSize.allCases.map(\.rawValue), current: { NagramSettings.shared.chatListRowSize.rawValue }, set: { value in
                guard let size = NagramChatListRowSize(rawValue: value) else { return }
                NagramSettings.shared.chatListRowSize = size
            }),
            .toggle(titleKey: "Nagram.HideSavedAndArchivedMessagesInList", get: { NagramSettings.shared.hideSavedAndArchivedMessagesInList }, set: { NagramSettings.shared.hideSavedAndArchivedMessagesInList = $0 }),
            .toggle(titleKey: "Nagram.KeepNewChatsVisibleAtTop", get: { NagramSettings.shared.keepNewChatsVisibleAtTop }, set: { NagramSettings.shared.keepNewChatsVisibleAtTop = $0 }),
            .toggle(titleKey: "Nagram.DisableCommunityChatGrouping", get: { NagramSettings.shared.disableCommunityChatGrouping }, set: { NagramSettings.shared.disableCommunityChatGrouping = $0 }),
            .choice(titleKey: "Nagram.CommunityAvatarTapAction", prefix: "Nagram.CommunityAvatarTapAction", options: NagramCommunityAvatarTapAction.allCases.map { $0.rawValue }, current: { NagramSettings.shared.communityAvatarTapActionValue.rawValue }, set: { NagramSettings.shared.communityAvatarTapAction = $0 }),
            .choice(titleKey: "Nagram.ChatListSwipeAction", prefix: "Nagram.ChatListSwipeAction", options: ["both", "switch", "quick", "none"], current: { NagramSettings.shared.chatListSwipeActionMode.rawValue }, set: { NagramSettings.shared.chatListSwipeAction = $0 }),
            .navigation(titleKey: "Nagram.ChatSwipeButtons", action: chatSwipeButtonsAction),
            .toggle(titleKey: "Nagram.OpenArchiveOnPull", get: { NagramSettings.shared.openArchiveOnPull }, set: { NagramSettings.shared.openArchiveOnPull = $0 }),
        ]),
        NagramGroup(tab: .chats, headerKey: "Nagram.Section.Folders", footerKeys: ["Nagram.ChatListFolderSwipeWraps.Footer"], rows: [
            .startupFolder(titleKey: "Nagram.ChatListStartupFolder"),
            .choice(titleKey: "Nagram.ChatListFolderTabDisplayMode", prefix: "Nagram.ChatListFolderTabDisplayMode", options: ["text", "icon", "both"], current: { NagramSettings.shared.chatListFolderTabDisplayModeValue.rawValue }, set: { NagramSettings.shared.chatListFolderTabDisplayMode = $0 }),
            .toggle(titleKey: "Nagram.ChatListFolderTabsCompact", get: { NagramSettings.shared.chatListFolderTabsCompact }, set: { NagramSettings.shared.chatListFolderTabsCompact = $0 }),
            .toggle(titleKey: "Nagram.ChatListFolderTabsAtBottom", get: { NagramSettings.shared.chatListFolderTabsAtBottom }, set: { NagramSettings.shared.chatListFolderTabsAtBottom = $0 }),
            .toggle(titleKey: "Nagram.ChatListFolderSwipeWraps", get: { NagramSettings.shared.chatListFolderSwipeWraps }, set: { NagramSettings.shared.chatListFolderSwipeWraps = $0 }),
            .toggle(titleKey: "Nagram.HideFolderUnreadCount", get: { NagramSettings.shared.hideFolderUnreadCount }, set: { NagramSettings.shared.hideFolderUnreadCount = $0 }),
            .toggle(titleKey: "Nagram.HideAllChatsFolder", get: { NagramSettings.shared.hideAllChatsFolder }, set: { NagramSettings.shared.hideAllChatsFolder = $0 }),
            .toggle(titleKey: "Nagram.ShowArchiveInFolders", get: { NagramSettings.shared.showArchiveInFolders }, set: { NagramSettings.shared.showArchiveInFolders = $0 }),
            .toggle(titleKey: "Nagram.ShowFoldersInShareSheet", get: { NagramSettings.shared.showFoldersInShareSheet }, set: { NagramSettings.shared.showFoldersInShareSheet = $0 }),
            .toggle(titleKey: "Nagram.ChooseFolderAfterJoining", get: { NagramSettings.shared.chooseFolderAfterJoining }, set: { NagramSettings.shared.chooseFolderAfterJoining = $0 }),
        ]),
        NagramGroup(tab: .chats, headerKey: "Nagram.Section.LocalPinnedChats", footerKeys: ["Nagram.LocalPinnedChatsEnabled.Footer"], rows: [
            .toggle(titleKey: "Nagram.LocalPinnedChatsEnabled", get: { NagramSettings.shared.localPinnedChatsEnabled }, set: { NagramSettings.shared.localPinnedChatsEnabled = $0 }),
        ]),
        NagramGroup(tab: .chats, headerKey: "Nagram.Section.ChatNavigation", footerKeys: ["Nagram.StayAtLatestMessageAfterRefresh.Footer", "Nagram.Section.ChatNavigation.Footer"], rows: [
            .toggle(titleKey: "Nagram.ChatToolsEnabled", get: { NagramSettings.shared.chatToolsEnabled }, set: { NagramSettings.shared.chatToolsEnabled = $0 }),
            .navigation(titleKey: "Nagram.ChatTools.Settings", action: chatToolsAction),
            .toggle(titleKey: "Nagram.RecentChats", get: { NagramSettings.shared.recentChatsEnabled }, set: { NagramSettings.shared.recentChatsEnabled = $0 }),
            .toggle(titleKey: "Nagram.StayAtLatestMessageAfterRefresh", get: { NagramSettings.shared.stayAtLatestMessageAfterRefresh }, set: { NagramSettings.shared.stayAtLatestMessageAfterRefresh = $0 }),
            .toggle(titleKey: "Nagram.DisableScrollToNextChannel", get: { NagramSettings.shared.disableScrollToNextChannel }, set: { NagramSettings.shared.disableScrollToNextChannel = $0 }),
            .toggle(titleKey: "Nagram.DisableScrollToNextTopic", get: { NagramSettings.shared.disableScrollToNextTopic }, set: { NagramSettings.shared.disableScrollToNextTopic = $0 }),
        ]),
        NagramGroup(tab: .chats, headerKey: "Nagram.Section.Gesture", footerKeys: [], rows: [
            .toggle(titleKey: "Nagram.TapMessageRowToOpenContextMenu", get: { NagramSettings.shared.tapMessageRowToOpenContextMenu }, set: { NagramSettings.shared.tapMessageRowToOpenContextMenu = $0 }),
            .choice(titleKey: "Nagram.MessageDoubleTapAction", prefix: "Nagram.MessageDoubleTapAction", options: NagramMessageDoubleTapAction.allCases.map { $0.rawValue }, current: { NagramSettings.shared.messageDoubleTapActionValue.rawValue }, set: { NagramSettings.shared.messageDoubleTapAction = $0 }),
            .choice(titleKey: "Nagram.MessageDoubleTapActionWithoutEditPermission", prefix: "Nagram.MessageDoubleTapAction", options: [NagramSettings.messageDoubleTapSameAsUnified] + NagramMessageDoubleTapAction.allCases.filter { $0 != .edit }.map { $0.rawValue }, current: { NagramSettings.shared.messageDoubleTapActionWithoutEditPermissionValue }, set: { NagramSettings.shared.messageDoubleTapActionWithoutEditPermission = $0 }),
            .toggle(titleKey: "Nagram.VideoPIPSwipeUp", get: { NagramSettings.shared.videoPIPSwipeDirection == "up" }, set: { NagramSettings.shared.videoPIPSwipeDirection = $0 ? "up" : "none" }),
            .toggle(titleKey: "Nagram.VideoControlsInFooter", get: { NagramSettings.shared.videoControlsInFooter }, set: { NagramSettings.shared.videoControlsInFooter = $0 }),
            .choice(titleKey: "Nagram.VideoSeekInterval", prefix: "Nagram.VideoSeekInterval", options: NagramSettings.videoSeekIntervalOptions.map { String($0) }, current: { String(NagramSettings.shared.videoSeekIntervalValue) }, set: { value in
                if let interval = Int32(value) {
                    NagramSettings.shared.videoSeekInterval = interval
                }
            }),
        ]),
        // 消息
        NagramGroup(tab: .messages, headerKey: "Nagram.Section.MessageDisplay", footerKeys: ["Nagram.GroupDescriptionExternalLinks.Footer", "Nagram.ChineseScriptMode.Footer"], rows: [
            .toggle(titleKey: "Nagram.SecondsInMessages", get: { NagramSettings.shared.secondsInMessages }, set: { NagramSettings.shared.secondsInMessages = $0 }),
            .toggle(titleKey: "Nagram.ShowForwardedMessageDate", get: { NagramSettings.shared.showForwardedMessageDate }, set: { NagramSettings.shared.showForwardedMessageDate = $0 }),
            .toggle(titleKey: "Nagram.ShowMessageId", get: { NagramSettings.shared.showMessageId }, set: { NagramSettings.shared.showMessageId = $0 }),
            .toggle(titleKey: "Nagram.GroupDescriptionExternalLinks", get: { NagramSettings.shared.groupDescriptionExternalLinks }, set: { NagramSettings.shared.groupDescriptionExternalLinks = $0 }),
            .toggle(titleKey: "Nagram.HideReactions", get: { NagramSettings.shared.hideReactions }, set: { NagramSettings.shared.hideReactions = $0 }),
            .toggle(titleKey: "Nagram.HideSponsoredMessages", get: { NagramSettings.shared.hideSponsoredMessages }, set: { NagramSettings.shared.hideSponsoredMessages = $0 }),
            .toggle(titleKey: "Nagram.HidePrivateChatActivities", get: { NagramSettings.shared.hidePrivateChatActivities }, set: { NagramSettings.shared.hidePrivateChatActivities = $0 }),
            .choice(titleKey: "Nagram.ChineseScriptMode", prefix: "Nagram.ChineseScriptMode", options: NagramChineseScriptMode.allCases.map { $0.rawValue }, current: { NagramSettings.shared.chineseScriptModeValue.rawValue }, set: { NagramSettings.shared.chineseScriptMode = $0 }),
        ]),
        NagramGroup(tab: .messages, headerKey: "Nagram.Section.Notifications", footerKeys: ["Nagram.NotifyPinnedMessages.Footer"], rows: [
            .toggle(titleKey: "Nagram.NotifyPinnedMessages", get: { NagramSettings.shared.notifyPinnedMessages }, set: { NagramSettings.shared.notifyPinnedMessages = $0 }),
        ]),
        NagramGroup(tab: .messages, headerKey: "Nagram.Section.Channels", footerKeys: ["Nagram.HideChannelForwardButton.Footer", "Nagram.StarsReaction.PremiumRequired.Footer"], rows: [
            .toggle(titleKey: "Nagram.HideChannelBottomButton", get: { NagramSettings.shared.hideChannelBottomButton }, set: { NagramSettings.shared.hideChannelBottomButton = $0 }),
            .toggle(titleKey: "Nagram.HideChannelForwardButton", get: { NagramSettings.shared.wideChannelPosts }, set: { NagramSettings.shared.wideChannelPosts = $0 }),
            .toggle(titleKey: "Nagram.ShowChannelForwardCount", get: { NagramSettings.shared.showChannelForwardCount }, set: { NagramSettings.shared.showChannelForwardCount = $0 }),
            .toggleWithEnabled(titleKey: "Nagram.HideChannelStarsReaction", get: { isPremium() && NagramSettings.shared.hideChannelStarsReaction }, set: { if isPremium() { NagramSettings.shared.hideChannelStarsReaction = $0 } }, enabled: isPremium, enableInteractiveChanges: true),
        ]),
        NagramGroup(tab: .messages, headerKey: "Nagram.Section.Sending", footerKeys: ["Nagram.ForwardHideSenderNamesByDefault.Footer"], rows: [
            .toggle(titleKey: "Nagram.DisableSendAsButton", get: { NagramSettings.shared.disableSendAsButton }, set: { NagramSettings.shared.disableSendAsButton = $0 }),
            .toggle(titleKey: "Nagram.ShowAccountAvatarInInput", get: { NagramSettings.shared.showAccountAvatarInInput }, set: { NagramSettings.shared.showAccountAvatarInInput = $0 }),
            .toggle(titleKey: "Nagram.ShowAccountAvatarInInputOnlyWithMultipleAccounts", get: { NagramSettings.shared.showAccountAvatarInInputOnlyWithMultipleAccounts }, set: { NagramSettings.shared.showAccountAvatarInInputOnlyWithMultipleAccounts = $0 }, isVisible: { NagramSettings.shared.showAccountAvatarInInput }),
            .toggle(titleKey: "Nagram.ForwardHideSenderNamesByDefault", get: { NagramSettings.shared.forwardHideSenderNamesByDefault }, set: { NagramSettings.shared.forwardHideSenderNamesByDefault = $0 }),
            .navigation(titleKey: "Nagram.ForwardPickerSettings", action: forwardPickerSettingsAction),
            .toggle(titleKey: "Nagram.SendWithReturnKey", get: { NagramSettings.shared.sendWithReturnKey }, set: { NagramSettings.shared.sendWithReturnKey = $0 }),
            .toggle(titleKey: "Nagram.SortMentionsByRecentActivity", get: { NagramSettings.shared.sortMentionsByRecentActivity }, set: { NagramSettings.shared.sortMentionsByRecentActivity = $0 }),
            .navigation(titleKey: "Nagram.TextStyleToolbar", action: textStyleToolbarAction),
            .navigation(titleKey: "Nagram.TextStyleMenu", action: textStyleMenuAction),
            .toggle(titleKey: "Nagram.HideRecordingButton", get: { NagramSettings.shared.hideRecordingButton }, set: { NagramSettings.shared.hideRecordingButton = $0 }),
            .toggle(titleKey: "Nagram.HideGroupCommandButton", get: { NagramSettings.shared.hideGroupCommandButton }, set: { NagramSettings.shared.hideGroupCommandButton = $0 }),
            .toggle(titleKey: "Nagram.HidePrivateChatGiftButton", get: { NagramSettings.shared.hidePrivateChatGiftButton }, set: { NagramSettings.shared.hidePrivateChatGiftButton = $0 }),
        ]),
        NagramGroup(tab: .messages, headerKey: "Nagram.Section.MessageMenu", footerKeys: [], rows: [
            .navigation(titleKey: "Nagram.MessageMenu", action: messageMenuAction),
        ]),
        NagramGroup(tab: .messages, headerKey: "Nagram.Section.Confirmations", footerKeys: ["Nagram.SkipOpenLinkConfirmation.Footer", "Nagram.StarsReaction.PremiumRequired.Footer"], rows: [
            .toggle(titleKey: "Nagram.ConfirmUnpin", get: { NagramSettings.shared.confirmUnpin }, set: { NagramSettings.shared.confirmUnpin = $0 }),
            .toggle(titleKey: "Nagram.ConfirmCalls", get: { NagramSettings.shared.confirmCalls }, set: { NagramSettings.shared.confirmCalls = $0 }),
            .toggle(titleKey: "Nagram.SkipOpenLinkConfirmation", get: { NagramSettings.shared.skipOpenLinkConfirmation }, set: { NagramSettings.shared.skipOpenLinkConfirmation = $0 }),
            .toggleWithEnabled(titleKey: "Nagram.ConfirmStarsReaction", get: { isPremium() && NagramSettings.shared.confirmStarsReaction }, set: { if isPremium() { NagramSettings.shared.confirmStarsReaction = $0 } }, enabled: isPremium, enableInteractiveChanges: true),
        ]),
        NagramGroup(tab: .messages, headerKey: "Nagram.Section.MemberAdminActions", footerKeys: ["Nagram.Section.MemberAdminActions.Footer"], rows: [
            .toggle(titleKey: "Nagram.MemberAdminActionsOnAvatar", get: { NagramSettings.shared.memberAdminActionsOnAvatar }, set: { NagramSettings.shared.memberAdminActionsOnAvatar = $0 }),
            .toggle(titleKey: "Nagram.MemberAdminActionsOnUsername", get: { NagramSettings.shared.memberAdminActionsOnUsername }, set: { NagramSettings.shared.memberAdminActionsOnUsername = $0 }),
            .toggle(titleKey: "Nagram.MemberAdminActionsOnMemberList", get: { NagramSettings.shared.memberAdminActionsOnMemberList }, set: { NagramSettings.shared.memberAdminActionsOnMemberList = $0 }),
        ]),
        NagramGroup(tab: .messages, headerKey: "Nagram.Section.Stickers", footerKeys: [], rows: [
            .slider(titleKey: "Nagram.StickerSize", minValue: 50, maxValue: 200, get: { NagramSettings.shared.stickerSize }, set: { NagramSettings.shared.stickerSize = $0 }, isVisible: { true }),
            .toggle(titleKey: "Nagram.StickerTimestamp", get: { NagramSettings.shared.stickerTimestamp }, set: { NagramSettings.shared.stickerTimestamp = $0 }),
            .choice(titleKey: "Nagram.RecentStickerLimit", prefix: "Nagram.RecentStickerLimit", options: NagramSettings.recentStickerLimitOptions.map { String($0) }, current: { String(NagramSettings.shared.recentStickerLimitValue) }, set: { value in
                if let limit = Int32(value) {
                    NagramSettings.shared.recentStickerLimit = limit
                }
            }),
        ]),
        NagramGroup(tab: .messages, headerKey: "Nagram.Section.Translation", footerKeys: ["Nagram.Section.Translation.Footer"], rows: [
            .choice(titleKey: "Nagram.TranslationProvider", prefix: "Nagram.TranslationProvider", options: NagramTranslationProvider.allCases.map { $0.rawValue }, current: { NagramSettings.shared.translationProviderValue.rawValue }, set: { NagramSettings.shared.translationProvider = $0 }),
            .navigation(titleKey: "Nagram.TranslationLLMSettings", action: llmTranslationSettingsAction),
            .toggle(titleKey: "Nagram.TranslationKeepFormatting", get: { NagramSettings.shared.translationKeepFormatting }, set: { NagramSettings.shared.translationKeepFormatting = $0 }),
            .toggle(titleKey: "Nagram.MessageTranslateButton", get: { NagramSettings.shared.messageTranslateButton }, set: { NagramSettings.shared.messageTranslateButton = $0 }),
            .toggle(titleKey: "Nagram.TranslateBeforeSend", get: { NagramSettings.shared.translateBeforeSend }, set: { NagramSettings.shared.translateBeforeSend = $0 }),
            .choice(titleKey: "Nagram.TranslateBeforeSendTargetLang", prefix: "Nagram.TranslateBeforeSendTargetLang", options: ["en", "ar", "zh", "fr", "de", "it", "ja", "ko", "pt-BR", "ru", "es", "uk"], current: { NagramSettings.shared.translateBeforeSendTargetLang }, set: { NagramSettings.shared.translateBeforeSendTargetLang = $0 }),
        ]),
        NagramGroup(tab: .messages, headerKey: "Nagram.Section.STT", footerKeys: ["Nagram.Section.STT.Footer"], rows: [
            .choice(titleKey: "Nagram.STTProvider", prefix: "Nagram.STTProvider", options: ["default", "systemSpeech", "openAICompatible"], current: {
                let provider = NagramSettings.shared.sttProvider
                return ["systemSpeech", "openAICompatible"].contains(provider) ? provider : "default"
            }, set: { NagramSettings.shared.sttProvider = $0 }),
            .choice(titleKey: "Nagram.STTSystemLanguage", prefix: "Nagram.STTSystemLanguage", options: NagramSettings.sttSystemLanguageOptions, current: {
                let language = NagramSettings.shared.sttSystemLanguage
                return NagramSettings.sttSystemLanguageOptions.contains(language) ? language : "auto"
            }, set: { NagramSettings.shared.sttSystemLanguage = $0 }),
            .navigation(titleKey: "Nagram.STTSettings", action: sttSettingsAction),
        ]),
        NagramGroup(tab: .messages, headerKey: "Nagram.Section.Pangu", footerKeys: ["Nagram.PanguInfo"], rows: [
            .toggle(titleKey: "Nagram.PanguOnReceiving", get: { NagramSettings.shared.enablePanguOnReceiving }, set: { NagramSettings.shared.enablePanguOnReceiving = $0 }),
            .toggle(titleKey: "Nagram.PanguOnSending", get: { NagramSettings.shared.enablePanguOnSending }, set: { NagramSettings.shared.enablePanguOnSending = $0 }),
            .toggle(titleKey: "Nagram.PanguOnEditing", get: { NagramSettings.shared.enablePanguOnEditing }, set: { NagramSettings.shared.enablePanguOnEditing = $0 }),
        ]),
        NagramGroup(tab: .messages, headerKey: "Nagram.Section.Filtering", footerKeys: ["Nagram.RegexFilters.Main.Footer", "Nagram.RegexFilters.AutoReadHidden.Footer"], rows: [
            .toggle(titleKey: "Nagram.RegexFilters.GlobalEnabled", get: { NagramSettings.shared.regexFiltersEnabled }, set: { NagramSettings.shared.regexFiltersEnabled = $0 }),
            .toggle(titleKey: "Nagram.RegexFilters.FilterOutgoing", get: { NagramSettings.shared.regexFiltersFilterOutgoing }, set: { NagramSettings.shared.regexFiltersFilterOutgoing = $0 }),
            .toggle(titleKey: "Nagram.RegexFilters.AutoReadHidden", get: { NagramSettings.shared.regexFiltersAutoReadHidden }, set: { NagramSettings.shared.regexFiltersAutoReadHidden = $0 }),
            .navigation(titleKey: "Nagram.RegexFilters", action: regexFiltersAction),
        ]),
        // 其他
        NagramGroup(tab: .other, headerKey: "Nagram.Section.Profile", footerKeys: [], rows: [
            .toggle(titleKey: "Nagram.ShowProfileId", get: { NagramSettings.shared.showProfileId }, set: { NagramSettings.shared.showProfileId = $0 }),
            .toggle(titleKey: "Nagram.ShowDC", get: { NagramSettings.shared.showDC }, set: { NagramSettings.shared.showDC = $0 }),
            .toggle(titleKey: "Nagram.ShowRegDate", get: { NagramSettings.shared.showRegDate }, set: { NagramSettings.shared.showRegDate = $0 }),
            .toggle(titleKey: "Nagram.ShowCommonGroupMessages", get: { NagramSettings.shared.showCommonGroupMessages }, set: { NagramSettings.shared.showCommonGroupMessages = $0 }),
            .navigation(titleKey: "Nagram.ContactOriginalName.Settings", action: contactOriginalNameAction),
            .navigation(titleKey: "Nagram.GroupProfileSettings", action: groupProfileSettingsAction),
            .navigation(titleKey: "Nagram.ProfileTabs", action: profileTabsAction),
        ]),
        NagramGroup(tab: .other, headerKey: "Nagram.Section.Privacy", footerKeys: ["Nagram.PrivateNewContactDefaults.Footer", "Nagram.DisableFiltering.Footer", "Nagram.ForceCopy.Footer"], rows: [
            .toggle(titleKey: "Nagram.HidePhoneInSettings", get: { NagramSettings.shared.hidePhoneInSettings }, set: { NagramSettings.shared.hidePhoneInSettings = $0 }),
            .toggle(titleKey: "Nagram.PrivateNewContactDefaults", get: { NagramSettings.shared.privateNewContactDefaults }, set: { NagramSettings.shared.privateNewContactDefaults = $0 }),
            .toggleWithEnabled(titleKey: "Nagram.DisableFiltering", get: sensitiveContentEnabled, set: setSensitiveContentEnabled, enabled: sensitiveContentCanAdjust, enableInteractiveChanges: false),
            .toggle(titleKey: "Nagram.SkipSensitiveContentWarning", get: { NagramSettings.shared.autoShowMaskedContent }, set: { NagramSettings.shared.autoShowMaskedContent = $0 }),
            .toggle(titleKey: "Nagram.ForceCopy", get: { NagramSettings.shared.forceCopyEnabled }, set: { NagramSettings.shared.forceCopyEnabled = $0 }),
        ]),
        NagramGroup(tab: .other, headerKey: "Nagram.Section.AutoInlineBot", footerKeys: ["Nagram.AutoInlineBot.Footer"], rows: [
            .toggle(titleKey: "Nagram.AutoInlineBot.Enabled", get: { NagramSettings.shared.autoInlineBotEnabled }, set: { NagramSettings.shared.autoInlineBotEnabled = $0 }),
            .navigation(titleKey: "Nagram.InlineBotRules", action: inlineBotRulesAction),
        ]),
        NagramGroup(tab: .other, headerKey: "Nagram.Section.Network", footerKeys: [], rows: [
            .choice(titleKey: "Nagram.DownloadSpeedBoost", prefix: "Nagram.DownloadSpeedBoost", options: ["none", "medium", "maximum"], current: { NagramSettings.shared.downloadSpeedBoost }, set: { NagramSettings.shared.downloadSpeedBoost = $0 }),
            .toggle(titleKey: "Nagram.UploadSpeedBoost", get: { NagramSettings.shared.uploadSpeedBoost }, set: { NagramSettings.shared.uploadSpeedBoost = $0 }),
        ]),
        NagramGroup(tab: .other, headerKey: "Nagram.Section.Sync", footerKeys: ["Nagram.ICloudSync.Footer"], rows: [
            .toggle(titleKey: "Nagram.ICloudSync", get: { NagramSettings.shared.iCloudSyncEnabled }, set: { NagramSettings.shared.iCloudSyncEnabled = $0 }),
        ]),
        NagramGroup(tab: .other, headerKey: "Nagram.Section.SessionBackup", footerKeys: ["Nagram.SessionBackup.Footer"], rows: [
            .navigation(titleKey: "Nagram.SessionBackup", action: sessionBackupAction),
            .toggle(titleKey: "Nagram.SessionBackup.ICloud", get: { NagramSettings.shared.sessionBackupICloudSync }, set: { NagramSettings.shared.sessionBackupICloudSync = $0 }),
        ]),
        // 实验性功能
        NagramGroup(tab: .experimental, headerKey: nil, footerKeys: ["Nagram.MaskSensitiveMedia.ExperimentalNotice", "Nagram.MaskSensitiveMedia.Footer"], rows: [
            .toggle(titleKey: "Nagram.MaskSensitiveMedia", get: { NagramSettings.shared.maskSensitiveMedia }, set: setMaskSensitiveMedia),
            .choice(titleKey: "Nagram.MaskSensitiveMedia.Backend", prefix: "Nagram.MaskSensitiveMedia.Backend", options: NagramSensitiveMediaBackend.allCases.map(\.rawValue), current: { NagramSettings.shared.sensitiveMediaBackend.rawValue }, set: { value in
                if let backend = NagramSensitiveMediaBackend(rawValue: value) {
                    NagramSettings.shared.sensitiveMediaBackend = backend
                }
            }),
            .coreMLModel,
            .coreMLCategories,
            .navigation(titleKey: "Nagram.MaskSensitiveMedia.Scope", action: sensitiveMediaScopeAction),
        ]),
        NagramGroup(tab: .experimental, headerKey: nil, footerKeys: ["Nagram.MediaMetadata.Footer", "Nagram.FixLinkPreviews.Footer", "Nagram.RegisterTelegramLinks.Footer"], rows: [
            .toggle(titleKey: "Nagram.MediaMetadata", get: { NagramSettings.shared.mediaMetadataEnabled }, set: { NagramSettings.shared.mediaMetadataEnabled = $0 }),
            .toggle(titleKey: "Nagram.FixLinkPreviews", get: { NagramSettings.shared.fixLinkPreviews }, set: { NagramSettings.shared.fixLinkPreviews = $0 }),
            .toggle(titleKey: "Nagram.RegisterTelegramLinks", get: { NagramSettings.shared.registerTelegramLinks }, set: { NagramSettings.shared.registerTelegramLinks = $0 }),
        ]),
    ].filter { group in
        // 没有 iCloud KVS entitlement 的构建里同步不可用，不显示该分组。
        return group.headerKey != "Nagram.Section.Sync" || NagramSettings.isICloudSyncAvailable
    }
}

// MARK: NAGRAM — 设置搜索索引：与设置页共用 nagramGroups() 这张表，每行一条，打开方式即行级 deep link；
// 子页面内的静态设置行也各一条，打开方式是直接进子页面并定位到该行。
public struct NagramSettingsSearchEntry {
    public let id: String
    public let title: String
    public let alternate: [String]
    public let breadcrumbs: [String]
    public let makeController: (AccountContext) -> ViewController
}

private struct NagramSubpageSearchRows {
    let rows: [(key: String, titleKey: String)]
    let makeController: (AccountContext, String) -> ViewController
}

// 子页面里可搜索的行。key 必须与该子页面 entry 的 NagramSettingsFocusTag 一致。
// 规则列表这类动态内容（正则过滤规则、Inline Bot 规则）不进索引。
private func nagramSubpageSearchRows(parentTitleKey: String) -> NagramSubpageSearchRows? {
    switch parentTitleKey {
    case "Nagram.MaskSensitiveMedia.Scope":
        let keys = NagramSensitiveMediaScope.allCases.map(\.rawValue) + NagramSensitiveMediaContentType.allCases.map(\.rawValue)
        return NagramSubpageSearchRows(rows: keys.map { (key: $0, titleKey: "Nagram.MaskSensitiveMedia.Scope.\($0)") }, makeController: { context, key in
            return nagramSensitiveMediaScopeController(context: context, focusOnRow: key)
        })
    case "Nagram.BottomBarLayout":
        return NagramSubpageSearchRows(rows: ["ChatListTitle", "TopSearch", "EditButton", "ComposeButton", "ProxyButton", "SettingsButton", "Visibility", "SearchStyle", "ShowLabels", "ButtonWidth", "Alignment"].map { (key: $0, titleKey: "Nagram.BottomBarLayout.\($0)") }, makeController: { context, key in
            return nagramBottomBarSettingsController(context: context, focusOnRow: key)
        })
    case "Nagram.MessageMenu":
        return NagramSubpageSearchRows(rows: NagramSettings.shared.messageMenuItemOrder.map { (key: $0.rawValue, titleKey: "Nagram.MessageMenu.Item.\($0.rawValue)") }, makeController: { context, key in
            return nagramMessageMenuSettingsController(context: context, focusOnRow: key)
        })
    case "Nagram.ChatSwipeButtons":
        return NagramSubpageSearchRows(rows: NagramChatSwipeButton.allCases.map { (key: $0.rawValue, titleKey: "Nagram.ChatSwipeButtons.\($0.rawValue)") }, makeController: { context, key in
            return nagramChatSwipeButtonsController(context: context, focusOnRow: key)
        })
    case "Nagram.GroupProfileSettings":
        return NagramSubpageSearchRows(rows: NagramGroupProfileSettingItem.allCases.map { (key: $0.rawValue, titleKey: "Nagram.GroupProfileSettings.Item.\($0.rawValue)") }, makeController: { context, key in
            return nagramGroupProfileSettingsController(context: context, focusOnRow: key)
        })
    case "Nagram.STTSettings":
        return NagramSubpageSearchRows(rows: ["STTBaseURL", "STTEndpoint", "STTAPIKey", "STTModel", "STTLanguage", "STTPrompt", "STTTest"].map { (key: $0, titleKey: "Nagram.\($0)") }, makeController: { context, key in
            return nagramSTTSettingsController(context: context, focusOnRow: key)
        })
    case "Nagram.TranslationLLMSettings":
        var keys = ["TranslationLLMAPIFormat", "TranslationLLMBaseURL", "TranslationLLMEndpoint", "TranslationLLMAPIKey", "TranslationLLMModel", "TranslationLLMFetchModels", "TranslationLLMTestModel", "TranslationLLMPrompt", "TranslationLLMUseContext"]
        if NagramSettings.shared.translationLLMAPIFormatValue == .openai {
            keys.append("TranslationLLMTemperature")
        }
        return NagramSubpageSearchRows(rows: keys.map { (key: $0, titleKey: "Nagram.\($0)") }, makeController: { context, key in
            return nagramLLMTranslationSettingsController(context: context, focusOnRow: key)
        })
    default:
        return nil
    }
}

private func nagramSearchAlternates(titleKey: String, title: String, key: String) -> [String] {
    // 非英文界面下也能用英文标题和行 key 搜到。
    var alternate: [String] = []
    let englishTitle = ngI18n(titleKey, nagramFallbackLocale)
    if englishTitle != title {
        alternate.append(englishTitle)
    }
    alternate.append(key)
    return alternate
}

private func nagramRowIsVisible(_ row: NagramRow) -> Bool {
    switch row {
    case .coreMLModel:
        return NagramSettings.shared.sensitiveMediaBackend == .coreML
    case .coreMLCategories:
        return NagramSettings.shared.sensitiveMediaBackend == .coreML && nagramCoreMLSensitiveMediaModelAvailable && !nagramCoreMLModelLoadFailed
    case let .toggle(_, _, _, isVisible):
        return isVisible()
    case let .input(_, _, _, _, _, isVisible):
        return isVisible()
    case let .slider(_, _, _, _, _, isVisible):
        return isVisible()
    case .toggleWithEnabled, .choice, .startupFolder, .navigation:
        return true
    }
}

public func nagramSettingsSearchEntries(lang: String) -> [NagramSettingsSearchEntry] {
    let groups = nagramGroups(
        hideCalls: { false },
        setHideCalls: { _ in },
        sensitiveContentConfiguration: { nil },
        setSensitiveContentEnabled: { _ in },
        setMaskSensitiveMedia: { _ in },
        sensitiveMediaScopeAction: {},
        bottomBarLayoutAction: {},
        chatSwipeButtonsAction: {},
        settingsPageItemsAction: {},
        messageMenuAction: {},
        chatToolsAction: {},
        textStyleToolbarAction: {},
        textStyleMenuAction: {},
        forwardPickerSettingsAction: {},
        regexFiltersAction: {},
        inlineBotRulesAction: {},
        llmTranslationSettingsAction: {},
        sttSettingsAction: {},
        contactOriginalNameAction: {},
        groupProfileSettingsAction: {},
        profileTabsAction: {},
        sessionBackupAction: {}
    )

    let rootTitle = "Nagram"
    var entries: [NagramSettingsSearchEntry] = [
        NagramSettingsSearchEntry(id: "nagram", title: rootTitle, alternate: [], breadcrumbs: [], makeController: { context in
            return nagramSettingsController(context: context)
        })
    ]
    for group in groups {
        let tabTitle = ngI18n(group.tab.titleKey, lang)
        let headerTitle = group.headerKey.map { ngI18n($0, lang) }
        for row in group.rows where nagramRowIsVisible(row) {
            let titleKey = nagramRowTitleKey(row)
            let key = nagramRowDeepLinkKey(row)
            let title = ngI18n(titleKey, lang)

            var breadcrumbs = [rootTitle, tabTitle]
            if let headerTitle, headerTitle != title {
                breadcrumbs.append(headerTitle)
            }

            // 另外带上 Android 侧的别名。
            var alternate = nagramSearchAlternates(titleKey: titleKey, title: title, key: key) + nagramRowDeepLinkAliases(titleKey: titleKey)
            var searchKey = key
            if titleKey == "Nagram.ChatListRowSize" {
                // Keep the ID stored in recent settings searches before row sizes were added.
                searchKey = "ChatListCompact"
                alternate.append(ngI18n("Nagram.ChatListCompact", lang))
                if lang != nagramFallbackLocale {
                    alternate.append(ngI18n("Nagram.ChatListCompact", nagramFallbackLocale))
                }
            }
            let deepLinkPath = "\(group.tab.deepLinkSection)?r=\(key)"

            entries.append(NagramSettingsSearchEntry(
                id: "nagram/\(group.tab.deepLinkSection)/\(searchKey)",
                title: title,
                alternate: alternate,
                breadcrumbs: breadcrumbs,
                makeController: { context in
                    return nagramSettingsController(context: context, deepLinkPath: deepLinkPath)
                }
            ))

            if case .navigation = row, let subpage = nagramSubpageSearchRows(parentTitleKey: titleKey) {
                for subRow in subpage.rows {
                    let subTitle = ngI18n(subRow.titleKey, lang)
                    let subKey = subRow.key
                    let makeController = subpage.makeController
                    entries.append(NagramSettingsSearchEntry(
                        id: "nagram/\(group.tab.deepLinkSection)/\(key)/\(subKey)",
                        title: subTitle,
                        alternate: nagramSearchAlternates(titleKey: subRow.titleKey, title: subTitle, key: subKey),
                        breadcrumbs: [rootTitle, tabTitle, title],
                        makeController: { context in
                            return makeController(context, subKey)
                        }
                    ))
                }
            }
        }
    }
    return entries
}

private final class NagramSettingsArguments {
    let toggle: (Int, Bool) -> Void
    let disclosureAction: (Int) -> Void
    let inputUpdated: (Int, String) -> Void
    let sliderUpdated: (Int, Int32) -> Void
    let copyDeepLink: (Int) -> Void

    init(toggle: @escaping (Int, Bool) -> Void, disclosureAction: @escaping (Int) -> Void, inputUpdated: @escaping (Int, String) -> Void, sliderUpdated: @escaping (Int, Int32) -> Void, copyDeepLink: @escaping (Int) -> Void) {
        self.toggle = toggle
        self.disclosureAction = disclosureAction
        self.inputUpdated = inputUpdated
        self.sliderUpdated = sliderUpdated
        self.copyDeepLink = copyDeepLink
    }
}

private enum NagramSettingsEntry: ItemListNodeEntry {
    case header(stableId: Int32, section: Int32, text: String)
    case toggle(stableId: Int32, section: Int32, title: String, value: Bool, enabled: Bool, enableInteractiveChanges: Bool, index: Int)
    case disclosure(stableId: Int32, section: Int32, title: String, label: String, index: Int)
    case input(stableId: Int32, section: Int32, title: String, text: String, placeholder: String, isSecret: Bool, index: Int)
    case slider(stableId: Int32, section: Int32, title: String?, minValue: Int32, maxValue: Int32, value: Int32, index: Int)
    case footer(stableId: Int32, section: Int32, text: String)

    var section: ItemListSectionId {
        switch self {
        case let .header(_, section, _): return section
        case let .toggle(_, section, _, _, _, _, _): return section
        case let .disclosure(_, section, _, _, _): return section
        case let .input(_, section, _, _, _, _, _): return section
        case let .slider(_, section, _, _, _, _, _): return section
        case let .footer(_, section, _): return section
        }
    }

    var stableId: Int32 {
        switch self {
        case let .header(stableId, _, _): return stableId
        case let .toggle(stableId, _, _, _, _, _, _): return stableId
        case let .disclosure(stableId, _, _, _, _): return stableId
        case let .input(stableId, _, _, _, _, _, _): return stableId
        case let .slider(stableId, _, _, _, _, _, _): return stableId
        case let .footer(stableId, _, _): return stableId
        }
    }

    static func ==(lhs: NagramSettingsEntry, rhs: NagramSettingsEntry) -> Bool {
        switch lhs {
        case let .header(lId, lSec, lText):
            if case let .header(rId, rSec, rText) = rhs { return lId == rId && lSec == rSec && lText == rText }
            return false
        case let .toggle(lId, lSec, lTitle, lValue, lEnabled, lEnableInteractiveChanges, lIndex):
            if case let .toggle(rId, rSec, rTitle, rValue, rEnabled, rEnableInteractiveChanges, rIndex) = rhs { return lId == rId && lSec == rSec && lTitle == rTitle && lValue == rValue && lEnabled == rEnabled && lEnableInteractiveChanges == rEnableInteractiveChanges && lIndex == rIndex }
            return false
        case let .disclosure(lId, lSec, lTitle, lLabel, lIndex):
            if case let .disclosure(rId, rSec, rTitle, rLabel, rIndex) = rhs { return lId == rId && lSec == rSec && lTitle == rTitle && lLabel == rLabel && lIndex == rIndex }
            return false
        case let .input(lId, lSec, lTitle, lText, lPlaceholder, lIsSecret, lIndex):
            if case let .input(rId, rSec, rTitle, rText, rPlaceholder, rIsSecret, rIndex) = rhs { return lId == rId && lSec == rSec && lTitle == rTitle && lText == rText && lPlaceholder == rPlaceholder && lIsSecret == rIsSecret && lIndex == rIndex }
            return false
        case let .slider(lId, lSec, lTitle, lMin, lMax, lValue, lIndex):
            if case let .slider(rId, rSec, rTitle, rMin, rMax, rValue, rIndex) = rhs { return lId == rId && lSec == rSec && lTitle == rTitle && lMin == rMin && lMax == rMax && lValue == rValue && lIndex == rIndex }
            return false
        case let .footer(lId, lSec, lText):
            if case let .footer(rId, rSec, rText) = rhs { return lId == rId && lSec == rSec && lText == rText }
            return false
        }
    }

    static func <(lhs: NagramSettingsEntry, rhs: NagramSettingsEntry) -> Bool {
        return lhs.stableId < rhs.stableId
    }

    var tag: ItemListItemTag? {
        switch self {
        case let .toggle(_, _, _, _, _, _, index):
            return NagramSettingsRowTag(index: index)
        case let .disclosure(_, _, _, _, index):
            return NagramSettingsRowTag(index: index)
        case let .input(_, _, _, _, _, _, index):
            return NagramSettingsRowTag(index: index)
        case let .slider(_, _, _, _, _, _, index):
            return NagramSettingsRowTag(index: index)
        default:
            return nil
        }
    }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let arguments = arguments as! NagramSettingsArguments
        switch self {
        case let .header(_, section, text):
            return ItemListSectionHeaderItem(presentationData: presentationData, text: text, sectionId: section)
        case let .toggle(_, section, title, value, enabled, enableInteractiveChanges, index):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: title, value: value, enableInteractiveChanges: enableInteractiveChanges, enabled: enabled, sectionId: section, style: .blocks, updated: { value in
                arguments.toggle(index, value)
            }, longTapAction: {
                arguments.copyDeepLink(index)
            }, tag: self.tag)
        case let .disclosure(_, section, title, label, index):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: title, label: label, sectionId: section, style: .blocks, action: {
                arguments.disclosureAction(index)
            }, longTapAction: {
                arguments.copyDeepLink(index)
            }, tag: self.tag)
        case let .input(_, section, title, text, placeholder, isSecret, index):
            return ItemListSingleLineInputItem(presentationData: presentationData, systemStyle: .glass, title: NSAttributedString(string: title, textColor: presentationData.theme.list.itemPrimaryTextColor), text: text, placeholder: placeholder, type: isSecret ? .password : .regular(capitalization: false, autocorrection: false), clearType: .onFocus, tag: self.tag, sectionId: section, textUpdated: { updatedText in
                arguments.inputUpdated(index, updatedText)
            }, action: {
            })
        case let .slider(_, section, title, minValue, maxValue, value, index):
            return NagramSliderItem(theme: presentationData.theme, minValue: minValue, maxValue: maxValue, value: value, title: title, sectionId: section, updated: { newValue in
                arguments.sliderUpdated(index, newValue)
            }, longTapAction: {
                arguments.copyDeepLink(index)
            }, tag: self.tag)
        case let .footer(_, section, text):
            return ItemListTextItem(presentationData: presentationData, text: .plain(text), sectionId: section)
        }
    }
}

public func nagramSettingsController(context: AccountContext, deepLinkPath: String? = nil) -> ViewController {
    var currentShowCallsTab = CallListSettings.defaultSettings.showTab
    var currentContentSettingsConfiguration: ContentSettingsConfiguration?
    let contentSettingsConfigurationPromise = Promise<ContentSettingsConfiguration?>()
    contentSettingsConfigurationPromise.set(.single(nil)
    |> then(contentSettingsConfiguration(network: context.account.network)
    |> map(Optional.init)))

    let updateSensitiveContentDisposable = MetaDisposable()
    var presentControllerImpl: ((ViewController, ViewControllerPresentationArguments?) -> Void)?
    var presentAgeVerificationImpl: ((@escaping () -> Void) -> Void)?
    var pushControllerImpl: ((ViewController) -> Void)?
    func presentAppleSensitiveMediaWarningIfNeeded() {
        guard NagramSettings.shared.maskSensitiveMedia, NagramSettings.shared.sensitiveMediaBackend == .apple,
              #available(iOS 17.0, *),
              Bundle.main.object(forInfoDictionaryKey: "NagramSensitiveContentAnalysisEnabled") as? Bool == true,
              !nagramSensitiveMediaAnalysisAvailable else { return }

        let strings = context.sharedContext.currentPresentationData.with { $0.strings }
        let lang = strings.baseLanguageCode
        let alert = textAlertController(context: context, title: ngI18n("Nagram.MaskSensitiveMedia.EnableWarningTitle", lang), text: ngI18n("Nagram.MaskSensitiveMedia.EnableWarningText", lang), actions: [
            TextAlertAction(type: .genericAction, title: strings.Common_NotNow, action: {}),
            TextAlertAction(type: .defaultAction, title: strings.AccessDenied_Settings, action: { context.sharedContext.applicationBindings.openSettings() })
        ])
        presentControllerImpl?(alert, nil)
    }
    var currentIsPremium = context.isPremium
    let groups = nagramGroups(isPremium: {
        return currentIsPremium
    }, hideCalls: {
        return !currentShowCallsTab
    }, setHideCalls: { hidden in
        var bottomBarSettings = NagramSettings.shared.bottomBarSettings
        bottomBarSettings.setVisible(.calls, visible: !hidden)
        if bottomBarSettings.searchMode == .bar && !bottomBarSettings.visibleBottomItems.isEmpty {
            bottomBarSettings.setSearchMode(.button)
        }
        NagramSettings.shared.bottomBarSettings = bottomBarSettings
        currentShowCallsTab = bottomBarSettings.isVisible(.calls)
        let _ = updateCallListSettingsInteractively(accountManager: context.sharedContext.accountManager, {
            $0.withUpdatedShowTab(currentShowCallsTab)
        }).startStandalone()
    }, sensitiveContentConfiguration: {
        return currentContentSettingsConfiguration
    }, setSensitiveContentEnabled: { value in
        let update = {
            if var settings = currentContentSettingsConfiguration {
                settings.sensitiveContentEnabled = value
                currentContentSettingsConfiguration = settings
                contentSettingsConfigurationPromise.set(.single(settings))
            }
            updateSensitiveContentDisposable.set(updateRemoteContentSettingsConfiguration(postbox: context.account.postbox, network: context.account.network, sensitiveContentEnabled: value).start())
        }
        if value {
            if requireAgeVerification(context: context) {
                presentAgeVerificationImpl?(update)
            } else {
                let presentationData = context.sharedContext.currentPresentationData.with { $0 }
                let alertController = textAlertController(context: context, title: presentationData.strings.SensitiveContent_Enable_Title, text: presentationData.strings.SensitiveContent_Enable_Text, actions: [
                    TextAlertAction(type: .genericAction, title: presentationData.strings.Common_Cancel, action: {}),
                    TextAlertAction(type: .defaultAction, title: presentationData.strings.SensitiveContent_Enable_Confirm, action: {
                        update()
                    })
                ])
                presentControllerImpl?(alertController, nil)
            }
        } else {
            update()
        }
    }, setMaskSensitiveMedia: { enabled in
        guard NagramSettings.shared.maskSensitiveMedia != enabled else { return }
        NagramSettings.shared.maskSensitiveMedia = enabled
        if enabled { presentAppleSensitiveMediaWarningIfNeeded() }
    }, sensitiveMediaScopeAction: {
        pushControllerImpl?(nagramSensitiveMediaScopeController(context: context))
    }, bottomBarLayoutAction: {
        pushControllerImpl?(nagramBottomBarSettingsController(context: context))
    }, chatSwipeButtonsAction: {
        pushControllerImpl?(nagramChatSwipeButtonsController(context: context))
    }, settingsPageItemsAction: {
        pushControllerImpl?(nagramSettingsPageItemsController(context: context))
    }, messageMenuAction: {
        pushControllerImpl?(nagramMessageMenuSettingsController(context: context))
    }, chatToolsAction: {
        pushControllerImpl?(nagramChatToolsSettingsController(context: context))
    }, textStyleToolbarAction: {
        pushControllerImpl?(nagramTextStyleToolbarSettingsController(context: context))
    }, textStyleMenuAction: {
        pushControllerImpl?(nagramTextStyleMenuSettingsController(context: context))
    }, forwardPickerSettingsAction: {
        pushControllerImpl?(nagramForwardPickerSettingsController(context: context))
    }, regexFiltersAction: {
        pushControllerImpl?(nagramRegexFilterSettingsController(context: context))
    }, inlineBotRulesAction: {
        pushControllerImpl?(nagramInlineBotRulesController(context: context))
    }, llmTranslationSettingsAction: {
        pushControllerImpl?(nagramLLMTranslationSettingsController(context: context))
    }, sttSettingsAction: {
        pushControllerImpl?(nagramSTTSettingsController(context: context))
    }, contactOriginalNameAction: {
        pushControllerImpl?(nagramContactOriginalNameSettingsController(context: context))
    }, groupProfileSettingsAction: {
        pushControllerImpl?(nagramGroupProfileSettingsController(context: context))
    }, profileTabsAction: {
        pushControllerImpl?(nagramProfileTabsController(context: context))
    }, sessionBackupAction: {
        pushControllerImpl?(nagramSessionBackupController(context: context))
    })
    let flatRows: [NagramRow] = groups.flatMap { $0.rows }
    let flatRowDeepLinks: [String] = groups.flatMap { group in
        group.rows.map { nagramSettingsDeepLink(tab: group.tab, row: $0) }
    }
    let deepLinkTarget = nagramDeepLinkTarget(deepLinkPath: deepLinkPath, groups: groups)
    let autoOpenNavigationAction: (() -> Void)? = deepLinkTarget.rowIndex.flatMap { rowIndex -> (() -> Void)? in
        guard flatRows.indices.contains(rowIndex), case let .navigation(_, action) = flatRows[rowIndex] else {
            return nil
        }
        return action
    }

    let tabPromise = ValuePromise<Int32>(deepLinkTarget.tab.rawValue, ignoreRepeated: true)

    // 本地刷新计数:toggle/choice 改值后 bump() 触发重建。slider 不 bump(节点自显示)。
    let updatePromise = ValuePromise<Int32>(0, ignoreRepeated: false)
    var updateValue: Int32 = 0
    let bump: () -> Void = {
        updateValue += 1
        updatePromise.set(updateValue)
    }

    weak var settingsController: ItemListController?
    var preparingCoreMLModel = false
    func prepareCoreMLModel(from url: URL?) {
        guard !preparingCoreMLModel, NagramSettings.shared.sensitiveMediaBackend == .coreML else { return }
        preparingCoreMLModel = true
        bump()
        Task { @MainActor in
            defer {
                preparingCoreMLModel = false
                bump()
            }
            do {
                let draft: NagramCoreMLModelDraft
                if let url {
                    draft = try await NagramCoreMLModelStore.prepareModel(from: url)
                } else {
                    draft = try await NagramCoreMLModelStore.prepareCurrentModel()
                }
                guard let controller = settingsController, controller.navigationController?.topViewController === controller,
                      NagramSettings.shared.sensitiveMediaBackend == .coreML else { return }
                pushControllerImpl?(nagramCoreMLCategoriesController(context: context, draft: draft))
            } catch {
                guard let controller = settingsController, controller.navigationController?.topViewController === controller else { return }
                controller.present(nagramCoreMLModelError(context: context, error: error), in: .window(.root))
            }
        }
    }

    func pickCoreMLModel() {
        guard !preparingCoreMLModel, NagramSettings.shared.sensitiveMediaBackend == .coreML else { return }
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        // Providers can expose .mlpackage and .mlmodelc as folders; the importer validates the selected URL.
        let picker = legacyICloudFilePicker(theme: presentationData.theme, documentTypes: ["public.data", "com.apple.package", "public.folder"], completion: { urls in
            if let url = urls.first { prepareCoreMLModel(from: url) }
        })
        presentControllerImpl?(picker, nil)
    }

    let arguments = NagramSettingsArguments(toggle: { index, value in
        switch flatRows[index] {
        case let .toggle(_, _, set, _), let .toggleWithEnabled(_, _, set, _, _):
            set(value)
            bump()
        default:
            break
        }
    }, disclosureAction: { index in
        let row = flatRows[index]
        if case let .choice(titleKey, prefix, options, _, set) = row {
            // 参照 InstalledStickerPacksController.openSuggestOptions:disclosure 点击弹 ActionSheet 选档。
            let presentationData = context.sharedContext.currentPresentationData.with { $0 }
            let lang = presentationData.strings.baseLanguageCode
            let actionSheet = ActionSheetController(presentationData: presentationData)
            if titleKey == "Nagram.MaskSensitiveMedia.Backend", NagramSettings.shared.sensitiveMediaBackend != .apple {
                actionSheet.dismissed = { _ in
                    DispatchQueue.main.async { presentAppleSensitiveMediaWarningIfNeeded() }
                }
            }
            let dismissAction: () -> Void = { [weak actionSheet] in
                actionSheet?.dismissAnimated()
            }
            var items: [ActionSheetItem] = [ActionSheetTextItem(title: ngI18n(titleKey, lang))]
            let effectiveOptions = titleKey == "Nagram.ChatListMessagePreviewStyle" && !NagramSettings.shared.chatListRowSize.allowsThreeLinePreview ? ["two"] : options
            for option in effectiveOptions {
                items.append(ActionSheetButtonItem(title: ngI18n("\(prefix).\(option)", lang), color: .accent, action: {
                    dismissAction()
                    set(option)
                    bump()
                }))
            }
            actionSheet.setItemGroups([
                ActionSheetItemGroup(items: items),
                ActionSheetItemGroup(items: [ActionSheetButtonItem(title: presentationData.strings.Common_Cancel, action: { dismissAction() })])
            ])
            presentControllerImpl?(actionSheet, ViewControllerPresentationArguments(presentationAnimation: .modalSheet))
        } else if case .coreMLModel = row {
            pickCoreMLModel()
        } else if case .coreMLCategories = row {
            prepareCoreMLModel(from: nil)
        } else if case let .startupFolder(titleKey) = row {
            let presentationData = context.sharedContext.currentPresentationData.with { $0 }
            let lang = presentationData.strings.baseLanguageCode
            let accountPeerId = context.account.peerId.toInt64()
            let _ = (context.engine.peers.updatedChatListFilters()
            |> take(1)
            |> deliverOnMainQueue).startStandalone(next: { filters in
                let actionSheet = ActionSheetController(presentationData: presentationData)
                let dismissAction: () -> Void = { [weak actionSheet] in
                    actionSheet?.dismissAnimated()
                }
                let setMode: (NagramChatListStartupFolderMode, Int32?) -> Void = { mode, folderId in
                    NagramSettings.shared.chatListStartupFolderMode = mode.rawValue
                    if let folderId {
                        NagramSettings.shared.setChatListStartupSpecificFolderId(folderId, accountPeerId: accountPeerId)
                    }
                    bump()
                }
                var modeItems: [ActionSheetItem] = [
                    ActionSheetTextItem(title: ngI18n(titleKey, lang)),
                    ActionSheetButtonItem(title: ngI18n("Nagram.ChatListStartupFolder.telegram", lang), color: .accent, action: {
                        dismissAction()
                        setMode(.telegramDefault, nil)
                    }),
                    ActionSheetButtonItem(title: ngI18n("Nagram.ChatListStartupFolder.last", lang), color: .accent, action: {
                        dismissAction()
                        setMode(.last, nil)
                    })
                ]
                var folderItems: [ActionSheetItem] = [
                    ActionSheetButtonItem(title: presentationData.strings.ChatList_Tabs_AllChats, color: .accent, action: {
                        dismissAction()
                        setMode(.specific, NagramSettings.chatListAllChatsFolderId)
                    })
                ]
                for filter in filters {
                    if case let .filter(id, title, _, _) = filter {
                        folderItems.append(ActionSheetButtonItem(title: title.text, color: .accent, action: {
                            dismissAction()
                            setMode(.specific, id)
                        }))
                    }
                }
                modeItems.append(ActionSheetTextItem(title: ngI18n("Nagram.ChatListStartupFolder.specific", lang)))
                actionSheet.setItemGroups([
                    ActionSheetItemGroup(items: modeItems),
                    ActionSheetItemGroup(items: folderItems),
                    ActionSheetItemGroup(items: [ActionSheetButtonItem(title: presentationData.strings.Common_Cancel, action: { dismissAction() })])
                ])
                presentControllerImpl?(actionSheet, ViewControllerPresentationArguments(presentationAnimation: .modalSheet))
            })
        } else if case let .navigation(_, action) = row {
            action()
        }
    }, inputUpdated: { index, value in
        if case let .input(_, _, _, set, _, _) = flatRows[index] {
            set(value)
        }
    }, sliderUpdated: { index, value in
        // 只写值,不 bump:滑杆节点拖动时自更新中央「X%」,无需重建列表 → 避开重入崩溃。
        if case let .slider(_, _, _, _, set, _) = flatRows[index] {
            set(value)
        }
    }, copyDeepLink: { index in
        guard flatRowDeepLinks.indices.contains(index) else {
            return
        }
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        UIPasteboard.general.string = flatRowDeepLinks[index]
        HapticFeedback().tap()
        presentControllerImpl?(UndoOverlayController(presentationData: presentationData, content: .linkCopied(title: nil, text: presentationData.strings.Conversation_LinkCopied), elevatedLayout: false, animateInAsReplacement: false, action: { _ in
            return false
        }), nil)
    })

    let modelHealthDisposable = MetaDisposable()
    let detectionSettings = Promise(initializeOnFirstAccess: combineLatest(queue: .mainQueue(),
        context.sharedContext.applicationBindings.applicationInForeground |> distinctUntilChanged,
        nagramMaskSensitiveMediaSignal(),
        nagramSensitiveMediaBackendSignal()
    ))
    let premiumSignal = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: context.account.peerId))
    |> map { peer -> Bool in
        return peer?.isPremium ?? false
    }
    |> distinctUntilChanged
    let signal = combineLatest(queue: .mainQueue(),
        context.sharedContext.presentationData,
        tabPromise.get(),
        combineLatest(updatePromise.get(), nagramCoreMLModelChanges(), detectionSettings.get(), nagramChatListRowLayoutSignal(), premiumSignal),
        contentSettingsConfigurationPromise.get(),
        context.sharedContext.accountManager.sharedData(keys: [ApplicationSpecificSharedDataKeys.callListSettings])
        |> map { sharedData -> Bool in
            return sharedData.entries[ApplicationSpecificSharedDataKeys.callListSettings]?.get(CallListSettings.self)?.showTab ?? CallListSettings.defaultSettings.showTab
        },
        context.engine.peers.updatedChatListFilters()
        |> map { filters -> [Int32: String] in
            var titles: [Int32: String] = [:]
            for case let .filter(id, title, _, _) in filters {
                titles[id] = title.text
            }
            return titles
        }
    )
    |> deliverOnMainQueue
    |> map { presentationData, selectedTab, triggers, contentSettingsConfiguration, showCallsTab, folderTitles -> (ItemListControllerState, (ItemListNodeState, Any)) in
        currentIsPremium = triggers.4
        currentShowCallsTab = showCallsTab
        currentContentSettingsConfiguration = contentSettingsConfiguration
        let lang = presentationData.strings.baseLanguageCode

        // stableId 必须全局唯一且稳定:遍历所有 group 全局递增分配,当前 tab 只取子集。
        // 否则切 tab 时同 stableId 指向不同类型 entry,ItemList diff 会用错 item 类型 update node 而崩溃。
        var entries: [NagramSettingsEntry] = []
        var initialScrollToItem: ListViewScrollToItem?
        var stableId: Int32 = 0
        var globalRowIndex = 0
        for (groupIndex, group) in groups.enumerated() {
            let isCurrent = group.tab.rawValue == selectedTab
            let sectionId = Int32(groupIndex)

            let headerStableId = stableId
            stableId += 1
            if isCurrent, let headerKey = group.headerKey {
                entries.append(.header(stableId: headerStableId, section: sectionId, text: ngI18n(headerKey, lang)))
            }

            for row in group.rows {
                let rowStableId = stableId
                stableId += 1
                let rowIndex = globalRowIndex
                globalRowIndex += 1
                if isCurrent {
                    if deepLinkTarget.rowIndex == rowIndex {
                        initialScrollToItem = ListViewScrollToItem(index: entries.count, position: .visible, animated: false, curve: .Default(duration: nil), directionHint: .Down)
                    }
                    switch row {
                    case let .toggle(titleKey, get, _, isVisible):
                        guard isVisible() else { continue }
                        entries.append(.toggle(stableId: rowStableId, section: sectionId, title: ngI18n(titleKey, lang), value: get(), enabled: true, enableInteractiveChanges: true, index: rowIndex))
                    case let .toggleWithEnabled(titleKey, get, _, enabled, enableInteractiveChanges):
                        entries.append(.toggle(stableId: rowStableId, section: sectionId, title: ngI18n(titleKey, lang), value: get(), enabled: enabled(), enableInteractiveChanges: enableInteractiveChanges, index: rowIndex))
                    case let .choice(titleKey, prefix, _, current, _):
                        entries.append(.disclosure(stableId: rowStableId, section: sectionId, title: ngI18n(titleKey, lang), label: ngI18n("\(prefix).\(current())", lang), index: rowIndex))
                    case let .input(titleKey, placeholderKey, get, _, isSecret, isVisible):
                        if isVisible() {
                            entries.append(.input(stableId: rowStableId, section: sectionId, title: ngI18n(titleKey, lang), text: get(), placeholder: ngI18n(placeholderKey, lang), isSecret: isSecret, index: rowIndex))
                        }
                    case let .startupFolder(titleKey):
                        entries.append(.disclosure(stableId: rowStableId, section: sectionId, title: ngI18n(titleKey, lang), label: nagramChatListStartupFolderLabel(accountPeerId: context.account.peerId.toInt64(), folderTitles: folderTitles, strings: presentationData.strings, lang: lang), index: rowIndex))
                    case .coreMLModel:
                        guard nagramRowIsVisible(row) else { continue }
                        let label: String
                        if preparingCoreMLModel {
                            label = ngI18n("Nagram.MaskSensitiveMedia.Model.Importing", lang)
                        } else if let name = NagramCoreMLModelStore.importedModelName {
                            label = name
                        } else {
                            label = nagramCoreMLSensitiveMediaModelAvailable ? ngI18n("Nagram.MaskSensitiveMedia.Model.BuiltIn", lang) : ""
                        }
                        entries.append(.disclosure(stableId: rowStableId, section: sectionId, title: ngI18n(nagramRowTitleKey(row), lang), label: label, index: rowIndex))
                    case .coreMLCategories:
                        guard nagramRowIsVisible(row) else { continue }
                        entries.append(.disclosure(stableId: rowStableId, section: sectionId, title: ngI18n(nagramRowTitleKey(row), lang), label: "", index: rowIndex))
                    case let .slider(titleKey, minValue, maxValue, get, _, isVisible):
                        if isVisible() {
                            entries.append(.slider(stableId: rowStableId, section: sectionId, title: titleKey.map { ngI18n($0, lang) }, minValue: minValue, maxValue: maxValue, value: get(), index: rowIndex))
                        }
                    case let .navigation(titleKey, _):
                        entries.append(.disclosure(stableId: rowStableId, section: sectionId, title: ngI18n(titleKey, lang), label: "", index: rowIndex))
                    }
                }
            }

            let footerStableId = stableId
            stableId += 1
            if isCurrent, !group.footerKeys.isEmpty {
                let footerText = group.footerKeys.compactMap { key -> String? in
                    if key == "Nagram.StarsReaction.PremiumRequired.Footer" && currentIsPremium {
                        return nil
                    }
                    guard key == "Nagram.MaskSensitiveMedia.Footer" else { return ngI18n(key, lang) }
                    let text = ngI18n(nagramSensitiveMediaFooterKey(), lang)
                    if NagramSettings.shared.maskSensitiveMedia, NagramSettings.shared.sensitiveMediaBackend == .coreML {
                        return text + "\n" + ngI18n("Nagram.MaskSensitiveMedia.Model.Requirements", lang)
                    }
                    return text
                }.joined(separator: "\n\n")
                entries.append(.footer(stableId: footerStableId, section: sectionId, text: footerText))
            }
        }

        let tabTitles = NagramTab.allCases.map { ngI18n($0.titleKey, lang) }
        let controllerState = ItemListControllerState(presentationData: ItemListPresentationData(presentationData), title: .sectionControl(tabTitles, Int(selectedTab)), leftNavigationButton: nil, rightNavigationButton: nil, backNavigationButton: ItemListBackButton(title: presentationData.strings.Common_Back))
        let listState = ItemListNodeState(presentationData: ItemListPresentationData(presentationData), entries: entries, style: .blocks, ensureVisibleItemTag: deepLinkTarget.rowIndex.map { NagramSettingsRowTag(index: $0) }, initialScrollToItem: initialScrollToItem, animateChanges: false)

        return (controllerState, (listState, arguments))
    }
    |> afterDisposed {
        updateSensitiveContentDisposable.dispose()
        modelHealthDisposable.dispose()
    }

    let controller = ItemListController(context: context, state: signal)
    controller.didAppear = { _ in
        let shouldCheck = combineLatest(queue: .mainQueue(), tabPromise.get(), detectionSettings.get())
        |> map { tab, settings in
            let (foreground, enabled, backend) = settings
            return tab == NagramTab.experimental.rawValue && foreground && enabled && backend == .coreML
        }
        |> distinctUntilChanged
        modelHealthDisposable.set(shouldCheck.start(next: { active in
            if active { nagramRefreshCoreMLModelHealth() }
        }))
    }
    controller.didDisappear = { _ in modelHealthDisposable.set(nil) }
    settingsController = controller
    controller.navigationPresentation = .default
    if let autoOpenNavigationAction {
        var didAutoOpenNavigation = false
        controller.afterLayout {
            guard !didAutoOpenNavigation else {
                return
            }
            didAutoOpenNavigation = true
            Queue.mainQueue().after(0.15, {
                autoOpenNavigationAction()
            })
        }
    } else if let rowIndex = deepLinkTarget.rowIndex {
        let targetTag = NagramSettingsRowTag(index: rowIndex)
        controller.afterLayout { [weak controller] in
            guard let controller else {
                return
            }
            var didHighlight = false
            for delay in [0.35, 0.75, 1.15] {
                Queue.mainQueue().after(delay, { [weak controller] in
                    guard !didHighlight, let itemNode = controller?.itemNode(forTag: targetTag) as? ItemListItemNode else {
                        return
                    }
                    didHighlight = true
                    itemNode.displayHighlight()
                })
            }
        }
    }
    controller.titleControlValueChanged = { index in
        tabPromise.set(Int32(index))
    }
    presentControllerImpl = { [weak controller] c, presentationArguments in
        controller?.present(c, in: .window(.root), with: presentationArguments)
    }
    presentAgeVerificationImpl = { [weak controller] update in
        guard let controller else {
            return
        }
        presentAgeVerification(context: context, parentController: controller, completion: {
            update()
        })
    }
    pushControllerImpl = { [weak controller] c in
        (controller?.navigationController as? NavigationController)?.pushViewController(c, animated: true)
    }
    return controller
}
