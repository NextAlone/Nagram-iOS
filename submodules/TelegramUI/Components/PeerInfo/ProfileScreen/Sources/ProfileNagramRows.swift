// MARK: NAGRAM — Nagram's section uses the same card, disclosure and switch rows as the rest of the profile.
import NagramSettings
import NagramSettingsUI
import NagramStrings
import TelegramCore
import TelegramPresentationData
import TranslateUI
import UIKit

extension ProfileScreenComponent {
    func nagramProfileRows(isMyProfile: Bool, threadId: Int64?, rowsContext c: ProfileBotRowsContext, contents: inout [String: ProfileInfoRowCustomContent]) -> [ProfileInfoCardView.Row]? {
        guard let data = self.data, let peer = data.peer else { return nil }
        let language = c.strings.baseLanguageCode
        var rows: [ProfileInfoCardView.Row] = []
        if let info = NagramProfileAccountInfo(peer: peer, cachedData: data.cachedData, presentationData: self.presentationData) {
            let text = NSAttributedString(string: info.text, attributes: ProfileInfoCardView.valueAttributes(color: ProfileInfoCardView.Colors.textSentinels.value))
            rows.append(ProfileInfoCardView.Row(id: "nagram.accountInfo", label: info.title, value: text, hasTap: false, hasMenu: !info.copyItems.isEmpty, accessibilityLabel: info.title + ", " + info.text, accessibilityMoreLabel: c.strings.Common_More))
        }
        if let originalName = NagramContactOriginalNameService.shared.displayModel(peer: peer, isContact: data.isContact, isMyProfile: isMyProfile, context: self.context, presentationData: self.presentationData) {
            let color: UIColor
            switch originalName.style {
            case .primary:
                color = ProfileInfoCardView.Colors.textSentinels.value
            case .accent:
                color = ProfileInfoCardView.Colors.textSentinels.accentAction
            case .secondary:
                color = ProfileInfoCardView.Colors.textSentinels.extra
            }
            let text = NSAttributedString(string: originalName.text, attributes: ProfileInfoCardView.valueAttributes(color: color))
            rows.append(ProfileInfoCardView.Row(id: "nagram.originalName", label: originalName.label, value: text, hasTap: !originalName.isLoading, hasMenu: !originalName.isLoading, accessibilityLabel: originalName.label + ", " + originalName.text, accessibilityMoreLabel: c.strings.Common_More))
        }
        if case .user = peer, NagramSettings.shared.showCommonGroupMessages, !isMyProfile, data.groupsInCommon != nil, let count = (data.cachedData as? CachedUserData)?.commonGroupCount, count > 0 {
            rows.append(Self.disclosureRow(id: "nagram.commonGroupMessages", icon: nil, title: ngI18n("Nagram.CommonGroupMessages", language), value: .text(String(count)), rowsContext: c, contents: &contents))
        }
        if self.isOpenedFromChat {
            let peerId = peer.id
            let context = self.context
            let settings = NagramSettings.shared
            func addSwitch(_ id: String, title: String, isOn: Bool, toggle: @escaping (Bool) -> Void) {
                let content = (contents[id] as? ProfileSwitchRowContent) ?? ProfileSwitchRowContent()
                contents[id] = content
                content.state = ProfileSwitchRowContent.State(icon: nil, title: title, isOn: isOn, titleColor: c.colors.value, frameColor: c.theme.list.itemSwitchColors.frameColor, contentColor: c.theme.list.itemSwitchColors.contentColor, accessibilityOn: c.strings.VoiceOver_Common_On, accessibilityOff: c.strings.VoiceOver_Common_Off, accessibilityHint: c.strings.VoiceOver_Common_SwitchHint)
                content.onToggle = toggle
                rows.append(ProfileInfoCardView.Row(id: id, label: "", value: NSAttributedString(), hasTap: false, hasMenu: false, accessibilityLabel: title, custom: content))
            }
            addSwitch("nagram.regex", title: ngI18n("Nagram.RegexFilters.CurrentChat", language), isOn: settings.isRegexFilteringEnabled(peerId: peerId.toInt64())) { value in
                settings.setRegexFilteringEnabled(value, peerId: peerId.toInt64())
            }
            addSwitch("nagram.autoTranslate", title: ngI18n("Nagram.AutoTranslate.CurrentChat", language), isOn: settings.isAutoTranslateEnabled(accountPeerId: context.account.peerId.toInt64(), peerId: peerId.toInt64(), threadId: threadId)) { value in
                nagramSetProfileAutoTranslate(value, context: context, peerId: peerId, threadId: threadId)
            }
        }
        return rows
    }
}
