import Foundation

enum Geo {
    private static let earthRadius = 6_371_000.0

    static func distance(_ lat1: Double, _ lng1: Double, _ lat2: Double, _ lng2: Double) -> Double {
        let dLat = (lat2 - lat1) * .pi / 180
        let dLng = (lng2 - lng1) * .pi / 180
        let sinLat = sin(dLat / 2)
        let sinLng = sin(dLng / 2)
        let a = sinLat * sinLat +
            cos(lat1 * .pi / 180) * cos(lat2 * .pi / 180) * sinLng * sinLng
        let c = 2 * atan2(sqrt(a), sqrt(1 - a))
        return earthRadius * c
    }

    static func latitudeOffset(_ meters: Double) -> Double {
        return meters / 111_320.0
    }

    static func longitudeOffset(_ latitude: Double, _ meters: Double) -> Double {
        return meters / (111_320.0 * max(0.2, cos(latitude * .pi / 180)))
    }

    static func formatDistance(_ meters: Int) -> String {
        if meters < 1000 { return "\(meters) m" }
        return String(format: "%.1f km", locale: Locale.current, Double(meters) / 1000.0)
    }

    static func formatClock(_ millis: Int64) -> String {
        let total = max(0, millis / 1000)
        return String(format: "%02d:%02d", locale: Locale.current, total / 60, total % 60)
    }

    static func formatDuration(_ millis: Int64) -> String {
        let minutes = max(0, millis) / 60_000
        if minutes < 60 { return "\(minutes) min" }
        let hours = minutes / 60
        let rest = minutes % 60
        return rest == 0 ? "\(hours) h" : "\(hours) h \(rest) min"
    }

    /// Relative age text matching Android's Geo.ago.
    static func ago(_ elapsedMs: Int64) -> String {
        if elapsedMs <= 0 { return L10n.t("time_no_ping") }
        if elapsedMs < 2000 { return L10n.t("time_just_now") }
        if elapsedMs < 60_000 { return L10n.t("time_seconds_ago", Int(elapsedMs / 1000)) }
        return L10n.t("time_minutes_ago", Int(elapsedMs / 60_000))
    }
}

enum AppTime {
    /// Monotonic milliseconds, the iOS equivalent of Android's elapsedRealtime.
    static func nowMs() -> Int64 {
        return Int64(ProcessInfo.processInfo.systemUptime * 1000.0)
    }

    static func wallMs() -> Int64 {
        return Int64(Date().timeIntervalSince1970 * 1000.0)
    }
}
