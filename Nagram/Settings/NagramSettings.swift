import Foundation

// MARK: NAGRAM — 增强开关集中地。
// 数据层零 Telegram 依赖，本地 UserDefaults + iCloud KVS 镜像。每个开关一行 @NagramDefault 声明（复用核心）。
// 默认值原则：增强开关默认 = 不改变 Telegram 原生行为（除明确语义需要）。

/// 极简 UserDefaults property wrapper。支持 Bool / Int32 / String（覆盖全部开关类型）。
/// 无缓存：直读直写，配合 nagramBoolSignal 的 didChangeNotification 监听天然一致。
@propertyWrapper
public struct NagramDefault<T> {
    private let key: String
    private let defaultValue: T

    public init(_ key: String, _ defaultValue: T) {
        self.key = key
        self.defaultValue = defaultValue
    }

    public var wrappedValue: T {
        get {
            let defaults = NagramDemoMode.userDefaults
            guard defaults.object(forKey: key) != nil else { return defaultValue }
            switch T.self {
            case is Bool.Type:
                return defaults.bool(forKey: key) as! T
            case is Int32.Type:
                return Int32(defaults.integer(forKey: key)) as! T
            case is String.Type:
                return (defaults.string(forKey: key) ?? (defaultValue as! String)) as! T
            default:
                return (defaults.object(forKey: key) as? T) ?? defaultValue
            }
        }
        nonmutating set {
            NagramSettingsCloudSync.shared.set(newValue, forKey: key)
        }
    }
}

public enum NagramChatListSwipeAction: String {
    case both
    case folderSwitch = "switch"
    case quickActions = "quick"
    case none

    public var allowsFolderSwitch: Bool {
        switch self {
        case .both, .folderSwitch:
            return true
        case .quickActions, .none:
            return false
        }
    }

    public var allowsQuickActions: Bool {
        switch self {
        case .both, .quickActions:
            return true
        case .folderSwitch, .none:
            return false
        }
    }
}

public enum NagramCommunityAvatarTapAction: String, CaseIterable {
    case chat
    case community
    case arrow
}

public enum NagramChatListStartupFolderMode: String {
    case telegramDefault = "telegram"
    case last
    case specific
}

public enum NagramChatListFolderTabDisplayMode: String {
    case text
    case icon
    case iconAndText = "both"
}

public enum NagramChatListMessagePreviewStyle: String {
    case three
    case two
}

public enum NagramGlassTransparencyMode: String {
    case system
    case custom
}

public enum NagramRoundVideoCamera: String {
    case front
    case back
}

public enum NagramSensitiveMediaBackend: String, CaseIterable {
    case apple
    case coreML
}

public enum NagramSensitiveMediaScope: String, CaseIterable {
    case privateChats
    case groups
    case channels
    case savedMessages
    case archivedChats
}

public enum NagramSensitiveMediaContentType: String, CaseIterable {
    case instantView
    case stories
}

/// 系统设置页可隐藏的条目，按设置页分区顺序排列。Nagram 入口不在其中，以免隐藏后无法再进入。
public enum NagramSettingsPageItem: String, CaseIterable, Hashable {
    case emojiStatus
    case profileColor
    case setAvatar
    case setUsername
    case suggestions
    case accounts
    case addAccount
    case myProfile
    case wallet
    case proxy
    case miniApps
    case savedMessages
    case recentCalls
    case contacts
    case devices
    case chatFolders
    case notifications
    case privacy
    case dataAndStorage
    case appearance
    case powerSaving
    case language
    case premium
    case stars
    case ton
    case business
    case sendGift
    case passport
    case appleWatch
    case support
    case faq
    case tips
}

public enum NagramGroupProfileSettingItem: String, CaseIterable, Hashable {
    case groupType
    case inviteLinks
    case linkedChannel
    case reactions
    case appearance
    case history
    case topics
    case location
    case members
    case permissions
    case admins
    case memberRequests
    case removedUsers
    case recentActions
    case community
    case deleteGroup
    case other
}

public enum NagramChineseScriptMode: String, CaseIterable {
    case off
    case simplified
    case traditional
}

public enum NagramTranslationProvider: String, CaseIterable {
    case telegram
    case google
    case googleCN = "google-cn"
    case microsoft
    case yandex
    case transmart
    case llm
}

public enum NagramTranslationLLMAPIFormat: String, CaseIterable {
    case openai
    case anthropic

    public var defaultBaseURL: String {
        switch self {
        case .openai:
            return "https://api.openai.com"
        case .anthropic:
            return "https://api.anthropic.com"
        }
    }

    public var defaultTranslationEndpoint: String {
        switch self {
        case .openai:
            return "/v1/chat/completions"
        case .anthropic:
            return "/v1/messages"
        }
    }

    public var defaultModelsEndpoint: String {
        return "/v1/models"
    }
}

public final class NagramSettings {
    public static let shared = NagramSettings()
    public static let chatListAllChatsFolderId: Int32 = -1
    public static let recentStickerLimitOptions: [Int32] = [20, 30, 40, 50, 60, 80, 100, 120, 150, 200]
    public static let videoSeekIntervalOptions: [Int32] = [5, 10, 15, 30, 60]
    public static let messageDoubleTapSameAsUnified = "sameAsUnified"
    public static let chineseScriptModeKey = "nagram.chineseScriptMode"
    public static let chatListRowSizeKey = "nagram.chatListRowSize"
    public static let legacyChatListCompactKey = "nagram.chatListCompact"
    public static let showAppBadgeKey = "nagram.showAppBadge"
    public static let chatListMessagePreviewStyleKey = "nagram.chatListMessagePreviewStyle"

    public static func isICloudSyncEnabled(defaults: UserDefaults = NagramDemoMode.userDefaults) -> Bool {
        return NagramSettingsCloudSync.isEnabled(defaults: defaults)
    }

    /// 构建是否带 iCloud KVS entitlement；为 false 时设置页不显示 iCloud 同步开关。
    public static var isICloudSyncAvailable: Bool {
        return NagramSettingsCloudSync.isKeyValueStoreAvailable
    }

    /// 启动时由 AppDelegate 按 BuildConfig 调用一次。`shared` 可能在此之前已初始化，所以这里补一次 start。
    public static func setICloudSyncAvailable(_ available: Bool) {
        NagramSettingsCloudSync.isKeyValueStoreAvailable = available
        if available {
            NagramSettingsCloudSync.shared.start()
        }
    }

    private init() {
        NagramSettingsCloudSync.shared.start()
    }

    /// iCloud KVS 同步开关。保持本地-only,避免关闭同步的选择被云端覆盖。
    public var iCloudSyncEnabled: Bool {
        get {
            return Self.isICloudSyncEnabled()
        }
        set {
            NagramSettingsCloudSync.shared.setEnabled(newValue)
        }
    }

    /// 会话备份是否写入 iCloud 钥匙串。关闭后仅存本机，
    /// 也不再执行可同步查询（那种查询可能要等 iCloud 钥匙串响应）。
    @NagramDefault("nagram.sessionBackupICloudSync", true)
    public var sessionBackupICloudSync: Bool

    // MARK: 波次 1 — 解除内容保护（沿用 forceCopy key 以平滑迁移）
    @NagramDefault("nagram.forceCopyEnabled", false)
    public var forceCopyEnabled: Bool

