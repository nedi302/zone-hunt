import Foundation

struct GameSettings {
    static let absoluteMinRadius = 30
    static let maxPlayers = 20

    static let modeClassic = "CLASSIC"
    static let modeZombie = "ZOMBIE"
    static let modeAssassin = "ASSASSIN"
    static let modeIce = "ICE"

    var initialRadiusMeters = 350
    var shrinkMetersPerMinute = 5
    var autoShrink = false
    var roundMinutes = 30
    var pingIntervalSeconds = 45
    var graceSeconds = 30
    var hideSeconds = 25
    var teamLive = false
    var shopEnabled = false
    /// At round start every player reveals their own role on a flip card.
    var roleReveal = true
    var mode = GameSettings.modeClassic
    var zombieConversionSeconds = 15
    var zombieSenseIntervalSeconds = 30
    var assassinKillRadiusMeters = 25
    var assassinTargetPingOnly = true
    var iceThawRadiusMeters = 15
    var iceThawHoldSeconds = 5
    var iceMeltSeconds = 60

    var isClassic: Bool { mode == Self.modeClassic }
    var isZombie: Bool { mode == Self.modeZombie }
    var isAssassin: Bool { mode == Self.modeAssassin }
    var isIce: Bool { mode == Self.modeIce }

    var roundDurationMs: Int64 { Int64(roundMinutes) * 60_000 }

    func radiusAt(_ elapsedMs: Int64) -> Int {
        let minutes = Double(max(0, elapsedMs)) / 60_000.0
        let radius = Int((Double(initialRadiusMeters) - Double(shrinkMetersPerMinute) * minutes).rounded())
        return max(Self.absoluteMinRadius, radius)
    }

    static func normalizeMode(_ raw: String) -> String {
        if raw == modeZombie || raw == modeAssassin || raw == modeIce { return raw }
        return modeClassic
    }

    static func clamp(_ value: Int, _ lower: Int, _ upper: Int) -> Int {
        return max(lower, min(upper, value))
    }

    /// Auto mode spreads the full radius loss evenly over the round. The value
    /// is persisted so Android and older clients read a normal shrink speed.
    static func calculateAutoShrink(radius: Int, roundMinutes: Int) -> Int {
        let usable = max(1, radius - absoluteMinRadius)
        let raw = Int(ceil(Double(usable) / Double(max(1, roundMinutes))))
        return clamp(raw, 1, 50)
    }

    static func autoEndRadius(radius: Int, roundMinutes: Int, shrink: Int) -> Int {
        return max(absoluteMinRadius, radius - shrink * roundMinutes)
    }

    var json: [String: Any] {
        return [
            "radius": initialRadiusMeters,
            "shrink": shrinkMetersPerMinute,
            "autoShrink": autoShrink,
            "round": roundMinutes,
            "ping": pingIntervalSeconds,
            "grace": graceSeconds,
            "hide": hideSeconds,
            "teamLive": teamLive,
            "shop": shopEnabled,
            "roleReveal": roleReveal,
            "mode": mode,
            "zombieConversion": zombieConversionSeconds,
            "zombieSense": zombieSenseIntervalSeconds,
            "assassinRadius": assassinKillRadiusMeters,
            "assassinPingOnly": assassinTargetPingOnly,
            "iceThawRadius": iceThawRadiusMeters,
            "iceThawHold": iceThawHoldSeconds,
            "iceMelt": iceMeltSeconds
        ]
    }

    static func from(_ objects: [String: Any]?) -> GameSettings {
        var settings = GameSettings()
        guard let o = objects else { return settings }
        settings.initialRadiusMeters = clamp(o.int("radius", settings.initialRadiusMeters), 100, 2000)
        settings.shrinkMetersPerMinute = clamp(o.int("shrink", settings.shrinkMetersPerMinute), 0, 50)
        settings.autoShrink = o.boolean("autoShrink", settings.autoShrink)
        settings.roundMinutes = clamp(o.int("round", settings.roundMinutes), 5, 120)
        settings.pingIntervalSeconds = clamp(o.int("ping", settings.pingIntervalSeconds), 10, 300)
        settings.graceSeconds = clamp(o.int("grace", settings.graceSeconds), 5, 120)
        settings.hideSeconds = clamp(o.int("hide", settings.hideSeconds), 5, 120)
        settings.teamLive = o.boolean("teamLive", settings.teamLive)
        settings.shopEnabled = o.boolean("shop", settings.shopEnabled)
        settings.roleReveal = o.boolean("roleReveal", settings.roleReveal)
        settings.mode = normalizeMode(o.str("mode", modeClassic))
        settings.zombieConversionSeconds = clamp(o.int("zombieConversion", 15), 5, 60)
        settings.zombieSenseIntervalSeconds = clamp(o.int("zombieSense", 30), 15, 120)
        settings.assassinKillRadiusMeters = clamp(o.int("assassinRadius", 25), 10, 60)
        settings.assassinTargetPingOnly = o.boolean("assassinPingOnly", true)
        settings.iceThawRadiusMeters = clamp(o.int("iceThawRadius", 15), 5, 40)
        settings.iceThawHoldSeconds = clamp(o.int("iceThawHold", 5), 3, 15)
        settings.iceMeltSeconds = clamp(o.int("iceMelt", 60), 20, 120)
        return settings
    }
}
