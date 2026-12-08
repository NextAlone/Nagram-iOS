import Foundation

public enum NagramChatSwipeButton: String, CaseIterable {
    case read
    case pin
    case mute
    case delete
    case archive
}

public enum NagramChatSwipePlacement: String, CaseIterable {
    case swipeRight
    case swipeLeft
    case hidden
}

public struct NagramChatSwipeLayout: Equatable {
    static let settingsKey = "nagram.chatSwipeLayout"

    // Button order is left to right on screen for both gestures.
    public static let `default` = NagramChatSwipeLayout(groups: [
        .swipeRight: [.read, .pin],
        .swipeLeft: [.mute, .delete, .archive],
        .hidden: []
    ])

    private var groups: [NagramChatSwipePlacement: [NagramChatSwipeButton]]

    private init(groups: [NagramChatSwipePlacement: [NagramChatSwipeButton]]) {
        self.groups = groups
    }

    public func buttons(in placement: NagramChatSwipePlacement) -> [NagramChatSwipeButton] {
        return self.groups[placement] ?? []
    }

    public mutating func move(_ button: NagramChatSwipeButton, to placement: NagramChatSwipePlacement, at index: Int? = nil) {
        for group in NagramChatSwipePlacement.allCases {
            self.groups[group]?.removeAll { $0 == button }
        }
        let count = self.buttons(in: placement).count
        self.groups[placement, default: []].insert(button, at: min(max(0, index ?? count), count))
    }

    init(stored: [String: [String]]) {
        var seen = Set<NagramChatSwipeButton>()
        var groups: [NagramChatSwipePlacement: [NagramChatSwipeButton]] = [:]
        for placement in NagramChatSwipePlacement.allCases {
            let buttons = (stored[placement.rawValue] ?? []).compactMap(NagramChatSwipeButton.init(rawValue:))
            groups[placement] = buttons.filter { seen.insert($0).inserted }
        }
        for placement in NagramChatSwipePlacement.allCases {
            let missing = Self.default.buttons(in: placement).filter { !seen.contains($0) }
            groups[placement, default: []].append(contentsOf: missing)
        }
        self.init(groups: groups)
    }

    var stored: [String: [String]] {
        return Dictionary(uniqueKeysWithValues: self.groups.map { ($0.key.rawValue, $0.value.map(\.rawValue)) })
    }
}

public extension NagramSettings {
    var chatSwipeLayout: NagramChatSwipeLayout {
        get {
            guard let stored = NagramDemoMode.userDefaults.dictionary(forKey: NagramChatSwipeLayout.settingsKey) as? [String: [String]] else {
                return .default
            }
            return NagramChatSwipeLayout(stored: stored)
        }
        set {
            NagramSettingsCloudSync.shared.set(newValue.stored, forKey: NagramChatSwipeLayout.settingsKey)
        }
    }
}
