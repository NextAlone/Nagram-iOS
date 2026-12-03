import Foundation
import notify

/// App Group copy of the share folder preference, readable by the system Share extension.
public enum NagramShareFolderPreference {
    public static let key = "nagram.showFoldersInShareSheet"
    public static let isShareExtension = Bundle.main.bundleURL.pathExtension == "appex" && Bundle.main.bundleIdentifier?.hasSuffix(".Share") == true

    private static let group: String? = {
        guard !NagramDemoMode.isEnabled, let bundleId = Bundle.main.bundleIdentifier else { return nil }
        if isShareExtension { return "group." + String(bundleId.dropLast(".Share".count)) }
        guard Bundle.main.bundleURL.pathExtension == "app" else { return nil }
        return "group." + bundleId
    }()
    private static let sharedDefaults = group.flatMap { UserDefaults(suiteName: $0) }

    public static func mirrorAppPreference() {
        guard !isShareExtension, let sharedDefaults, let group else { return }
        let stored = NagramDemoMode.userDefaults.object(forKey: key) as? Bool
        guard stored != sharedDefaults.object(forKey: key) as? Bool else { return }
        if let stored {
            sharedDefaults.set(stored, forKey: key)
        } else {
            sharedDefaults.removeObject(forKey: key)
        }
        sharedDefaults.synchronize()
        notify_post(group + "." + key)
    }

    public static func observeInShareExtension(_ update: @escaping (Bool) -> Void) -> () -> Void {
        guard let sharedDefaults, let group else {
            update(true)
            return {}
        }
        let read = {
            sharedDefaults.synchronize()
            update(sharedDefaults.object(forKey: key) as? Bool ?? true)
        }
        var token: Int32 = 0
        let status = notify_register_dispatch(group + "." + key, &token, .main) { _ in read() }
        read()
        return {
            if status == NOTIFY_STATUS_OK { notify_cancel(token) }
        }
    }
}
