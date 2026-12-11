import Foundation
import NagramSettings
import SwiftSignalKit
import UIKit

// MARK: NAGRAM — 增强开关的响应式桥接。
// 用 UserDefaults.didChangeNotification 把开关变化转成 Signal，供需即时刷新的功能（如 hideStories）订阅。
// 独立模块：依赖 SwiftSignalKit，不污染纯 Foundation 的 NagramSettings 数据层。
public func nagramBoolSignal(_ key: String, defaultValue: Bool) -> Signal<Bool, NoError> {
    let initial = Signal<Bool, NoError>.single(NagramDemoMode.userDefaults.object(forKey: key) as? Bool ?? defaultValue)
    let changes = Signal<Bool, NoError> { subscriber in
        let observer = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: NagramDemoMode.userDefaults,
            queue: nil
        ) { _ in
            subscriber.putNext(NagramDemoMode.userDefaults.object(forKey: key) as? Bool ?? defaultValue)
        }
        return ActionDisposable {
            NotificationCenter.default.removeObserver(observer)
        }
    }
    return (initial |> then(changes)) |> distinctUntilChanged
}

public func nagramShowFoldersInShareSheetSignal() -> Signal<Bool, NoError> {
    guard NagramShareFolderPreference.isShareExtension else {
        return nagramBoolSignal(NagramShareFolderPreference.key, defaultValue: true)
    }
    return Signal { subscriber in
        return ActionDisposable(action: NagramShareFolderPreference.observeInShareExtension { subscriber.putNext($0) })
    } |> distinctUntilChanged
}

public func nagramShowAppBadgeSignal() -> Signal<Bool, NoError> {
    return nagramObservedSetting { NagramSettings.shared.showAppBadge }
}

public func nagramStringSignal(_ key: String, defaultValue: String) -> Signal<String, NoError> {
    let initial = Signal<String, NoError>.single(NagramDemoMode.userDefaults.string(forKey: key) ?? defaultValue)
    let changes = Signal<String, NoError> { subscriber in
        let observer = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: NagramDemoMode.userDefaults,
            queue: nil
        ) { _ in
            subscriber.putNext(NagramDemoMode.userDefaults.string(forKey: key) ?? defaultValue)
        }
        return ActionDisposable {
            NotificationCenter.default.removeObserver(observer)
        }
    }
    return (initial |> then(changes)) |> distinctUntilChanged
}

public struct NagramChatListRowLayout: Equatable {
    public let size: NagramChatListRowSize
    public let previewStyle: NagramChatListMessagePreviewStyle

    public init() {
        let settings = NagramSettings.shared
        self.size = settings.chatListRowSize
        self.previewStyle = settings.chatListMessagePreviewStyleMode
    }
}

public func nagramChatListRowLayoutSignal() -> Signal<NagramChatListRowLayout, NoError> {
    return nagramObservedSetting { NagramChatListRowLayout() }
}

public func nagramChatSwipeLayoutSignal() -> Signal<NagramChatSwipeLayout, NoError> {
    return nagramObservedSetting { NagramSettings.shared.chatSwipeLayout }
}

public func nagramAutoShowMaskedContentSignal() -> Signal<Bool, NoError> {
    return nagramBoolSignal(NagramSettings.autoShowMaskedContentKey, defaultValue: false)
}

public func nagramMaskSensitiveMediaSignal() -> Signal<Bool, NoError> {
    return nagramObservedSetting { NagramSettings.shared.maskSensitiveMedia }
}

public func nagramSensitiveMediaBackendSignal() -> Signal<NagramSensitiveMediaBackend, NoError> {
    return nagramObservedSetting { NagramSettings.shared.sensitiveMediaBackend }
}

public func nagramSensitiveMediaScopesSignal() -> Signal<Set<NagramSensitiveMediaScope>, NoError> {
    return nagramObservedSetting { NagramSettings.shared.sensitiveMediaScopes }
}

public func nagramSensitiveMediaContentTypesSignal() -> Signal<Set<NagramSensitiveMediaContentType>, NoError> {
    return nagramObservedSetting { NagramSettings.shared.sensitiveMediaContentTypes }
}

private func nagramObservedSetting<T: Equatable>(_ read: @escaping () -> T) -> Signal<T, NoError> {
    return Signal { subscriber in
        let observer = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: NagramDemoMode.userDefaults, queue: nil) { _ in
            // UserDefaults can notify inside its setter. Read the values after the write finishes.
            DispatchQueue.main.async { subscriber.putNext(read()) }
        }
        subscriber.putNext(read())
        return ActionDisposable { NotificationCenter.default.removeObserver(observer) }
    }
    |> distinctUntilChanged
}

public func nagramChineseScriptModeSignal() -> Signal<NagramChineseScriptMode, NoError> {
    return nagramStringSignal(NagramSettings.chineseScriptModeKey, defaultValue: NagramChineseScriptMode.off.rawValue)
    |> map { NagramChineseScriptMode(rawValue: $0) ?? .off }
    |> distinctUntilChanged
}