    // MARK: 敏感内容
    /// 沿用旧键，保留用户已有的本地和 iCloud 设置。
    public static let autoShowMaskedContentKey = "nagram.skipSensitiveContentWarning"
    @NagramDefault(NagramSettings.autoShowMaskedContentKey, false)
    public var autoShowMaskedContent: Bool

    public static let maskSensitiveMediaKey = "nagram.maskSensitiveMedia"
    @NagramDefault(NagramSettings.maskSensitiveMediaKey, false)
    public var maskSensitiveMedia: Bool

    static let sensitiveMediaBackendKey = "nagram.sensitiveMediaBackend"
    @NagramDefault(NagramSettings.sensitiveMediaBackendKey, NagramSensitiveMediaBackend.apple.rawValue)
    private var sensitiveMediaBackendValue: String

    public var sensitiveMediaBackend: NagramSensitiveMediaBackend {
        get { NagramSensitiveMediaBackend(rawValue: self.sensitiveMediaBackendValue) ?? .apple }
        set { self.sensitiveMediaBackendValue = newValue.rawValue }
    }

    static let sensitiveMediaScopesKey = "nagram.sensitiveMediaScopes"
    @NagramDefault(NagramSettings.sensitiveMediaScopesKey, NagramSensitiveMediaScope.allCases.map(\.rawValue))
    private var sensitiveMediaScopeValues: [String]

    public var sensitiveMediaScopes: Set<NagramSensitiveMediaScope> {
        get { Set(self.sensitiveMediaScopeValues.compactMap(NagramSensitiveMediaScope.init(rawValue:))) }
        set {
            // Preserve the old content-type default before the two selections start changing independently.
            if NagramDemoMode.userDefaults.object(forKey: Self.sensitiveMediaContentTypesKey) == nil {
                self.sensitiveMediaContentTypes = self.legacySensitiveMediaContentTypes
            }
            self.sensitiveMediaScopeValues = NagramSensitiveMediaScope.allCases.filter(newValue.contains).map(\.rawValue)
        }
    }

    static let sensitiveMediaContentTypesKey = "nagram.sensitiveMediaContentTypes"
    private var legacySensitiveMediaContentTypes: Set<NagramSensitiveMediaContentType> {
        return self.sensitiveMediaScopes.isEmpty ? [] : Set(NagramSensitiveMediaContentType.allCases)
    }

    public var sensitiveMediaContentTypes: Set<NagramSensitiveMediaContentType> {
        get {
            if let values = NagramDemoMode.userDefaults.stringArray(forKey: Self.sensitiveMediaContentTypesKey) {
                return Set(values.compactMap(NagramSensitiveMediaContentType.init(rawValue:)))
            }
            return self.legacySensitiveMediaContentTypes
        }
        set {
            let values = NagramSensitiveMediaContentType.allCases.filter(newValue.contains).map(\.rawValue)
            NagramSettingsCloudSync.shared.set(values, forKey: Self.sensitiveMediaContentTypesKey)
        }
    }

    // MARK: 波次 3 批 A — 纯 UI 单点开关
    public static let hideChannelStarsReactionKey = "nagram.hideChannelStarsReaction"
    public static let confirmStarsReactionKey = "nagram.confirmStarsReaction"
    /// 隐藏消息反应
    @NagramDefault("nagram.hideReactions", false)
    public var hideReactions: Bool
    /// 隐藏频道发送 Star 表情回应（仅 Telegram Premium）
    @NagramDefault(NagramSettings.hideChannelStarsReactionKey, false)
    public var hideChannelStarsReaction: Bool
    /// 发送 Star 表情回应前确认（仅 Telegram Premium）
    @NagramDefault(NagramSettings.confirmStarsReactionKey, false)
    public var confirmStarsReaction: Bool

    public func shouldHideChannelStarsReaction(isPremium: Bool) -> Bool {
        return isPremium && self.hideChannelStarsReaction
    }

    public func shouldConfirmStarsReaction(isPremium: Bool) -> Bool {
        return isPremium && self.confirmStarsReaction
    }
    /// 禁止上滑到下一个未读频道
    @NagramDefault("nagram.disableScrollToNextChannel", false)
    public var disableScrollToNextChannel: Bool
    /// 禁止上滑到下一个主题
    @NagramDefault("nagram.disableScrollToNextTopic", false)
    public var disableScrollToNextTopic: Bool
    /// 禁用图库内相机
    @NagramDefault("nagram.disableGalleryCamera", false)
    public var disableGalleryCamera: Bool
    /// 禁用图库内相机实时预览
    @NagramDefault("nagram.disableGalleryCameraPreview", false)
    public var disableGalleryCameraPreview: Bool
    /// 圆形视频拍摄默认使用的摄像头
    @NagramDefault("nagram.roundVideoCamera", NagramRoundVideoCamera.front.rawValue)
    public var roundVideoCamera: String
    /// 隐藏「以频道身份发送」按钮
    @NagramDefault("nagram.disableSendAsButton", false)
    public var disableSendAsButton: Bool
    /// 输入框左侧显示当前账号头像（有「以…身份发送」头像的聊天保持原样）
    @NagramDefault("nagram.showAccountAvatarInInput", false)
    public var showAccountAvatarInInput: Bool
    /// 账号头像只在登录了多个账号时显示
    @NagramDefault("nagram.showAccountAvatarInInputOnlyWithMultipleAccounts", true)
    public var showAccountAvatarInInputOnlyWithMultipleAccounts: Bool
    /// 隐藏语音录制按钮
    @NagramDefault("nagram.hideRecordingButton", false)
    public var hideRecordingButton: Bool
    /// 隐藏群组输入框的「/」命令按钮
    @NagramDefault("nagram.hideGroupCommandButton", false)
    public var hideGroupCommandButton: Bool
    /// 隐藏私聊输入框的礼物按钮
    @NagramDefault("nagram.hidePrivateChatGiftButton", false)
    public var hidePrivateChatGiftButton: Bool
    /// 消息时间戳显示秒
    @NagramDefault("nagram.secondsInMessages", false)
    public var secondsInMessages: Bool
    /// 在转发来源后显示原始消息时间
    @NagramDefault("nagram.showForwardedMessageDate", false)
    public var showForwardedMessageDate: Bool
    /// 转发时默认隐藏发送者（默认关 = 原生）
    @NagramDefault("nagram.forwardHideSenderNamesByDefault", false)
    public var forwardHideSenderNamesByDefault: Bool

