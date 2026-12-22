import Foundation

/// Locale-aware date formatting for profile expiry and replay screens.
enum DateText {
    private static var appLocale: Locale {
        return Locale(identifier: AppLanguage.effectiveCode)
    }

    private static func format(_ timestampMs: Int64, template: String) -> String {
        guard timestampMs > 0 else { return "" }
        let formatter = DateFormatter()
        formatter.locale = appLocale
        formatter.dateFormat = DateFormatter.dateFormat(fromTemplate: template,
                                                        options: 0,
                                                        locale: appLocale) ?? template
        let date = Date(timeIntervalSince1970: Double(timestampMs) / 1000.0)
        return formatter.string(from: date)
    }

    static func mediumDate(_ timestampMs: Int64) -> String {
        return format(timestampMs, template: "yMMMd")
    }

    static func shortTime(_ timestampMs: Int64) -> String {
        return format(timestampMs, template: "jm")
    }

    static func mediumDateTime(_ timestampMs: Int64) -> String {
        let date = mediumDate(timestampMs)
        let time = shortTime(timestampMs)
        if date.isEmpty { return time }
        if time.isEmpty { return date }
        return date + " " + time
    }

    static func replayTimestamp(_ timestampMs: Int64) -> String {
        let date = mediumDate(timestampMs)
        let time = format(timestampMs, template: "HHmm")
        if date.isEmpty { return time }
        if time.isEmpty { return date }
        return date + " " + time
    }
}