private func nagramPeerRemarkChanges<T: Equatable>(accountPeerId: Int64, read: @escaping () -> T) -> Signal<T, NoError> {
    return Signal { subscriber in
        let observer = NotificationCenter.default.addObserver(forName: .nagramPeerRemarksDidChange, object: nil, queue: .main) { notification in
            if notification.userInfo?["accountPeerId"] as? Int64 == accountPeerId {
                subscriber.putNext(read())
            }
        }
        subscriber.putNext(read())
        return ActionDisposable { NotificationCenter.default.removeObserver(observer) }
    }
    |> distinctUntilChanged
}

public func nagramPeerRemarksSignal(accountPeerId: Int64) -> Signal<[Int64: String], NoError> {
    return nagramPeerRemarkChanges(accountPeerId: accountPeerId) {
        NagramSettings.shared.peerRemarks(accountPeerId: accountPeerId)
    }
}

public func nagramPeerRemarkSignal(accountPeerId: Int64, peerId: Int64) -> Signal<String?, NoError> {
    return nagramPeerRemarkChanges(accountPeerId: accountPeerId) {
        NagramSettings.shared.peerRemark(accountPeerId: accountPeerId, peerId: peerId)
    }
}

/// The profile reads its row settings on layout. Only redraw when a preference relevant to this peer changes.
public func nagramProfileRowSettingsChanges(accountPeerId: Int64, peerId: Int64, threadId: Int64?) -> Signal<Void, NoError> {
    func values() -> (flags: [Bool], chatRowLayout: NagramChatListRowLayout) {
        let settings = NagramSettings.shared
        let flags = [settings.hidePhoneInSettings, settings.groupDescriptionExternalLinks, settings.showProfileId, settings.showDC, settings.showRegDate, settings.showCommonGroupMessages, settings.showContactOriginalName, settings.autoFetchContactOriginalName, settings.allowBotContactOriginalName, settings.isRegexFilteringEnabled(peerId: peerId), settings.isAutoTranslateEnabled(accountPeerId: accountPeerId, peerId: peerId, threadId: threadId)]
        return (flags, NagramChatListRowLayout())
    }
    return Signal { subscriber in
        var previous = values()
        let changed: (Notification) -> Void = { _ in
            Queue.mainQueue().async {
                let current = values()
                if previous != current {
                    previous = current
                    subscriber.putNext(())
                }
            }
        }
        let originalNameChanged: (Notification) -> Void = { note in
            if let changedUserId = note.userInfo?["userId"] as? Int64, changedUserId != peerId {
                return
            }
            Queue.mainQueue().async {
                subscriber.putNext(())
            }
        }
        let defaults = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: NagramDemoMode.userDefaults, queue: nil, using: changed)
        let regex = NotificationCenter.default.addObserver(forName: Notification.Name("NagramRegexFiltersDidChange"), object: nil, queue: nil, using: changed)
        let originalName = NotificationCenter.default.addObserver(forName: Notification.Name("NagramContactOriginalNameDidChange"), object: nil, queue: nil, using: originalNameChanged)
        return ActionDisposable {
            NotificationCenter.default.removeObserver(defaults)
            NotificationCenter.default.removeObserver(regex)
            NotificationCenter.default.removeObserver(originalName)
        }
    }
}

public func nagramProfilePaneSettingsSignal() -> Signal<[NagramProfilePaneScope: NagramProfilePaneSettings], NoError> {
    func settings() -> [NagramProfilePaneScope: NagramProfilePaneSettings] {
        return Dictionary(uniqueKeysWithValues: NagramProfilePaneScope.allCases.map { ($0, NagramSettings.shared.profilePaneSettings(for: $0)) })
    }
    return Signal { subscriber in
        let observer = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: NagramDemoMode.userDefaults, queue: .main) { _ in
            subscriber.putNext(settings())
        }
        subscriber.putNext(settings())
        return ActionDisposable { NotificationCenter.default.removeObserver(observer) }
    }
    |> distinctUntilChanged
}

public func nagramSTTSettingsSignal() -> Signal<Int32, NoError> {
    return Signal { subscriber in
        let version = Atomic<Int32>(value: 0)
        subscriber.putNext(0)
        let changed: (Notification) -> Void = { _ in
            subscriber.putNext(version.modify { $0 &+ 1 })
        }
        let defaultsObserver = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: NagramDemoMode.userDefaults, queue: nil, using: changed)
        let keyObserver = NotificationCenter.default.addObserver(forName: NagramSettings.sttSettingsDidChangeNotification, object: nil, queue: nil, using: changed)
        return ActionDisposable {
            NotificationCenter.default.removeObserver(defaultsObserver)
            NotificationCenter.default.removeObserver(keyObserver)
        }
    }
}