    /// 转发与分享弹窗：全局默认样式（"default" / "gridSheet" / "listModal"）
    @NagramDefault(NagramForwardPickerPreference.defaultStyleKey, NagramForwardPickerStyle.default.rawValue)
    public var forwardPickerDefaultStyle: String
    /// 转发与分享弹窗：聊天消息转发样式覆盖（"inherit" / "gridSheet" / "listModal"）
    @NagramDefault(NagramForwardPickerPreference.chatStyleKey, NagramForwardPickerPreference.inheritDefault)
    public var forwardPickerChatStyle: String
    /// 转发与分享弹窗：快捷转发按钮样式覆盖（"inherit" / "gridSheet" / "listModal"）
    @NagramDefault(NagramForwardPickerPreference.quickStyleKey, NagramForwardPickerPreference.inheritDefault)
    public var forwardPickerQuickStyle: String
    /// 转发与分享弹窗：媒体画廊与音频转发样式覆盖（"inherit" / "gridSheet" / "listModal"）
    @NagramDefault(NagramForwardPickerPreference.galleryStyleKey, NagramForwardPickerPreference.inheritDefault)
    public var forwardPickerGalleryStyle: String
    /// 转发与分享弹窗：链接与杂项分享样式覆盖（"inherit" / "gridSheet" / "listModal"）
    @NagramDefault(NagramForwardPickerPreference.linkStyleKey, NagramForwardPickerPreference.inheritDefault)
    public var forwardPickerLinkStyle: String
    /// 转发列表弹窗是否显示联系人切换器（默认开 = 原生）
    @NagramDefault(NagramForwardPickerPreference.showContactsKey, true)
    public var forwardPickerShowContacts: Bool
    /// 转发/分享弹窗是否显示外部分享（默认开 = 原生）
    @NagramDefault(NagramForwardPickerPreference.showExternalShareKey, true)
    public var forwardPickerShowExternalShare: Bool
    /// 列表转发弹窗单选聊天时直接发送，而非跳进目标聊天挂起转发条（默认关 = 原生）
    @NagramDefault(NagramForwardPickerPreference.directSendOnSingleTapKey, false)
    public var forwardPickerDirectSendOnSingleTap: Bool

    public var forwardPickerDefaultStyleValue: NagramForwardPickerStyle {
        return NagramForwardPickerStyle(rawValue: self.forwardPickerDefaultStyle) ?? .default
    }

    public func forwardPickerSceneStyleRawValue(for scene: NagramForwardPickerScene) -> String {
        let value: String
        switch scene {
        case .chatForward:
            value = self.forwardPickerChatStyle
        case .quickForward:
            value = self.forwardPickerQuickStyle
        case .galleryForward:
            value = self.forwardPickerGalleryStyle
        case .linkAndOther:
            value = self.forwardPickerLinkStyle
        }
        if value == NagramForwardPickerPreference.inheritDefault || NagramForwardPickerStyle(rawValue: value) != nil {
            return value
        }
        return NagramForwardPickerPreference.inheritDefault
    }

    public func setForwardPickerSceneStyleRawValue(_ value: String, for scene: NagramForwardPickerScene) {
        switch scene {
        case .chatForward:
            self.forwardPickerChatStyle = value
        case .quickForward:
            self.forwardPickerQuickStyle = value
        case .galleryForward:
            self.forwardPickerGalleryStyle = value
        case .linkAndOther:
            self.forwardPickerLinkStyle = value
        }
    }

    public func resolvedForwardPickerStyle(for scene: NagramForwardPickerScene) -> NagramForwardPickerStyle {
        let sceneRaw = self.forwardPickerSceneStyleRawValue(for: scene)
        if sceneRaw != NagramForwardPickerPreference.inheritDefault, let style = NagramForwardPickerStyle(rawValue: sceneRaw), style != .default {
            return style
        }
        let defaultStyle = self.forwardPickerDefaultStyleValue
        if defaultStyle != .default {
            return defaultStyle
        }
        return scene.nativeStyle
    }

    /// 群简介里的外部网址可点击（默认关 = 原生只识别 Telegram 内部链接）
    @NagramDefault("nagram.groupDescriptionExternalLinks", false)
    public var groupDescriptionExternalLinks: Bool

    /// 未读消息全部被过滤规则隐藏的聊天自动标为已读（同步到服务器）
    @NagramDefault("nagram.regexFilters.autoReadHidden", false)
    public var regexFiltersAutoReadHidden: Bool

    /// 频道消息在浏览数后显示转发次数
    @NagramDefault("nagram.showChannelForwardCount", false)
    public var showChannelForwardCount: Bool

    /// 在气泡时间后显示消息 ID（仅群组、超级群组和频道，与 Android Nagram 一致）
    @NagramDefault("nagram.showMessageId", false)
    public var showMessageId: Bool
    /// 在本机转换收发消息气泡里的中文字体，默认沿用原文。
    @NagramDefault(NagramSettings.chineseScriptModeKey, NagramChineseScriptMode.off.rawValue)
    public var chineseScriptMode: String
    /// 隐藏频道底部面板按钮
    @NagramDefault("nagram.hideChannelBottomButton", false)
    public var hideChannelBottomButton: Bool
    /// 隐藏赞助消息和代理赞助频道入口
    @NagramDefault("nagram.hideSponsoredMessages", false)
    public var hideSponsoredMessages: Bool
    /// 隐藏一对一私聊中对方的输入、上传和选贴纸状态
    @NagramDefault("nagram.hidePrivateChatActivities", false)
    public var hidePrivateChatActivities: Bool
    /// 刷新消息窗口时，若刷新前位于最新消息边界，则继续保持在最新消息
    @NagramDefault("nagram.stayAtLatestMessageAfterRefresh", false)
    public var stayAtLatestMessageAfterRefresh: Bool
    /// 底部搜索栏模式下，全局搜索结果从下往上排列（最相关的结果贴近搜索框）
    @NagramDefault("nagram.bottomUpGlobalSearchResults", false)
    public var bottomUpGlobalSearchResults: Bool
    /// 聊天内搜索消息的结果列表从下往上排列（最新的结果在最下方）
    @NagramDefault("nagram.bottomUpChatSearchResults", false)
    public var bottomUpChatSearchResults: Bool
    /// 单手模式：聊天内搜索框放在底部、紧贴键盘上方，而不是顶部导航栏
    @NagramDefault("nagram.chatSearchFieldAtBottom", false)
    public var chatSearchFieldAtBottom: Bool
    /// 通话前确认（默认关 = 保持原生无确认）
    @NagramDefault("nagram.confirmCalls", false)
    public var confirmCalls: Bool
    /// 取消消息置顶前确认，含消息菜单的取消置顶和取消所有置顶（默认关 = 保持原生行为）
    @NagramDefault("nagram.confirmUnpin", false)
    public var confirmUnpin: Bool

    public static let notifyPinnedMessagesKey = "nagram.notifyPinnedMessages"

    private static let notifyPinnedMessagesSharedDefaults: UserDefaults? = {
        guard !NagramDemoMode.isEnabled, let bundleIdentifier = Bundle.main.bundleIdentifier else {
            return nil
        }
        let extensionSuffix = ".NotificationService"
        let baseBundleIdentifier = bundleIdentifier.hasSuffix(extensionSuffix)
            ? String(bundleIdentifier.dropLast(extensionSuffix.count))
            : bundleIdentifier
        return UserDefaults(suiteName: "group.\(baseBundleIdentifier)")
    }()

