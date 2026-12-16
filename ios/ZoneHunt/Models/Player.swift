import Foundation

struct Player: Identifiable {
    var id = ""
    var name = ""
    var role = ""
    var alive = true
    var connected = true
    var lat = 0.0
    var lng = 0.0
    var accuracy = 0.0
    var hasLocation = false
    var lastSeenElapsed: Int64 = 0
    var catchHash = ""
    var eliminatedReason = ""
    var infected = false
    var frozen = false
    var kills = 0
    var targetId = ""
    var infectedAtHuntMs: Int64 = 0
    var frozenSinceHuntMs: Int64 = 0

    var isSeeker: Bool { role == "SEEKER" }
    var isHider: Bool { role == "HIDER" }
    var isAssassin: Bool { role == "ASSASSIN" }
    var isZombie: Bool { isSeeker || infected }
    var isSurvivor: Bool { isHider && !infected }

    var teamKey: String {
        if isAssassin { return "ASSASSIN" }
        if isZombie { return "ZOMBIE" }
        if isSeeker { return "SEEKER" }
        return "HIDER"
    }

    var initials: String {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.isEmpty { return "?" }
        let parts = clean.split(separator: " ")
        if parts.count == 1 {
            return String(parts[0].prefix(2)).uppercased()
        }
        let first = parts[0].prefix(1)
        let last = parts[parts.count - 1].prefix(1)
        return (String(first) + String(last)).uppercased()
    }

    var lobbyJson: [String: Any] {
        var o: [String: Any] = ["id": id, "name": name]
        if !role.isEmpty { o["role"] = role }
        if infected { o["infected"] = true }
        if frozen { o["frozen"] = true }
        if kills > 0 { o["kills"] = kills }
        if !targetId.isEmpty { o["targetId"] = targetId }
        if infectedAtHuntMs > 0 { o["infectedAt"] = infectedAtHuntMs }
        if frozenSinceHuntMs > 0 { o["frozenSince"] = frozenSinceHuntMs }
        return o
    }

    static func fromLobby(_ o: [String: Any]) -> Player {
        var p = Player()
        p.id = o.str("id")
        p.name = o.str("name", "Player")
        p.role = o.str("role")
        p.infected = o.boolean("infected")
        p.frozen = o.boolean("frozen")
        p.kills = o.int("kills")
        p.targetId = o.str("targetId")
        p.infectedAtHuntMs = o.int64("infectedAt")
        p.frozenSinceHuntMs = o.int64("frozenSince")
        return p
    }
}
