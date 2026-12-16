import Foundation

enum L10n {
    static func t(_ key: String, _ arguments: CVarArg...) -> String {
        let format = NSLocalizedString(key, comment: "")
        if arguments.isEmpty { return format }
        return String(format: format, arguments: arguments)
    }
}
