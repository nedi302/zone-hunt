import Foundation

/// Device-wide local statistics and one-time hints (shared Android suite name).
enum PlayerStats {
    private static let suite = "zonenjagd_stats"
    private static let totalDistanceKey = "total_distance_m"
    private static let introPrefix = "intro_seen_"
    private static let kcalPerKm = 55.0

    private static var defaults: UserDefaults {
        return UserDefaults(suiteName: suite) ?? .standard
    }

    static var totalDistanceMeters: Double {
        let value = defaults.float(forKey: totalDistanceKey)
        return value.isFinite ? Double(value) : 0
    }

    static var totalCalories: Int {
        return caloriesForMeters(totalDistanceMeters)
    }

    static func addDistance(_ meters: Double) {
        if !meters.isFinite || meters <= 0 { return }
        let total = totalDistanceMeters + meters
        if !total.isFinite { return }
        defaults.set(Float(total), forKey: totalDistanceKey)
    }

    static func setTotalDistanceMeters(_ meters: Double) {
        let safe = meters.isFinite ? max(0, meters) : 0
        defaults.set(Float(safe), forKey: totalDistanceKey)
    }

    static func caloriesForMeters(_ meters: Double) -> Int {
        let value = meters.isFinite ? max(0, meters) : 0
        return Int((value / 1000.0 * kcalPerKm).rounded())
    }

    static func formatKilometers(_ meters: Double) -> String {
        let value = meters.isFinite ? max(0, meters) : 0
        return String(format: "%.1f", locale: Locale.current, value / 1000.0)
    }

    static func hasSeenIntro(_ playerName: String) -> Bool {
        return defaults.bool(forKey: introKey(playerName))
    }

    static func markIntroSeen(_ playerName: String) {
        defaults.set(true, forKey: introKey(playerName))
    }

    private static func introKey(_ playerName: String) -> String {
        let lowered = playerName.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased(with: Locale(identifier: "de_DE"))
        let allowed = Set("abcdefghijklmnopqrstuvwxyz0123456789äöüß_-")
        var clean = ""
        for ch in lowered {
            if allowed.contains(ch) {
                clean.append(ch)
            } else {
                clean.append("_")
            }
        }
        if clean.isEmpty { clean = "spieler" }
        return introPrefix + clean
    }
}