    /// 置顶消息通知（默认开 = 保持原生行为；关闭后静音群组的置顶不再强制通知）
    public var notifyPinnedMessages: Bool {
        get {
            let isExtension = Bundle.main.bundleIdentifier?.hasSuffix(".NotificationService") == true
            if isExtension, let sharedDefaults = Self.notifyPinnedMessagesSharedDefaults {
                guard sharedDefaults.object(forKey: Self.notifyPinnedMessagesKey) != nil else {
                    return true
                }
                return sharedDefaults.bool(forKey: Self.notifyPinnedMessagesKey)
            }
            let defaults = NagramDemoMode.userDefaults
            let value = defaults.object(forKey: Self.notifyPinnedMessagesKey) != nil
                ? defaults.bool(forKey: Self.notifyPinnedMessagesKey)
                : true
            if !isExtension, let sharedDefaults = Self.notifyPinnedMessagesSharedDefaults, sharedDefaults.object(forKey: Self.notifyPinnedMessagesKey) as? Bool != value {
                sharedDefaults.set(value, forKey: Self.notifyPinnedMessagesKey)
            }
            return value
        }
        set {
            NagramSettingsCloudSync.shared.set(newValue, forKey: Self.notifyPinnedMessagesKey)
            Self.notifyPinnedMessagesSharedDefaults?.set(newValue, forKey: Self.notifyPinnedMessagesKey)
        }
    }
    /// 点击隐藏真实地址的链接（文字链接等）时跳过“打开链接？”确认（默认关 = 保持原生确认）。
    /// 带登录信息、会伪装真实主机的链接仍然确认。
    @NagramDefault("nagram.skipOpenLinkConfirmation", false)
    public var skipOpenLinkConfirmation: Bool
    /// 有封禁权限的群里，长按成员头像显示修改权限 / 封禁并删除消息（默认关 = 保持原生菜单）
    @NagramDefault("nagram.memberAdminActionsOnAvatar", false)
    public var memberAdminActionsOnAvatar: Bool
    /// 有封禁权限的群里，长按消息中的 @用户名 / 提及显示修改权限 / 封禁并删除消息（默认关 = 保持原生菜单）
    @NagramDefault("nagram.memberAdminActionsOnUsername", false)
    public var memberAdminActionsOnUsername: Bool
    /// 群资料成员列表的「移除」改为打开管理面板，可同时删除其全部消息、举报（默认关 = 保持原生直接移除）
    @NagramDefault("nagram.memberAdminActionsOnMemberList", false)
    public var memberAdminActionsOnMemberList: Bool
    /// 资料页显示数据中心 DC
    @NagramDefault("nagram.showDC", false)
    public var showDC: Bool
    /// 拖动列表时也以屏幕最高刷新率绘制（默认关：更耗电）。按设备保存，不经 iCloud 同步
    @NagramDefault("nagram.highRefreshRateScrolling", false)
    public var highRefreshRateScrolling: Bool
    /// 控件玻璃高亮（默认开 = 保持原生交互反馈）
    @NagramDefault("nagram.controlHighlightEnabled", true)
    public var controlHighlightEnabled: Bool
    /// Liquid Glass 色调模式（默认跟随系统 = 保持原生 Liquid Glass / 降低透明度行为）
    @NagramDefault("nagram.glassTransparencyMode", NagramGlassTransparencyMode.system.rawValue)
    public var glassTransparencyMode: String
    /// 自定义 Liquid Glass 色调强度百分比（0–100，默认 100 = 当前视觉）
    @NagramDefault("nagram.glassTransparencyPercent", Int32(100))
    public var glassTransparencyPercent: Int32
    /// 忽略为单个对话设置的主题和壁纸，对话与资料页改用全局主题和壁纸（默认关 = 原生）
    @NagramDefault("nagram.ignoreChatThemesAndWallpapers", false)
    public var ignoreChatThemesAndWallpapers: Bool

    // MARK: 波次 3 批 B — UI 中改
    /// 底栏布局完整配置。新逻辑只读写这一份模型。
    public var bottomBarSettings: NagramBottomBarSettings {
        get {
            return NagramBottomBarSettings.load()
        }
        set {
            newValue.save()
        }
    }
    /// 隐藏底部标签栏。兼容旧调用点,实际映射到 bottomBarSettings。
    public var hideTabBar: Bool {
        get {
            return !self.bottomBarSettings.isBottomBarVisible
        }
        set {
            var settings = self.bottomBarSettings
            settings.isBottomBarVisible = !newValue
            self.bottomBarSettings = settings
        }
    }
    /// 隐藏底栏联系人入口。兼容旧调用点,外置联系人不算隐藏。
    public var hideTabBarContacts: Bool {
        get {
            return !self.bottomBarSettings.isVisible(.contacts)
        }
        set {
            var settings = self.bottomBarSettings
            if newValue != settings.hiddenItems.contains(.contacts) {
                settings.toggleHidden(.contacts)
            }
            self.bottomBarSettings = settings
        }
    }
    /// 隐藏底栏消息入口。兼容旧调用点,外置聊天不算隐藏。
    public var hideTabBarChats: Bool {
        get {
            return !self.bottomBarSettings.isVisible(.chats)
        }
        set {
            var settings = self.bottomBarSettings
            if newValue != settings.hiddenItems.contains(.chats) {
                settings.toggleHidden(.chats)
            }
            self.bottomBarSettings = settings
        }
    }
    /// 隐藏底栏设置入口。兼容旧调用点,外置设置不算隐藏。
    public var hideTabBarSettings: Bool {
        get {
            return !self.bottomBarSettings.isVisible(.settings)
        }
        set {
            var settings = self.bottomBarSettings
            if newValue != settings.hiddenItems.contains(.settings) {
                settings.toggleHidden(.settings)
            }
            self.bottomBarSettings = settings
        }
    }
    /// 旧 key 名保留: true 表示隐藏首页顶部搜索。
    public var showTabBarSearch: Bool {
        get {
            return !self.bottomBarSettings.topSearchVisible
        }
        set {
            var settings = self.bottomBarSettings
            settings.topSearchVisible = !newValue
            self.bottomBarSettings = settings
        }
    }
    /// 展示宽底栏（默认关 = 与官方一致的紧凑居中底栏）。兼容旧调用点。
    public var wideTabBar: Bool {
        get {
            return self.bottomBarSettings.buttonWidthFillRatio >= 100
        }
        set {
            var settings = self.bottomBarSettings
            settings.buttonWidthFillRatio = newValue ? 100 : 0
            settings.widthMode = newValue ? .full : .adaptive
            if newValue {
                settings.slotMode = .visibleOnly
                settings.alignment = .leftCenter
            } else {
                settings.slotMode = .preserveHidden
                settings.alignment = .spaceBetween
            }
            self.bottomBarSettings = settings
        }
    }
    /// 贴纸尺寸百分比（50–200，默认 100）
    @NagramDefault("nagram.stickerSize", Int32(100))
    public var stickerSize: Int32
    /// 显示贴纸时间戳（默认开 = 原生行为）
    @NagramDefault("nagram.stickerTimestamp", true)
    public var stickerTimestamp: Bool
    /// 最近贴纸数量上限（默认 20 = Telegram 原生行为）
    @NagramDefault("nagram.recentStickerLimit", Int32(20))
    public var recentStickerLimit: Int32
    /// 上滑视频开启画中画（"up" / "none"）
    @NagramDefault("nagram.videoPIPSwipeDirection", "up")
    public var videoPIPSwipeDirection: String
    /// 视频播放控制放在进度条下方，不在画面中央显示大圆按钮（默认关 = 原生行为）
    @NagramDefault("nagram.videoControlsInFooter", false)
    public var videoControlsInFooter: Bool
    /// 视频快进 / 快退步长（秒，默认 15 = 原生行为）
    @NagramDefault("nagram.videoSeekInterval", Int32(15))
    public var videoSeekInterval: Int32
    /// 对话列表横滑行为（"both" / "switch" / "quick" / "none"）
    @NagramDefault("nagram.chatListSwipeAction", NagramChatListSwipeAction.both.rawValue)
    public var chatListSwipeAction: String
    /// 下拉展示归档后自动进入归档
    @NagramDefault("nagram.openArchiveOnPull", false)
    public var openArchiveOnPull: Bool
    /// 在非“全部会话”分组顶部展示归档入口（默认关 = 保持 Telegram 原生行为）
    @NagramDefault("nagram.showArchiveInFolders", false)
    public var showArchiveInFolders: Bool
    /// 在列表中隐藏收藏夹和归档会话的具体预览（默认关 = 保持 Telegram 原生行为）
    @NagramDefault("nagram.hideSavedAndArchivedMessagesInList", false)
    public var hideSavedAndArchivedMessagesInList: Bool
    /// 列表停在顶部时，新消息会话保持在可见顶部（默认关 = 保持 Telegram 原生行为）
    @NagramDefault("nagram.keepNewChatsVisibleAtTop", false)
    public var keepNewChatsVisibleAtTop: Bool
    /// 禁用 Community 将多个聊天合并为一个列表项（默认关 = 保持 Telegram 原生行为）
    @NagramDefault("nagram.disableCommunityChatGrouping", false)
    public var disableCommunityChatGrouping: Bool
    @NagramDefault("nagram.communityAvatarTapAction", NagramCommunityAvatarTapAction.community.rawValue)
    public var communityAvatarTapAction: String

