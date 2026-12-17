import Foundation

nonisolated enum SharedContainer {
    static let appGroupIdentifier = "group.com.arnavgupta.slotwise.shared"

    static var sharedDefaults: UserDefaults {
        UserDefaults(suiteName: appGroupIdentifier) ?? .standard
    }

    static func appGroupContainerURL() -> URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupIdentifier)
    }
}
