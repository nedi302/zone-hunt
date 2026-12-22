import Foundation

/// Device-local recording of one round. Positions are timestamped samples
/// relative to the start of the round and serialized exactly like Android.
final class GameReplay {
    static let version = 3
    static let maxSamplesPerPlayer = 6000

    struct Sample {
        let t: Int64
        let lat: Double
        let lng: Double
    }

    final class PlayerTrack {
        var id = ""
        var name = ""
        var role = ""
        var samples: [Sample] = []
        private var lastT: Int64 = -1
        private var lastLat = 0.0
        private var lastLng = 0.0

        func add(_ t: Int64, _ lat: Double, _ lng: Double) {
            if samples.count >= GameReplay.maxSamplesPerPlayer { return }
            let cleanT = max(0, t)
            if lastT >= 0 {
                let delta = cleanT - lastT
                if delta < 0 { return }
                if delta < 1000 { return }
                let moved = Geo.distance(lastLat, lastLng, lat, lng)
                if moved < 1.5 && delta < 8000 { return }
            }
            samples.append(Sample(t: cleanT, lat: lat, lng: lng))
            lastT = cleanT
            lastLat = lat
            lastLng = lng
        }

        func addRestored(_ t: Int64, _ lat: Double, _ lng: Double) {
            let cleanT = max(0, t)
            samples.append(Sample(t: cleanT, lat: lat, lng: lng))
            lastT = cleanT
            lastLat = lat
            lastLng = lng
        }

        /// Index of the latest sample at or before t, or -1.
        func indexAt(_ t: Int64) -> Int {
            var low = 0
            var high = samples.count - 1
            var result = -1
            while low <= high {
                let mid = (low + high) >> 1
                if samples[mid].t <= t {
                    result = mid
                    low = mid + 1
                } else {
                    high = mid - 1
                }
            }
            return result
        }
    }

    var id = ""
    var gameId = ""
    var code = ""
    var startedAt: Int64 = 0
    var endedAt: Int64 = 0
    var durationMs: Int64 = 0
    var hidePhaseMs: Int64 = 0
    var roundDurationMs: Int64 = 0
    var mode = GameSettings.modeClassic
    var zoneSeed: Int64 = Int64.min
    var endReason = ""
    var winner = ""
    var centerLat = 0.0
    var centerLng = 0.0
    var initialRadiusMeters = 0
    var shrinkMetersPerMinute = 0
    var players: [PlayerTrack] = []

    func findTrack(_ playerId: String) -> PlayerTrack? {
        return players.first { $0.id == playerId }
    }

    @discardableResult
    func addPlayer(_ playerId: String, _ playerName: String, _ playerRole: String) -> PlayerTrack {
        if let existing = findTrack(playerId) {
            existing.name = playerName
            existing.role = playerRole
            return existing
        }
        let track = PlayerTrack()
        track.id = playerId
        track.name = playerName
        track.role = playerRole
        players.append(track)
        return track
    }

    func addSample(_ playerId: String, _ t: Int64, _ lat: Double, _ lng: Double) {
        findTrack(playerId)?.add(t, lat, lng)
    }

    var hasData: Bool {
        return players.contains { !$0.samples.isEmpty }
    }

    var maxSampleTime: Int64 {
        var value: Int64 = 0
        for track in players {
            if let last = track.samples.last {
                value = max(value, last.t)
            }
        }
        return value
    }

    var sampleCount: Int {
        return players.reduce(0) { $0 + $1.samples.count }
    }

    func seeker() -> PlayerTrack? {
        return players.first { $0.role == "SEEKER" }
    }

    private static func round6(_ value: Double) -> Double {
        return (value * 1_000_000.0).rounded() / 1_000_000.0
    }

    func toJson() -> [String: Any] {
        var o: [String: Any] = [
            "v": Self.version,
            "id": id,
            "gameId": gameId,
            "code": code,
            "startedAt": startedAt,
            "endedAt": endedAt,
            "durationMs": durationMs,
            "hidePhaseMs": hidePhaseMs,
            "roundDurationMs": roundDurationMs,
            "mode": mode,
            "endReason": endReason,
            "winner": winner,
            "centerLat": Self.round6(centerLat),
            "centerLng": Self.round6(centerLng),
            "initialRadius": initialRadiusMeters,
            "shrink": shrinkMetersPerMinute
        ]
        if zoneSeed != Int64.min {
            o["zoneSeed"] = zoneSeed
        }
        var trackArray: [[String: Any]] = []
        for track in players {
            var p: [String: Any] = ["id": track.id, "name": track.name, "role": track.role]
            var sampleArray: [[Any]] = []
            for sample in track.samples {
                sampleArray.append([sample.t, Self.round6(sample.lat), Self.round6(sample.lng)])
            }
            p["samples"] = sampleArray
            trackArray.append(p)
        }
        o["players"] = trackArray
        return o
    }

    static func fromJson(_ o: [String: Any]) -> GameReplay {
        let replay = GameReplay()
        replay.id = o.str("id")
        replay.gameId = o.str("gameId")
        replay.code = o.str("code")
        replay.startedAt = o.int64("startedAt")
        replay.endedAt = o.int64("endedAt")
        replay.durationMs = o.int64("durationMs")
        replay.hidePhaseMs = o.int64("hidePhaseMs")
        replay.roundDurationMs = o.int64("roundDurationMs")
        replay.mode = GameSettings.normalizeMode(o.str("mode", GameSettings.modeClassic))
        replay.zoneSeed = o.has("zoneSeed") ? o.int64("zoneSeed", Int64.min) : Int64.min
        replay.endReason = o.str("endReason")
        replay.winner = o.str("winner")
        replay.centerLat = o.dbl("centerLat")
        replay.centerLng = o.dbl("centerLng")
        replay.initialRadiusMeters = o.int("initialRadius")
        replay.shrinkMetersPerMinute = o.int("shrink")
        if let trackArray = o["players"] as? [Any] {
            for entry in trackArray {
                guard let p = entry as? [String: Any] else { continue }
                let track = replay.addPlayer(p.str("id"), p.str("name", "Player"), p.str("role"))
                if let samples = p["samples"] as? [Any] {
                    for raw in samples {
                        guard let s = raw as? [Any], s.count >= 3 else { continue }
                        track.addRestored(numberInt64(s[0]), numberDouble(s[1]), numberDouble(s[2]))
                    }
                } else if let samples = p["samples"] as? [[Any]] {
                    for s in samples where s.count >= 3 {
                        track.addRestored(numberInt64(s[0]), numberDouble(s[1]), numberDouble(s[2]))
                    }
                }
            }
        }
        return replay
    }

    private static func numberInt64(_ value: Any) -> Int64 {
        if let n = value as? NSNumber { return n.int64Value }
        if let s = value as? String, let v = Int64(s) { return v }
        return 0
    }

    private static func numberDouble(_ value: Any) -> Double {
        if let n = value as? NSNumber { return n.doubleValue }
        if let s = value as? String, let v = Double(s) { return v }
        return 0
    }
}