    public var communityAvatarTapActionValue: NagramCommunityAvatarTapAction {
        return NagramCommunityAvatarTapAction(rawValue: self.communityAvatarTapAction) ?? .community
    }

    /// 对话列表启动分组（"telegram" / "last" / "specific"）
    @NagramDefault("nagram.chatListStartupFolderMode", NagramChatListStartupFolderMode.telegramDefault.rawValue)
    public var chatListStartupFolderMode: String
    /// 首页分组标签紧凑布局
    @NagramDefault("nagram.chatListFolderTabsCompact", false)
    public var chatListFolderTabsCompact: Bool
    /// 首页分组标签放在底栏上方（默认关 = 原生顶部）
    @NagramDefault("nagram.chatListFolderTabsAtBottom", false)
    public var chatListFolderTabsAtBottom: Bool
    /// 在最后一个分组继续左滑回到第一个分组，不再弹出 Premium 分组上限提示（默认关 = 原生）
    @NagramDefault("nagram.chatListFolderSwipeWraps", false)
    public var chatListFolderSwipeWraps: Bool
    /// 隐藏首页右上角的新建对话按钮（默认关 = 原生）
    @NagramDefault("nagram.hideChatListComposeButton", false)
    public var hideChatListComposeButton: Bool
    /// 隐藏首页左上角的编辑按钮（默认关 = 原生）
    @NagramDefault("nagram.hideChatListEditButton", false)
    public var hideChatListEditButton: Bool
    /// 底栏没有设置入口时，隐藏首页顶部补上的设置按钮（默认关）
    @NagramDefault("nagram.hideChatListSettingsButton", false)
    public var hideChatListSettingsButton: Bool
    /// 隐藏首页顶部的代理按钮（默认关 = 原生）
    @NagramDefault("nagram.hideChatListProxyButton", false)
    public var hideChatListProxyButton: Bool
    /// 自定义首页标题；留空 = 原生「聊天」。
    @NagramDefault("nagram.chatListTitle", "")
    public var chatListTitle: String
    @NagramDefault("nagram.hideFolderUnreadCount", false)
    public var hideFolderUnreadCount: Bool
    /// 隐藏首页的“全部会话”分组（至少存在一个自定义分组时生效）
    @NagramDefault("nagram.hideAllChatsFolder", false)
    public var hideAllChatsFolder: Bool
    /// 「全部聊天」置顶满额时改为本机置顶（默认关 = 原生 Premium 上限提示）
    @NagramDefault("nagram.localPinnedChatsEnabled", false)
    public var localPinnedChatsEnabled: Bool
    /// 分享面板显示聊天文件夹标签
    @NagramDefault(NagramShareFolderPreference.key, true)
    public var showFoldersInShareSheet: Bool
    @NagramDefault("nagram.chatToolsEnabled", false)
    public var chatToolsEnabled: Bool
    @NagramDefault("nagram.chooseFolderAfterJoining", false)
    public var chooseFolderAfterJoining: Bool
    /// 首页分组标签显示方式（"text" / "icon" / "both"）
    @NagramDefault("nagram.chatListFolderTabDisplayMode", NagramChatListFolderTabDisplayMode.text.rawValue)
    public var chatListFolderTabDisplayMode: String
    /// 对话列表消息预览样式（"three" / "two"）
    @NagramDefault(NagramSettings.chatListMessagePreviewStyleKey, NagramChatListMessagePreviewStyle.three.rawValue)
    public var chatListMessagePreviewStyle: String
    public var chatListRowSize: NagramChatListRowSize {
        get {
            let defaults = NagramDemoMode.userDefaults
            if let value = defaults.string(forKey: Self.chatListRowSizeKey), let size = NagramChatListRowSize(rawValue: value) {
                return size
            }
            return defaults.bool(forKey: Self.legacyChatListCompactKey) ? .compact : .standard
        }
        set {
            NagramSettingsCloudSync.shared.set(newValue.rawValue, forKey: Self.chatListRowSizeKey)
        }
    }
    /// 最近会话快捷入口
    @NagramDefault("nagram.recentChatsEnabled", false)
    public var recentChatsEnabled: Bool
    /// 点击消息行打开上下文菜单（默认关 = 保持原生长按）
    @NagramDefault("nagram.tapMessageRowToOpenContextMenu", false)
    public var tapMessageRowToOpenContextMenu: Bool
    /// 双击消息动作（默认发送回应 = 保持 iOS 原生行为）
    @NagramDefault("nagram.messageDoubleTapAction", NagramMessageDoubleTapAction.sendReaction.rawValue)
    public var messageDoubleTapAction: String
    /// 无编辑权限消息的双击动作（默认跟随统一动作）
    @NagramDefault("nagram.messageDoubleTapActionWithoutEditPermission", NagramSettings.messageDoubleTapSameAsUnified)
    public var messageDoubleTapActionWithoutEditPermission: String
    /// 资料页显示用户数字 ID（默认关 = 保持原生）
    @NagramDefault("nagram.showProfileId", false)
    public var showProfileId: Bool

    /// 资料页显示联系人原始昵称（默认关 = 保持原生）
    @NagramDefault("nagram.showContactOriginalName", false)
    public var showContactOriginalName: Bool
    /// 有用户名时自动通过 t.me 查询原始昵称（默认关）
    @NagramDefault("nagram.autoFetchContactOriginalName", false)
    public var autoFetchContactOriginalName: Bool
    /// 允许通过 Bot 查询原始昵称（默认关）
    @NagramDefault("nagram.allowBotContactOriginalName", false)
    public var allowBotContactOriginalName: Bool
    /// 原始昵称查询 Bot 用户名
    @NagramDefault("nagram.contactOriginalNameBot", "MissRose_bot")
    public var contactOriginalNameBot: String
    /// Bot 查询后自动删除临时消息（默认开）
    @NagramDefault("nagram.deleteBotContactOriginalNameMessages", true)
    public var deleteBotContactOriginalNameMessages: Bool
    /// 本机已确认过首次 Bot 查询提示（不同步）
    @NagramDefault("nagram.contactOriginalNameBotConfirmed", false)
    public var contactOriginalNameBotConfirmed: Bool

