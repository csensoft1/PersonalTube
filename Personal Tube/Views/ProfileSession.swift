import Foundation
import Observation

@MainActor @Observable
final class ProfileSession {
    private let key: String
    var selectedProfileId: String {
        didSet { UserDefaults.standard.set(selectedProfileId, forKey: key) }
    }

    init(account: String) {
        let defaults = UserDefaults.standard
        key = "selectedProfileId." + account
        if defaults.string(forKey: "legacyOwner") == account,
           let legacy = defaults.string(forKey: "selectedProfileId") {
            defaults.set(legacy, forKey: key)
            defaults.removeObject(forKey: "selectedProfileId")
        }
        selectedProfileId = defaults.string(forKey: key) ?? ""
    }

    func clear() { selectedProfileId = "" }
}
