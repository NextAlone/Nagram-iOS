import ContextUI
import Display
import NagramSettings
import NagramStrings
import TelegramCore
import TelegramPresentationData
import TelegramStringFormatting
import UIKit
import UndoUI

public struct NagramProfileAccountInfo {
    public struct CopyItem {
        public let title: String
        public let value: String
    }

    public let title: String
    public let text: String
    public let copyItems: [CopyItem]

    public init?(peer: EnginePeer, cachedData: EngineCachedPeerData?, presentationData: PresentationData) {
        let settings = NagramSettings.shared
        guard settings.showProfileId || settings.showDC || settings.showRegDate else { return nil }
        let peerId = peer.id.id._internalGetInt64Value()
        let displayId: String
        let photo: TelegramMediaImageRepresentation?
        switch peer {
        case let .user(user):
            displayId = String(peerId)
            photo = user.smallProfileImage
        case let .channel(channel):
            displayId = "-100\(peerId)"
            photo = channel.smallProfileImage
        case let .legacyGroup(group):
            displayId = "-\(peerId)"
            photo = group.smallProfileImage
        default:
            return nil
        }

        let language = presentationData.strings.baseLanguageCode
        var values: [String] = []
        var copies: [CopyItem] = []
        if settings.showProfileId {
            values.append(displayId)
            copies.append(CopyItem(title: ngI18n("Nagram.AccountInfo.CopyId", language), value: displayId))
        }
        if settings.showDC, let resource = photo?.resource as? CloudPeerPhotoSizeMediaResource {
            let dc = "DC\(resource.datacenterId)"
            values.append(dc)
            copies.append(CopyItem(title: ngI18n("Nagram.AccountInfo.CopyDC", language), value: dc))
        }
        if settings.showRegDate, case .user = peer {
            let date = nagramRegistrationDateDisplayText(userId: peerId, fallbackRegistrationDate: (cachedData as? CachedUserData)?.peerStatusSettings?.registrationDate, presentationData: presentationData)
            values.append(date.displayText)
            if let value = date.copyText {
                copies.append(CopyItem(title: ngI18n("Nagram.AccountInfo.CopyRegDate", language), value: value))
            }
        }
        guard !values.isEmpty else { return nil }
        self.title = ngI18n("Nagram.AccountInfo", language)
        self.text = values.joined(separator: " · ")
        self.copyItems = copies
    }

    public static func presentCopyMenu(_ copyItems: [CopyItem], source: ContextExtractedContentSource, gesture: ContextGesture?, presentationData: PresentationData, controller: ViewController) {
        guard !copyItems.isEmpty else { return }
        let items: [ContextMenuItem] = copyItems.map { copyItem in
            .action(ContextMenuActionItem(text: copyItem.title, icon: { theme in
                generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Copy"), color: theme.contextMenu.primaryColor)
            }, action: { [weak controller] menu, _ in
                menu?.dismiss {
                    UIPasteboard.general.string = copyItem.value
                    controller?.present(UndoOverlayController(presentationData: presentationData, content: .copy(text: presentationData.strings.Conversation_TextCopied), elevatedLayout: false, animateInAsReplacement: false, action: { _ in false }), in: .current)
                }
            }))
        }
        let menu = makeContextController(presentationData: presentationData, source: .extracted(source), items: .single(ContextController.Items(content: .list(items))), gesture: gesture)
        controller.present(menu, in: .window(.root))
    }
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

private struct NagramRegistrationDateDisplayText {
    let displayText: String
    let copyText: String?
}

private func nagramRegistrationDateDisplayText(userId: Int64, fallbackRegistrationDate: String?, presentationData: PresentationData) -> NagramRegistrationDateDisplayText {
    let languageCode = presentationData.strings.baseLanguageCode

    if let table = NagramRegistrationDateTable.shared {
        let text = nagramFormattedRegistrationDate(table.estimate(userId: userId), languageCode: languageCode)
        return NagramRegistrationDateDisplayText(displayText: text, copyText: text)
    }

    if let fallbackText = fallbackRegistrationDate.flatMap({ nagramFormattedRegistrationMonth($0, strings: presentationData.strings) }) {
        return NagramRegistrationDateDisplayText(
            displayText: NagramLocalization.shared.localizedString("Nagram.RegDate.LoadFailedWithFallback", languageCode, args: fallbackText),
            copyText: fallbackText
        )
    } else {
        return NagramRegistrationDateDisplayText(displayText: ngI18n("Nagram.RegDate.LoadFailed", languageCode), copyText: nil)
    }
}