    // MARK: 波次 3 批 C — 底层加速
    /// 上传加速
    @NagramDefault("nagram.uploadSpeedBoost", false)
    public var uploadSpeedBoost: Bool
    /// 下载加速档位（"none" / "medium" / "maximum"）
    @NagramDefault("nagram.downloadSpeedBoost", "none")
    public var downloadSpeedBoost: String

    // MARK: NAGRAM — 翻译 provider 设置
    /// 翻译 provider（Telegram MTProto 或 Nagram 外部 provider）。
    @NagramDefault("nagram.translationProvider", NagramTranslationProvider.telegram.rawValue)
    public var translationProvider: String
    /// LLM API wire format (OpenAI-compatible Chat Completions or Anthropic Messages).
    @NagramDefault("nagram.translationLLMAPIFormat", NagramTranslationLLMAPIFormat.openai.rawValue)
    public var translationLLMAPIFormat: String
    /// Optional LLM API base URL; empty uses the selected format default.
    @NagramDefault("nagram.translationLLMBaseURL", "")
    public var translationLLMBaseURL: String
    /// Optional LLM translation endpoint path/full URL; empty uses the selected format default.
    @NagramDefault("nagram.translationLLMEndpoint", "")
    public var translationLLMEndpoint: String
    /// LLM API key is intentionally stored in Keychain and excluded from iCloud sync.
    public var translationLLMAPIKey: String {
        get {
            return NagramTranslationLLMKeychain.apiKey
        }
        set {
            NagramTranslationLLMKeychain.apiKey = newValue
        }
    }
    /// OpenAI-compatible model name for LLM translation.
    @NagramDefault("nagram.translationLLMModel", "")
    public var translationLLMModel: String
    /// Optional user prompt template. Empty uses `defaultTranslationLLMPrompt`.
    @NagramDefault("nagram.translationLLMPrompt", "")
    public var translationLLMPrompt: String
    /// Include recent messages when translating chat messages with an LLM.
    @NagramDefault("nagram.translationLLMUseContext", false)
    public var translationLLMUseContext: Bool
    /// Keep bold, links and other formatting when translating with an external provider.
    @NagramDefault("nagram.translationKeepFormatting", true)
    public var translationKeepFormatting: Bool
    /// OpenAI-compatible LLM temperature in tenths (0...20).
    @NagramDefault("nagram.translationLLMTemperatureTenths", 7)
    public var translationLLMTemperatureTenths: Int32
    /// 发送前翻译:长按发送按钮菜单显示「翻译」项,译文回填输入框(NAG-75)。
    /// 消息旁显示翻译按钮：点一下在气泡里显示译文，再点回到原文（只在本地显示）
    @NagramDefault("nagram.messageTranslateButton", false)
    public var messageTranslateButton: Bool
    @NagramDefault("nagram.translateBeforeSend", false)
    public var translateBeforeSend: Bool
    /// 发送前翻译的目标语言代码(popularTranslationLanguages 短列表)。
    @NagramDefault("nagram.translateBeforeSendTargetLang", "en")
    public var translateBeforeSendTargetLang: String

    // MARK: NAGRAM — Custom speech-to-text provider.
    @NagramDefault("nagram.sttProvider", "default")
    public var sttProvider: String
    @NagramDefault("nagram.sttBaseURL", "")
    public var sttBaseURL: String
    @NagramDefault("nagram.sttEndpoint", "")
    public var sttEndpoint: String
    @NagramDefault("nagram.sttModel", "")
    public var sttModel: String
    @NagramDefault("nagram.sttLanguage", "")
    public var sttLanguage: String
    @NagramDefault("nagram.sttPrompt", "")
    public var sttPrompt: String
    /// 本机识别（系统）的语言：auto = 系统首选语言，app = 应用界面语言，其余为 Apple 语音识别的 locale 标识。
    @NagramDefault("nagram.sttSystemLanguage", "auto")
    public var sttSystemLanguage: String
    public static let sttSystemLanguageOptions = ["auto", "app", "zh-CN", "zh-TW", "zh-HK", "en-US", "ja-JP", "ko-KR"]

    public static let sttSettingsDidChangeNotification = Notification.Name("NagramSTTSettingsDidChange")

    public var sttAPIKey: String {
        return (try? NagramSTTKeychain.read()) ?? ""
    }

    public func setSTTAPIKey(_ value: String) throws {
        try NagramSTTKeychain.write(value.trimmingCharacters(in: .whitespacesAndNewlines))
        NotificationCenter.default.post(name: Self.sttSettingsDidChangeNotification, object: nil)
    }

    // MARK: 波次 3 批 D — 需新逻辑
    /// 回车键发送消息
    @NagramDefault("nagram.sendWithReturnKey", false)
    public var sendWithReturnKey: Bool
    /// 按近期活跃排序提及
    @NagramDefault("nagram.sortMentionsByRecentActivity", false)
    public var sortMentionsByRecentActivity: Bool
    /// 旧版文字样式工具栏开关，仅用于迁移到 textStyleToolbarMode（见 NagramTextStyleToolbarMode.swift）
    @NagramDefault("nagram.showTextStyleToolbar", true)
    public var showTextStyleToolbar: Bool
    /// 发送时自动插入中英文空格
    @NagramDefault("nagram.enablePanguOnSending", false)
    public var enablePanguOnSending: Bool
    /// 编辑时自动插入中英文空格
    @NagramDefault("nagram.enablePanguOnEditing", false)
    public var enablePanguOnEditing: Bool
    /// 接收展示时自动插入中英文空格
    @NagramDefault("nagram.enablePanguOnReceiving", false)
    public var enablePanguOnReceiving: Bool
    /// 更宽的频道帖子
    @NagramDefault("nagram.wideChannelPosts", false)
    public var wideChannelPosts: Bool
    /// 隐藏动态（Stories）
    @NagramDefault("nagram.hideStories", false)
    public var hideStories: Bool

    @NagramDefault("nagram.hideTopStories", false)
    public var hideTopStories: Bool
    @NagramDefault("nagram.disableStoryCameraSwipe", false)
    public var disableStoryCameraSwipe: Bool
    @NagramDefault("nagram.disableChatAvatarStories", false)
    public var disableChatAvatarStories: Bool

    public var disableStoryCameraSwipeEffective: Bool {
        return self.hideStories || self.disableStoryCameraSwipe
    }

    public var disableChatAvatarStoriesEffective: Bool {
        return self.hideStories || self.disableChatAvatarStories
    }

    @NagramDefault(NagramSettings.showAppBadgeKey, true)
    public var showAppBadge: Bool

    /// 隐藏标签栏和设置列表中的通知、联系人权限警告角标
    @NagramDefault("nagram.hideTabBarPermissionWarnings", false)
    public var hideTabBarPermissionWarnings: Bool
    /// 隐藏联系人页「已限制访问通讯录」提示条（默认关 = 保持原生）
    @NagramDefault("nagram.hideContactsLimitedAccessBanner", false)
    public var hideContactsLimitedAccessBanner: Bool
    /// 资料页显示注册日期（默认关 = 保持原生）
    @NagramDefault("nagram.showRegDate", false)
    public var showRegDate: Bool
    /// 用户资料页显示「共同群发言」入口（默认关 = 原生资料页）
    @NagramDefault("nagram.showCommonGroupMessages", false)
    public var showCommonGroupMessages: Bool
    /// 群组资料页直接展示的设置项；默认不展示，用户需逐项启用。
    @NagramDefault("nagram.groupProfileSettingItems", "")
    private var groupProfileSettingItems: String
    /// 系统设置页隐藏的条目；默认为空 = 原生设置页。
    @NagramDefault("nagram.hiddenSettingsPageItems", "")
    public var hiddenSettingsPageItemsValue: String
    /// 设置/资料页隐藏手机号（默认关 = 保持原生）
    @NagramDefault("nagram.hidePhoneInSettings", false)
    public var hidePhoneInSettings: Bool

