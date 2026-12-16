import Foundation

struct LobbySnapshot {
    static let stateLobby = "LOBBY"
    static let stateRunning = "RUNNING"
    static let stateEnded = "ENDED"

    var code = ""
    var gameId = ""
    var hostId = ""
    var hostName = ""
    var state = LobbySnapshot.stateLobby
    var seekerMode = "RANDOM"
    var seekerId = ""
    var createdAt: Int64 = 0
    var updatedAt: Int64 = 0
    var settings = GameSettings()
    var players: [Player] = []

    func findPlayer(_ id: String) -> Player? {
        return players.first { $0.id == id }
    }

    func hasPlayer(_ id: String) -> Bool {
        return findPlayer(id) != nil
    }

    var seekerIds: [String] {
        get {
            if seekerId.isEmpty { return [] }
            var result: [String] = []
            for part in seekerId.split(separator: ",") {
                let id = part.trimmingCharacters(in: .whitespaces)
                if !id.isEmpty && !result.contains(id) { result.append(id) }
            }
            return result
        }
        set {
            seekerId = newValue.filter { !$0.isEmpty }.joined(separator: ",")
        }
    }

    mutating func setSeekerIds(_ ids: [String]) {
        seekerId = ids.filter { !$0.isEmpty }.joined(separator: ",")
    }

    func isSeekerSelected(_ id: String) -> Bool {
        return seekerIds.contains(id)
    }

    var aliveSeekers: Int { players.filter { $0.isSeeker && $0.alive }.count }
    var aliveHiders: Int { players.filter { $0.isHider && $0.alive }.count }
    var aliveSurvivors: Int { players.filter { $0.isSurvivor && $0.alive }.count }
    var aliveZombies: Int { players.filter { $0.isZombie && $0.alive }.count }
    var activeHiders: Int { players.filter { $0.isSurvivor && $0.alive && !$0.frozen }.count }
    var frozenHiders: Int { players.filter { $0.isHider && $0.alive && $0.frozen }.count }
    var aliveAssassins: Int { players.filter { $0.alive && $0.isAssassin }.count }

    var json: [String: Any] {
        return [
            "v": 1,
            "code": code,
            "gameId": gameId,
            "hostId": hostId,
            "hostName": hostName,
            "state": state,
            "seekerMode": seekerMode,
            "seekerId": seekerId,
            "createdAt": createdAt,
            "updatedAt": updatedAt,
            "settings": settings.json,
            "players": players.map { $0.lobbyJson }
        ]
    }

    static func from(_ o: [String: Any]) -> LobbySnapshot {
        var s = LobbySnapshot()
        s.code = o.str("code")
        s.gameId = o.str("gameId")
        s.hostId = o.str("hostId")
        s.hostName = o.str("hostName")
        s.state = o.str("state", stateLobby)
        s.seekerMode = o.str("seekerMode", "RANDOM")
        s.seekerId = o.str("seekerId")
        s.createdAt = o.int64("createdAt")
        s.updatedAt = o.int64("updatedAt")
        s.settings = GameSettings.from(o.obj("settings"))
        s.players = o.objects("players").map { Player.fromLobby($0) }
        return s
    }
}
