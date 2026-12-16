import Foundation

final class GameRuntime {
    var lobby: LobbySnapshot
    let centerLat: Double
    let centerLng: Double
    let startedUptimeMs: Int64
    let startedWallMs: Int64
    let durationMs: Int64
    let hidePhaseMs: Int64
    let zoneGeometry: ZoneGeometry

    var winner = ""
    var endReason = ""
    var ended = false

    var meetupActive = false
    var meetupEndsAtWallMs: Int64 = 0
    var meetupStarterId = ""
    var meetupStarterName = ""

    init(lobby: LobbySnapshot, centerLat: Double, centerLng: Double, startedUptimeMs: Int64) {
        self.lobby = lobby
        self.centerLat = centerLat
        self.centerLng = centerLng
        self.startedUptimeMs = startedUptimeMs
        self.startedWallMs = AppTime.wallMs()
        let settings = lobby.settings
        self.durationMs = settings.roundDurationMs
        self.hidePhaseMs = Int64(max(5, min(120, settings.hideSeconds))) * 1000
        self.zoneGeometry = ZoneGeometry(originLat: centerLat,
                                         originLng: centerLng,
                                         initialRadiusMeters: settings.initialRadiusMeters,
                                         shrinkMetersPerMinute: settings.shrinkMetersPerMinute,
                                         roundDurationMs: settings.roundDurationMs,
                                         seed: ZoneGeometry.seedFor(lobby.gameId))
    }

    var elapsedMs: Int64 { max(0, AppTime.nowMs() - startedUptimeMs) }
    var huntingElapsedMs: Int64 { max(0, elapsedMs - hidePhaseMs) }
    var inHidePhase: Bool { !ended && elapsedMs < hidePhaseMs }
    var hideRemainingMs: Int64 { max(0, hidePhaseMs - elapsedMs) }
    var remainingMs: Int64 { max(0, durationMs - huntingElapsedMs) }

    var zoneFrame: ZoneGeometry.Frame { zoneGeometry.frameAt(huntingElapsedMs) }
    var currentRadiusMeters: Int { zoneFrame.current.radiusMeters }

    var isMeetupActive: Bool {
        return meetupActive && meetupEndsAtWallMs > AppTime.wallMs()
    }

    var meetupRemainingMs: Int64 {
        return isMeetupActive ? max(0, meetupEndsAtWallMs - AppTime.wallMs()) : 0
    }

    func clearMeetup() {
        meetupActive = false
        meetupEndsAtWallMs = 0
        meetupStarterId = ""
        meetupStarterName = ""
    }

    func player(_ id: String) -> Player? {
        return lobby.findPlayer(id)
    }
}