    @NagramDefault("nagram.privateNewContactDefaults", false)
    public var privateNewContactDefaults: Bool

    @NagramDefault("nagram.mediaMetadataEnabled", true)
    public var mediaMetadataEnabled: Bool

    @NagramDefault("nagram.fixLinkPreviews", false)
    public var fixLinkPreviews: Bool

    /// 注册 Telegram 链接（tg:// / telegram://）。iOS 无法在运行时取消 scheme 注册，
    /// 关闭后链接仍会先打开 Nagram，再转交给官方 Telegram；未安装官方 Telegram 时由 Nagram 自己处理。
    @NagramDefault("nagram.registerTelegramLinks", true)
    public var registerTelegramLinks: Bool

    @NagramDefault("nagram.autoInlineBotEnabled", false)
    public var autoInlineBotEnabled: Bool

    public func isGroupProfileSettingItemVisible(_ item: NagramGroupProfileSettingItem) -> Bool {
        return self.visibleGroupProfileSettingItems.contains(item)
    }

    public func setGroupProfileSettingItemVisible(_ item: NagramGroupProfileSettingItem, visible: Bool) {
        var items = self.visibleGroupProfileSettingItems
        if visible {
            items.insert(item)
        } else {
            items.remove(item)
        }
        self.groupProfileSettingItems = NagramGroupProfileSettingItem.allCases
            .filter { items.contains($0) }
            .map(\.rawValue)
            .joined(separator: ",")
    }

    public var hiddenSettingsPageItems: Set<NagramSettingsPageItem> {
        return NagramSettings.settingsPageItems(from: self.hiddenSettingsPageItemsValue)
    }

    public func setSettingsPageItemHidden(_ item: NagramSettingsPageItem, hidden: Bool) {
        var items = self.hiddenSettingsPageItems
        if hidden {
            items.insert(item)
        } else {
            items.remove(item)
        }
        self.hiddenSettingsPageItemsValue = NagramSettingsPageItem.allCases
            .filter { items.contains($0) }
            .map(\.rawValue)
            .joined(separator: ",")
    }

    public static func settingsPageItems(from value: String) -> Set<NagramSettingsPageItem> {
        return Set(value.split(separator: ",").compactMap {
            NagramSettingsPageItem(rawValue: String($0))
        })
    }

    public var visibleGroupProfileSettingItems: Set<NagramGroupProfileSettingItem> {
        return Set(self.groupProfileSettingItems.split(separator: ",").compactMap {
            NagramGroupProfileSettingItem(rawValue: String($0))
        })
    }

}

private func nagramTranslationLLMURL(baseURLString: String, endpoint: String, defaultBaseURL: String, defaultEndpoint: String) -> URL? {
    let trimmedEndpoint = endpoint.trimmingCharacters(in: .whitespacesAndNewlines)
    if let url = URL(string: trimmedEndpoint), let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" {
        return url
    }

    let baseString = baseURLString.isEmpty ? defaultBaseURL : baseURLString
    guard var components = URLComponents(string: baseString), let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
        return nil
    }

    var basePath = components.percentEncodedPath
    while basePath.hasSuffix("/") {
        basePath.removeLast()
    }

    var endpointPath = trimmedEndpoint.isEmpty ? defaultEndpoint : trimmedEndpoint
    if !endpointPath.hasPrefix("/") {
        endpointPath = "/\(endpointPath)"
    }
    if basePath.hasSuffix("/v1"), endpointPath.hasPrefix("/v1/") {
        endpointPath = String(endpointPath.dropFirst(3))
    }

    // The endpoint is typed by the user, and the percentEncodedPath setter traps on anything that
    // is not a valid encoded path (a space, a "?query", non-ASCII). Take the path from a parse
    // instead: its getter only ever returns a valid one.
    guard let endpointComponents = URLComponents(string: endpointPath), endpointComponents.host == nil else {
        return nil
    }
    components.percentEncodedPath = basePath + endpointComponents.percentEncodedPath
    components.percentEncodedQuery = endpointComponents.percentEncodedQuery
    components.fragment = nil
    return components.url
}

public extension NagramSettings {
    static let defaultTranslationLLMPrompt = "Translate to @toLang:\n\n@text"

    /// 有效的快进步长；存储值不在可选列表中时按原生的 15 秒处理。
    var videoSeekIntervalValue: Int32 {
        let value = self.videoSeekInterval
        return NagramSettings.videoSeekIntervalOptions.contains(value) ? value : 15
    }

    var recentStickerLimitValue: Int {
        guard NagramSettings.recentStickerLimitOptions.contains(self.recentStickerLimit) else {
            self.recentStickerLimit = 20
            return 20
        }
        return Int(self.recentStickerLimit)
    }

    var chatListSwipeActionMode: NagramChatListSwipeAction {
        return NagramChatListSwipeAction(rawValue: self.chatListSwipeAction) ?? .both
    }

    var chatListStartupFolderModeValue: NagramChatListStartupFolderMode {
        return NagramChatListStartupFolderMode(rawValue: self.chatListStartupFolderMode) ?? .telegramDefault
    }

    var chatListFolderTabDisplayModeValue: NagramChatListFolderTabDisplayMode {
        return NagramChatListFolderTabDisplayMode(rawValue: self.chatListFolderTabDisplayMode) ?? .text
    }

    var chatListMessagePreviewStyleMode: NagramChatListMessagePreviewStyle {
        let size = self.chatListRowSize
        guard size.allowsThreeLinePreview else {
            return .two
        }
        let defaults = NagramDemoMode.userDefaults
        let storedValue = defaults.string(forKey: Self.chatListMessagePreviewStyleKey) ?? defaults.string(forKey: "nagram.chatListLines")
        if let storedValue, let style = NagramChatListMessagePreviewStyle(rawValue: storedValue) {
            return style
        }
        return size == .standard ? .three : .two
    }

    var glassTransparencyModeValue: NagramGlassTransparencyMode {
        return NagramGlassTransparencyMode(rawValue: self.glassTransparencyMode) ?? .system
    }

    var roundVideoCameraValue: NagramRoundVideoCamera {
        return NagramRoundVideoCamera(rawValue: self.roundVideoCamera) ?? .front
    }

    var glassTransparencyPercentValue: Int32 {
        return max(0, min(100, self.glassTransparencyPercent))
    }

    var glassTransparencyFactor: Double {
        guard self.glassTransparencyModeValue == .custom else {
            return 1.0
        }
        return Double(self.glassTransparencyPercentValue) / 100.0
    }

    var glassTransparencyFollowsSystem: Bool {
        return self.glassTransparencyModeValue != .custom
    }

    var messageDoubleTapActionValue: NagramMessageDoubleTapAction {
        guard let value = NagramMessageDoubleTapAction(rawValue: self.messageDoubleTapAction) else {
            self.messageDoubleTapAction = NagramMessageDoubleTapAction.sendReaction.rawValue
            return .sendReaction
        }
        return value
    }

