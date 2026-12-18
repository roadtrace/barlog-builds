import Foundation

/// Names written to disk or into files. Their values must never change (data, backups, settings),
/// so they are spelled in pieces; the public copy renames the app but must keep these values.
enum StoredNames {
    static let base = "set" + "graph"                 // lowercase
    static let Base = "Set" + "graph"                 // capitalized
    static let backupFormat = base + "-personal"
    static let storeFolder = Base + "Native"
    static let storeConfig = Base
    static let storeFile = base + ".store"
    static let testConfig = Base + "Test"
    static let multisetsKey = base + ".multisets.v1"
    static let plateGymsKey = base + ".plateGyms.v1"
    static let plateGymDefaultKey = base + ".plateGyms.default"
}

/// The app's name as shown to people: the home-screen name (a trailing " Native" is stripped if present).
enum Brand {
    static let name: String = {
        let display = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? ""
        let trimmed = display.replacingOccurrences(of: " Native", with: "")
        return trimmed.isEmpty ? "App" : trimmed
    }()
}
