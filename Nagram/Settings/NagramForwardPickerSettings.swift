import Foundation

public enum NagramForwardPickerStyle: String, CaseIterable {
    case `default` = "default"
    case gridSheet = "gridSheet"
    case listModal = "listModal"
}

public enum NagramForwardPickerScene: String, CaseIterable {
    case chatForward = "chatForward"
    case quickForward = "quickForward"
    case galleryForward = "galleryForward"
    case linkAndOther = "linkAndOther"

    public var nativeStyle: NagramForwardPickerStyle {
        switch self {
        case .chatForward:
            return .listModal
        case .quickForward, .galleryForward, .linkAndOther:
            return .gridSheet
        }
    }
}

public enum NagramForwardPickerPreference {
    public static let inheritDefault = "inherit"

    public static let defaultStyleKey = "nagram.forwardPicker.defaultStyle"
    public static let chatStyleKey = "nagram.forwardPicker.scene.chatForward"
    public static let quickStyleKey = "nagram.forwardPicker.scene.quickForward"
    public static let galleryStyleKey = "nagram.forwardPicker.scene.galleryForward"
    public static let linkStyleKey = "nagram.forwardPicker.scene.linkAndOther"
    public static let showContactsKey = "nagram.forwardPicker.showContacts"
    public static let showExternalShareKey = "nagram.forwardPicker.showExternalShare"
    public static let directSendOnSingleTapKey = "nagram.forwardPicker.directSendOnSingleTap"
}