    var messageDoubleTapActionWithoutEditPermissionValue: String {
        let value = self.messageDoubleTapActionWithoutEditPermission
        if value == NagramSettings.messageDoubleTapSameAsUnified {
            return value
        }
        guard let action = NagramMessageDoubleTapAction(rawValue: value), action != .edit else {
            self.messageDoubleTapActionWithoutEditPermission = NagramSettings.messageDoubleTapSameAsUnified
            return NagramSettings.messageDoubleTapSameAsUnified
        }
        return action.rawValue
    }

    func resolvedMessageDoubleTapAction(canEditMessage: Bool) -> NagramMessageDoubleTapAction {
        if !canEditMessage, let action = NagramMessageDoubleTapAction(rawValue: self.messageDoubleTapActionWithoutEditPermissionValue) {
            return action
        }
        return self.messageDoubleTapActionValue
    }

    var chineseScriptModeValue: NagramChineseScriptMode {
        return NagramChineseScriptMode(rawValue: self.chineseScriptMode) ?? .off
    }

    var translationProviderValue: NagramTranslationProvider {
        guard let value = NagramTranslationProvider(rawValue: self.translationProvider) else {
            self.translationProvider = NagramTranslationProvider.telegram.rawValue
            return .telegram
        }
        return value
    }

    var translationLLMAPIFormatValue: NagramTranslationLLMAPIFormat {
        guard let value = NagramTranslationLLMAPIFormat(rawValue: self.translationLLMAPIFormat) else {
            self.translationLLMAPIFormat = NagramTranslationLLMAPIFormat.openai.rawValue
            return .openai
        }
        return value
    }

    var translationLLMBaseURLValue: String {
        return self.translationLLMBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var translationLLMEndpointValue: String {
        return self.translationLLMEndpoint.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var translationLLMAPIKeyValue: String {
        return self.translationLLMAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var translationLLMModelValue: String {
        return self.translationLLMModel.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var translationLLMPromptValue: String {
        return self.translationLLMPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? Self.defaultTranslationLLMPrompt : self.translationLLMPrompt
    }

    var translationLLMTemperatureTenthsValue: Int32 {
        return max(0, min(20, self.translationLLMTemperatureTenths))
    }

    var translationLLMTemperatureValue: Double {
        return Double(self.translationLLMTemperatureTenthsValue) / 10.0
    }

    func translationLLMTranslationURL() -> URL? {
        let format = self.translationLLMAPIFormatValue
        return nagramTranslationLLMURL(baseURLString: self.translationLLMBaseURLValue, endpoint: self.translationLLMEndpointValue, defaultBaseURL: format.defaultBaseURL, defaultEndpoint: format.defaultTranslationEndpoint)
    }

    func translationLLMModelsURL() -> URL? {
        let format = self.translationLLMAPIFormatValue
        return nagramTranslationLLMURL(baseURLString: self.translationLLMBaseURLValue, endpoint: format.defaultModelsEndpoint, defaultBaseURL: format.defaultBaseURL, defaultEndpoint: format.defaultModelsEndpoint)
    }

    func chatListStartupSpecificFolderId(accountPeerId: Int64) -> Int32? {
        return self.chatListStartupFolderId(forKey: self.chatListStartupSpecificFolderKey(accountPeerId: accountPeerId))
    }

    func setChatListStartupSpecificFolderId(_ folderId: Int32?, accountPeerId: Int64) {
        self.setChatListStartupFolderId(folderId, forKey: self.chatListStartupSpecificFolderKey(accountPeerId: accountPeerId))
    }

    func chatListStartupLastFolderId(accountPeerId: Int64) -> Int32? {
        return self.chatListStartupFolderId(forKey: self.chatListStartupLastFolderKey(accountPeerId: accountPeerId))
    }

    func setChatListStartupLastFolderId(_ folderId: Int32?, accountPeerId: Int64) {
        self.setChatListStartupFolderId(folderId, forKey: self.chatListStartupLastFolderKey(accountPeerId: accountPeerId))
    }

    var stickerSizeCoefficient: Float {
        let clampedSize = max(Int32(50), min(Int32(200), self.stickerSize))
        return Float(clampedSize) / 100.0
    }

    /// 下载分片大小：按加速档位放大（接入 TelegramCore FetchV2）。仿 SG getSGDownloadPartSize。
    func downloadPartSize(default defaultValue: Int64, fileSize: Int64?) -> Int64 {
        let smallFileThreshold: Int64 = 1 * 1024 * 1024
        guard let fileSize, fileSize > smallFileThreshold else {
            return defaultValue
        }
        switch downloadSpeedBoost {
        case "medium":
            return max(defaultValue, 256 * 1024)
        case "maximum":
            return max(defaultValue, 512 * 1024)
        default:
            return defaultValue
        }
    }

    /// 下载最大并发分片数（MtProtoKit 路径）：按加速档位放大。
    func maxPendingDownloadParts(default defaultValue: Int) -> Int {
        switch downloadSpeedBoost {
        case "medium": return max(defaultValue, 10)
        case "maximum": return max(defaultValue, 16)
        default: return defaultValue
        }
    }

    /// Rust 引擎初始自适应窗口：缩短冷启动爬坡。
    func fastDownloadInitialWindow(default defaultValue: Int) -> Int {
        switch downloadSpeedBoost {
        case "medium": return max(defaultValue, 12)
        case "maximum": return max(defaultValue, 24)
        default: return defaultValue
        }
    }

    /// Rust 引擎主 DC 单文件最大并发分片上限。
    func fastDownloadMasterPendingParts(default defaultValue: Int) -> Int {
        switch downloadSpeedBoost {
        case "medium": return max(defaultValue, 20)
        case "maximum": return max(defaultValue, 24)
        default: return defaultValue
        }
    }

    /// 主 DC 下载连接池上限（单连接请求数, 每 DC 连接数）。
    func mainDownloadPoolLimits(default defaultLimits: (requestsPerWorker: Int, workersPerTarget: Int)) -> (requestsPerWorker: Int, workersPerTarget: Int) {
        switch downloadSpeedBoost {
        case "medium":
            return (max(defaultLimits.requestsPerWorker, 3), max(defaultLimits.workersPerTarget, 6))
        case "maximum":
            return (max(defaultLimits.requestsPerWorker, 3), max(defaultLimits.workersPerTarget, 8))
        default:
            return defaultLimits
        }
    }
}

private extension NagramSettings {
    func chatListStartupSpecificFolderKey(accountPeerId: Int64) -> String {
        return "nagram.chatListStartupSpecificFolder.\(accountPeerId)"
    }

    func chatListStartupLastFolderKey(accountPeerId: Int64) -> String {
        return "nagram.chatListStartupLastFolder.\(accountPeerId)"
    }

    func chatListStartupFolderId(forKey key: String) -> Int32? {
        guard NagramDemoMode.userDefaults.object(forKey: key) != nil else {
            return nil
        }
        return Int32(NagramDemoMode.userDefaults.integer(forKey: key))
    }

    func setChatListStartupFolderId(_ folderId: Int32?, forKey key: String) {
        guard let folderId else {
            NagramSettingsCloudSync.shared.removeObject(forKey: key)
            return
        }
        NagramSettingsCloudSync.shared.set(Int(folderId), forKey: key)
    }
}
