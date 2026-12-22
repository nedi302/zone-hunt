import Foundation

/// A fake map marker bought in the shop.
struct DecoyMarker: Equatable {
    var id = ""
    var ownerId = ""
    var ownerName = ""
    var lat = 0.0
    var lng = 0.0
    var untilHuntMs: Int64 = 0

    func copy() -> DecoyMarker { self }

    var initials: String {
        let clean = ownerName.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.isEmpty { return "?" }
        let parts = clean.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        if parts.isEmpty { return "?" }
        if parts.count == 1 {
            return String(parts[0].prefix(2)).uppercased(with: Locale(identifier: "de_DE"))
        }
        let first = parts[0].prefix(1)
        let last = parts[parts.count - 1].prefix(1)
        return (String(first) + String(last)).uppercased(with: Locale(identifier: "de_DE"))
    }
}
