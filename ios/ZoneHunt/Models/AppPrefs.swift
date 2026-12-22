import Foundation

/// Shared preferences and the app language, matching Android's `zonenjagd`
/// SharedPreferences file and its supported language tags.
enum AppPrefs {
    static let suiteName = "zonenjagd"
    static let playerNameKey = "player_name"
    static let transferCodeKey = "profile_transfer_code"
    static let transferExpiresKey = "profile_transfer_expires"
    static let languageKey = "app_language"
    private static let legacyNameKey = "playerName"

    private static var defaults: UserDefaults {
        return UserDefaults(suiteName: suiteName) ?? .standard
    }

    static var playerName: String {
        migrateLegacyNameIfNeeded()
        return defaults.string(forKey: playerNameKey) ?? ""
    }

    static func setPlayerName(_ value: String) {
        let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
        defaults.set(clean, forKey: playerNameKey)
    }

    private static func migrateLegacyNameIfNeeded() {
        guard defaults.object(forKey: playerNameKey) == nil else { return }
        let legacy = UserDefaults.standard.string(forKey: legacyNameKey) ?? ""
        let clean = legacy.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        defaults.set(clean, forKey: playerNameKey)
    }

    static var transferCode: String {
        return defaults.string(forKey: transferCodeKey) ?? ""
    }

    static var transferExpiresAt: Int64 {
        if defaults.object(forKey: transferExpiresKey) == nil { return 0 }
        return defaults.object(forKey: transferExpiresKey) as? Int64
            ?? Int64(defaults.double(forKey: transferExpiresKey))
    }

    static func storeTransferCode(_ code: String, expiresAt: Int64) {
        defaults.set(code, forKey: transferCodeKey)
        defaults.set(expiresAt, forKey: transferExpiresKey)
    }

    static func clearTransferCode() {
        defaults.removeObject(forKey: transferCodeKey)
        defaults.removeObject(forKey: transferExpiresKey)
    }

    static func cleanName(_ raw: String) -> String {
        return raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func validName(_ raw: String) -> Bool {
        let clean = cleanName(raw)
        return clean.count >= 2 && clean.count <= 20
    }

    static func nameErrorKey(_ raw: String) -> String? {
        let clean = cleanName(raw)
        if clean.count < 2 { return "main_name_too_short" }
        if clean.count > 20 { return "main_name_too_long" }
        return nil
    }
}

extension Notification.Name {
    static let appLanguageChanged = Notification.Name("zonenjagd.appLanguageChanged")
}

enum AppLanguage {
    static let tags = ["", "en", "de", "es", "fr"]
    static let labels = ["settings_language_system", "language_english", "language_german",
                         "language_spanish", "language_french"]

    static var currentTag: String {
        let tag = (UserDefaults(suiteName: AppPrefs.suiteName)?
            .string(forKey: AppPrefs.languageKey) ?? "").lowercased()
        return tags.contains(tag) ? tag : ""
    }

    static var effectiveCode: String {
        let tag = currentTag
        if !tag.isEmpty { return tag }
        let preferred = Locale.preferredLanguages.first ?? Locale.current.identifier
        let base = preferred.split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map(String.init)?.lowercased() ?? "en"
        if ["en", "de", "es", "fr"].contains(base) { return base }
        return "en"
    }

    static func select(_ tag: String) {
        let normalized = tags.contains(tag) ? tag : ""
        guard normalized != currentTag else { return }
        let defaults = UserDefaults(suiteName: AppPrefs.suiteName) ?? .standard
        defaults.set(normalized, forKey: AppPrefs.languageKey)
        NotificationCenter.default.post(name: .appLanguageChanged, object: nil)
    }
}
