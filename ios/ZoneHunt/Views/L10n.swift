import Foundation

enum L10n {
    private static func bundle() -> Bundle {
        let tag = AppLanguage.currentTag
        guard !tag.isEmpty else { return .main }
        if let path = Bundle.main.path(forResource: tag, ofType: "lproj"),
           let localized = Bundle(path: path) {
            return localized
        }
        return .main
    }

    static func t(_ key: String, _ arguments: CVarArg...) -> String {
        let format = NSLocalizedString(key, bundle: bundle(), comment: "")
        if arguments.isEmpty { return format }
        return String(format: format, locale: Locale.current, arguments: arguments)
    }

    static func plural(_ key: String, _ count: Int) -> String {
        let language = AppLanguage.effectiveCode
        let singular = language == "fr" ? (count == 0 || count == 1) : count == 1
        let selected = "\(key).\(singular ? "one" : "other")"
        let localized = bundle()
        var format = NSLocalizedString(selected, bundle: localized, comment: "")
        if format == selected {
            let other = "\(key).other"
            format = NSLocalizedString(other, bundle: localized, comment: "")
            if format == other {
                format = NSLocalizedString(key, bundle: localized, comment: "")
            }
        }
        return String(format: format, locale: Locale.current, count)
    }
}