public func nagramRecentStickerLimitSignal() -> Signal<Int, NoError> {
    let initial = Signal<Int, NoError>.single(NagramSettings.shared.recentStickerLimitValue)
    let changes = Signal<Int, NoError> { subscriber in
        let observer = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: NagramDemoMode.userDefaults,
            queue: nil
        ) { _ in
            subscriber.putNext(NagramSettings.shared.recentStickerLimitValue)
        }
        return ActionDisposable {
            NotificationCenter.default.removeObserver(observer)
        }
    }
    return (initial |> then(changes)) |> distinctUntilChanged
}

/// `inheritedPeerId` is the channel a comments thread belongs to: the thread follows that channel's switch in addition to its own (#I0032).
public func nagramAutoTranslateSignal(accountPeerId: Int64, peerId: Int64, threadId: Int64?, inheritedPeerId: Int64? = nil) -> Signal<Bool, NoError> {
    let own = nagramBoolSignal(NagramSettings.autoTranslateKey(accountPeerId: accountPeerId, peerId: peerId, threadId: threadId), defaultValue: false)
    guard let inheritedPeerId else {
        return own
    }
    let inherited = nagramBoolSignal(NagramSettings.autoTranslateKey(accountPeerId: accountPeerId, peerId: inheritedPeerId, threadId: nil), defaultValue: false)
    return combineLatest(own, inherited)
    |> map { own, inherited -> Bool in
        return own || inherited
    }
    |> distinctUntilChanged
}

public func nagramBottomBarSettingsSignal() -> Signal<NagramBottomBarSettings, NoError> {
    let initial = Signal<NagramBottomBarSettings, NoError>.single(NagramSettings.shared.bottomBarSettings)
    let changes = Signal<NagramBottomBarSettings, NoError> { subscriber in
        let observer = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: NagramDemoMode.userDefaults,
            queue: nil
        ) { _ in
            subscriber.putNext(NagramSettings.shared.bottomBarSettings)
        }
        return ActionDisposable {
            NotificationCenter.default.removeObserver(observer)
        }
    }
    return (initial |> then(changes)) |> distinctUntilChanged
}

public func nagramGlassTransparencySignal() -> Signal<Int32, NoError> {
    let initial = Signal<Int32, NoError>.single(0)
    let changes = Signal<Int32, NoError> { subscriber in
        var version: Int32 = 0
        var glassTransparencyMode = NagramSettings.shared.glassTransparencyMode
        var glassTransparencyPercent = NagramSettings.shared.glassTransparencyPercent
        var controlHighlightEnabled = NagramSettings.shared.controlHighlightEnabled
        let defaultsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: NagramDemoMode.userDefaults,
            queue: .main
        ) { _ in
            let updatedMode = NagramSettings.shared.glassTransparencyMode
            let updatedPercent = NagramSettings.shared.glassTransparencyPercent
            let updatedControlHighlight = NagramSettings.shared.controlHighlightEnabled
            guard updatedMode != glassTransparencyMode || updatedPercent != glassTransparencyPercent || updatedControlHighlight != controlHighlightEnabled else {
                return
            }
            glassTransparencyMode = updatedMode
            glassTransparencyPercent = updatedPercent
            controlHighlightEnabled = updatedControlHighlight
            version += 1
            subscriber.putNext(version)
        }
        let accessibilityObserver = NotificationCenter.default.addObserver(
            forName: UIAccessibility.reduceTransparencyStatusDidChangeNotification,
            object: nil,
            queue: .main
        ) { _ in
            version += 1
            subscriber.putNext(version)
        }
        return ActionDisposable {
            NotificationCenter.default.removeObserver(defaultsObserver)
            NotificationCenter.default.removeObserver(accessibilityObserver)
        }
    }
    return initial |> then(changes)
}

public func nagramRegexFiltersSignal() -> Signal<Int32, NoError> {
    let initial = Signal<Int32, NoError>.single(0)
    let changes = Signal<Int32, NoError> { subscriber in
        var version: Int32 = 0
        let observer = NotificationCenter.default.addObserver(
            forName: Notification.Name("NagramRegexFiltersDidChange"),
            object: nil,
            queue: nil
        ) { _ in
            version += 1
            subscriber.putNext(version)
        }
        return ActionDisposable {
            NotificationCenter.default.removeObserver(observer)
        }
    }
    return initial |> then(changes)
}

/// 对话自己的主题或壁纸（用法：`signal |> nagramIgnoringChatThemesAndWallpapers`）。
/// 「忽略对话自定义主题和壁纸」打开时一律给 nil，界面改用全局主题和壁纸；切换开关即时生效。
public func nagramIgnoringChatThemesAndWallpapers<T>(_ signal: Signal<T?, NoError>) -> Signal<T?, NoError> {
    return combineLatest(signal, nagramBoolSignal("nagram.ignoreChatThemesAndWallpapers", defaultValue: false))
    |> map { value, ignoreChatThemesAndWallpapers -> T? in
        return ignoreChatThemesAndWallpapers ? nil : value
    }
}
