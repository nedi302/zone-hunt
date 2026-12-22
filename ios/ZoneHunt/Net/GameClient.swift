import Foundation
import Combine
import CocoaMQTT
import CocoaMQTTWebSocket

enum AppScreen: Equatable {
    case home
    case lobby
    case game
}

/// Transport used to reach the MQTT broker. The first working transport wins,
/// so the app still connects when a network blocks a port or a TLS path fails.
enum MQTTTransport: CaseIterable {
    case tls
    case wss
    case tcp

    var label: String {
        switch self {
        case .tls: return "TLS 8883"
        case .wss: return "WSS 8084"
        case .tcp: return "TCP 1883"
        }
    }
}

struct ChatDraft {
    var text = ""
    var teamOnly = false
}

struct CatchResult {
    let success: Bool
    let message: String
}

struct ShopResult {
    let success: Bool
    let message: String
}

struct LocationPoint {
    let lat: Double
    let lng: Double
    var accuracy: Double
    let elapsedMs: Int64
}

final class GameClient: NSObject, ObservableObject {
    // MARK: Published UI state
    @Published var phase: AppScreen = .home
    @Published var lobby: LobbySnapshot?
    @Published var players: [Player] = []
    @Published var pingSnapshot: [Player] = []
    @Published var chatMessages: [ChatMessage] = []
    @Published var errorMessage: String?
    @Published var busy = false
    @Published var connected = false
    @Published var isHost = false
    @Published var myCatchCode = ""
    @Published var meetupActive = false
    @Published var meetupRemainingMs: Int64 = 0
    @Published var tick: Int64 = 0
    @Published var locationTick = 0
    @Published var zoneWarningSeconds = 0
    @Published var statusText = ""
    @Published var playersRevision = 0
    @Published var lobbyRevision = 0
    @Published var shopRevision = 0
    @Published var pingRevision = 0

    // MARK: Listener callbacks (equivalent to Android GameClient.Listener)
    var onSelfEliminated: ((String) -> Void)?
    var onSelfInfected: ((String) -> Void)?
    var onSelfFrozen: ((String) -> Void)?
    var onSelfThawed: ((String) -> Void)?
    var onTeammateThawed: ((String, String) -> Void)?
    var onHuntStarted: (() -> Void)?
    var onShopChanged: (() -> Void)?
    var onPing: (() -> Void)?
    var onPlayersChanged: (() -> Void)?
    var onLobbyChanged: ((LobbySnapshot?) -> Void)?
    var onMeetupChanged: (() -> Void)?
    var onGameEnded: ((String, String) -> Void)?
    var onGameStarted: (() -> Void)?
    var onError: ((String) -> Void)?
    var onZoneShrinking: ((Int, Int) -> Void)?
    var onLocationStop: (() -> Void)?

    // MARK: Session state
    let playerId = UUID().uuidString
    var myName = ""
    var code = ""
    var gameId = ""
    var runtime: GameRuntime?
    var livePlayers: [String: Player] = [:]
    var myCatchHash = ""
    var lastLocation: (lat: Double, lng: Double, accuracy: Double)?
    var lastLocationAtMs: Int64 = 0
    var joinRequested = false
    var admitted = false
    var activeSession = false
    var host = false
    var destroying = false
    var generation = 0

    // MARK: Transport state
    var mqtt: CocoaMQTT?
    var subscriptions: Set<String> = []
    var connectionCompletion: ((Bool) -> Void)?
    var connectionTimeout: Timer?
    private static let brokerHost = "broker.emqx.io"
    private var connectToken = 0
    private var connectAttemptIndex = 0
    private var connectErrors: [String] = []
    private var currentTransport: MQTTTransport = .tls
    private(set) var activeTransport = ""
    private(set) var lastConnectionDiagnostics = ""

    // MARK: Timers
    var heartbeatTimer: Timer?
    var pingTimer: Timer?
    var hostEndTimer: Timer?
    var iceWatchTimer: Timer?
    var keepaliveTimer: Timer?
    var joinTimeoutTimer: Timer?
    var hidePhaseTimer: Timer?
    var zoneWatchTimer: Timer?
    var pingWatchTimer: Timer?
    var meetupWatchTimer: Timer?
    var uiTimer: Timer?
    var outsideSinceMs: Int64 = 0
    var chatIds: Set<String> = []
    var lastPingAtMs: Int64 = 0
    var lastZonePercent = 100
    var huntStartNotified = false

    // MARK: Replay state
    var replay: GameReplay?
    var replayId = ""
    var replaySaved = false

    // MARK: Stats state
    var roundDistanceMeters = 0.0
    var pendingStatDistance = 0.0
    var lastStatsSaveElapsed: Int64 = 0
    var distanceAnchor: LocationPoint?
    var statsFlushed = false

    // MARK: Shop state
    var shopAliveAccumMs: Int64 = 0
    var shopLastTickElapsed: Int64 = 0
    var shopCoinsSpent = 0
    var shopGhostUntilHuntMs: [String: Int64] = [:]
    var shopRadarUntilHuntMs: [String: Int64] = [:]
    var shopDecoys: [String: DecoyMarker] = [:]
    var iceThawHoldStart: [String: Int64] = [:]

    // MARK: Topic names
    var lobbyTopic: String { "zonenjagd/v1/lobby/" + code }
    var eventTopic: String { "zonenjagd/v1/game/" + gameId + "/events" }

    var me: Player? {
        if let p = livePlayers[playerId] { return p }
        return lobby?.findPlayer(playerId)
    }

    func findPlayer(_ id: String) -> Player? {
        if let p = livePlayers[id] { return p }
        return lobby?.findPlayer(id)
    }

    var isTeamLiveActive: Bool {
        guard let rt = runtime, !rt.ended else { return false }
        guard rt.lobby.settings.teamLive else { return false }
        return livePlayers[playerId]?.alive ?? false
    }

    var isMeetupLive: Bool {
        runtime?.isMeetupActive ?? false
    }

    var myRoleName: String {
        guard let p = me else { return "" }
        if p.isAssassin { return L10n.t("game_role_assassin") }
        if p.isZombie { return L10n.t("game_role_zombie") }
        if p.isSeeker { return L10n.t("game_role_seeker") }
        return L10n.t("game_role_hider")
    }

    var isShopEnabled: Bool {
        guard let rt = runtime, !rt.ended else { return false }
        return rt.lobby.settings.shopEnabled
    }

    var roundCalories: Int {
        return PlayerStats.caloriesForMeters(roundDistanceMeters)
    }

    var lastPingElapsedMs: Int64 {
        return lastPingAtMs > 0 ? max(0, AppTime.nowMs() - lastPingAtMs) : 0
    }

    // MARK: - Lifecycle

    override init() {
        super.init()
        startUiTimer()
    }

    deinit {
        uiTimer?.invalidate()
        heartbeatTimer?.invalidate()
        pingTimer?.invalidate()
        hostEndTimer?.invalidate()
        iceWatchTimer?.invalidate()
        keepaliveTimer?.invalidate()
        joinTimeoutTimer?.invalidate()
        connectionTimeout?.invalidate()
        hidePhaseTimer?.invalidate()
        zoneWatchTimer?.invalidate()
        pingWatchTimer?.invalidate()
        meetupWatchTimer?.invalidate()
    }

    func resetToHome() {
        generation += 1
        destroying = true
        stopAllTimers()
        abortConnectionAttempts()
        retireMQTT()
        phase = .home
        lobby = nil
        players = []
        pingSnapshot = []
        chatMessages = []
        chatIds = []
        runtime = nil
        livePlayers = [:]
        lastLocation = nil
        lastLocationAtMs = 0
        myCatchCode = ""
        myCatchHash = ""
        code = ""
        gameId = ""
        host = false
        isHost = false
        connected = false
        busy = false
        joinRequested = false
        admitted = false
        activeSession = false
        meetupActive = false
        meetupRemainingMs = 0
        outsideSinceMs = 0
        zoneWarningSeconds = 0
        lastPingAtMs = 0
        lastZonePercent = 100
        huntStartNotified = false
        iceThawHoldStart = [:]
        lobbyRevision = 0
        shopRevision = 0
        pingRevision = 0
        playersRevision = 0
        subscriptions = []
        connectionCompletion = nil
        statusText = ""
        replay = nil
        replayId = ""
        replaySaved = false
        resetRoundStats()
        resetShopState()
        myName = ""
        destroying = false
        startUiTimer()
    }

    // MARK: - Session creation

    func createGame(playerName: String, settings: GameSettings) {
        resetToHome()
        let raw = playerName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else {
            fail(L10n.t("error_name_required"))
            return
        }
        let name = cleanName(raw)
        let gen = generation
        host = true
        isHost = true
        myName = name
        code = randomCode()
        gameId = UUID().uuidString
        busy = true
        statusText = L10n.t("status_connecting")

        var snapshot = LobbySnapshot()
        snapshot.code = code
        snapshot.gameId = gameId
        snapshot.hostId = playerId
        snapshot.hostName = name
        snapshot.state = LobbySnapshot.stateLobby
        snapshot.createdAt = AppTime.wallMs()
        snapshot.updatedAt = AppTime.wallMs()
        snapshot.settings = settings
        var hostPlayer = Player()
        hostPlayer.id = playerId
        hostPlayer.name = name
        snapshot.players = [hostPlayer]
        lobby = snapshot
        livePlayers[playerId] = hostPlayer

        connect { [weak self] ok in
            guard let self = self, gen == self.generation else { return }
            guard ok else {
                self.activeSession = false
                self.connected = false
                self.fail(self.connectionFailureMessage("error_connection_create"))
                return
            }
            guard gen == self.generation else { return }
            self.subscribe(self.eventTopic)
            guard let current = self.lobby else { return }
            self.publishLobby(current, retained: true)
            self.activeSession = true
            self.startHostKeepalive()
            self.busy = false
            self.phase = .lobby
            self.statusText = ""
        }
    }

    func joinGame(playerName: String, code rawCode: String) {
        resetToHome()
        let raw = playerName.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmed = rawCode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else {
            fail(L10n.t("error_name_required"))
            return
        }
        guard trimmed.count == 4, trimmed.allSatisfy({ $0 >= "0" && $0 <= "9" }) else {
            fail(L10n.t("error_code_invalid"))
            return
        }
        let name = cleanName(raw)
        let gen = generation
        host = false
        isHost = false
        myName = name
        code = trimmed
        gameId = ""
        activeSession = true
        busy = true
        statusText = L10n.t("status_connecting")
        connect { [weak self] ok in
            guard let self = self, gen == self.generation else { return }
            guard ok else {
                self.activeSession = false
                self.connected = false
                self.fail(self.connectionFailureMessage("error_connection_join"))
                return
            }
            guard gen == self.generation else { return }
            self.subscribe(self.lobbyTopic)
            self.startJoinTimeout(gen: gen)
        }
    }

    func startJoinTimeout(gen: Int) {
        joinTimeoutTimer?.invalidate()
        joinTimeoutTimer = Timer.scheduledTimer(withTimeInterval: 18, repeats: false) { [weak self] _ in
            guard let self = self, gen == self.generation, !self.admitted else { return }
            self.failJoin(L10n.t("join_code_not_found"))
        }
    }

    private func failJoin(_ message: String) {
        joinTimeoutTimer?.invalidate()
        joinTimeoutTimer = nil
        busy = false
        activeSession = false
        fail(message)
        disconnectQuietly()
        phase = .home
    }

    // MARK: - Timers

    func startUiTimer() {
        uiTimer?.invalidate()
        uiTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            self.tick = AppTime.wallMs()
            self.onUiTick()
        }
    }

    func startHostKeepalive() {
        keepaliveTimer?.invalidate()
        guard host else { return }
        keepaliveTimer = Timer.scheduledTimer(withTimeInterval: 8, repeats: true) { [weak self] _ in
            guard let self = self, self.host, self.activeSession,
                  var snapshot = self.lobby,
                  snapshot.state == LobbySnapshot.stateLobby else { return }
            snapshot.updatedAt = AppTime.wallMs()
            self.lobby = snapshot
            self.publishLobby(snapshot, retained: true)
        }
    }

    func stopHostKeepalive() {
        keepaliveTimer?.invalidate()
        keepaliveTimer = nil
    }

    func stopGameTimers() {
        heartbeatTimer?.invalidate()
        heartbeatTimer = nil
        pingTimer?.invalidate()
        pingTimer = nil
        hostEndTimer?.invalidate()
        hostEndTimer = nil
        iceWatchTimer?.invalidate()
        iceWatchTimer = nil
    }

    func stopAllTimers() {
        connectionTimeout?.invalidate()
        connectionTimeout = nil
        joinTimeoutTimer?.invalidate()
        joinTimeoutTimer = nil
        heartbeatTimer?.invalidate()
        heartbeatTimer = nil
        pingTimer?.invalidate()
        pingTimer = nil
        hostEndTimer?.invalidate()
        hostEndTimer = nil
        iceWatchTimer?.invalidate()
        iceWatchTimer = nil
        keepaliveTimer?.invalidate()
        keepaliveTimer = nil
        hidePhaseTimer?.invalidate()
        hidePhaseTimer = nil
        zoneWatchTimer?.invalidate()
        zoneWatchTimer = nil
        pingWatchTimer?.invalidate()
        pingWatchTimer = nil
        meetupWatchTimer?.invalidate()
        meetupWatchTimer = nil
        uiTimer?.invalidate()
        uiTimer = nil
    }

    // MARK: - One-second housekeeping

    func onUiTick() {
        guard let rt = runtime else {
            meetupActive = false
            meetupRemainingMs = 0
            return
        }
        if rt.meetupActive && !rt.isMeetupActive {
            rt.clearMeetup()
            stopMeetupRuntime()
            notifyPlayersChanged()
        }
        meetupActive = rt.isMeetupActive
        meetupRemainingMs = rt.meetupRemainingMs
        if !rt.ended && !rt.inHidePhase && !rt.isMeetupActive {
            updateOwnZoneState(rt)
        }
        if host && !rt.ended && rt.elapsedMs >= rt.hidePhaseMs + rt.durationMs {
            finishHostTimeUp()
        } else if !rt.ended && rt.elapsedMs > rt.hidePhaseMs + rt.durationMs + 10_000 {
            finishLocalTimeout(rt)
        }
    }

    private func finishLocalTimeout(_ rt: GameRuntime) {
        guard !rt.ended else { return }
        let reason = timeoutReason(rt.lobby.settings)
        let winner = computeLocalWinner(rt.lobby.settings)
        rt.ended = true
        rt.endReason = reason
        rt.winner = winner
        if var snapshot = lobby {
            snapshot.state = LobbySnapshot.stateEnded
            snapshot.updatedAt = AppTime.wallMs()
            lobby = snapshot
        }
        stopHostTimers()
        stopHeartbeat()
        stopPhaseWatchers()
        stopMeetupWatch()
        _ = finalizeReplay(reason: reason, winner: winner)
        notifyGameEnded(reason: reason, winner: winner)
    }

    func timeoutReason(_ settings: GameSettings) -> String {
        if settings.isZombie { return "ZEIT_ZOMBIE" }
        if settings.isIce { return "ZEIT_EIS" }
        if settings.isAssassin { return "ZEIT_ATTENTAETER" }
        return "ZEIT"
    }

    func computeLocalWinner(_ settings: GameSettings) -> String {
        var aliveSeekers = 0
        var aliveHiders = 0
        var aliveSurvivors = 0
        var aliveZombies = 0
        var activeHiders = 0
        var aliveAssassins = 0
        var leadingAssassin = ""
        var bestKills = -1
        for player in players where player.alive {
            if player.isSeeker { aliveSeekers += 1 }
            if player.isHider {
                aliveHiders += 1
                if !player.infected { aliveSurvivors += 1 }
                if !player.frozen { activeHiders += 1 }
            }
            if player.isZombie { aliveZombies += 1 }
            if player.isAssassin {
                aliveAssassins += 1
                if player.kills > bestKills
                    || (player.kills == bestKills && player.id < leadingAssassin) {
                    bestKills = player.kills
                    leadingAssassin = player.id
                }
            }
        }
        if settings.isZombie {
            if aliveZombies == 0 { return "SURVIVORS" }
            return aliveSurvivors == 0 ? "ZOMBIES" : "SURVIVORS"
        }
        if settings.isIce {
            if aliveSeekers == 0 { return "HIDERS" }
            return activeHiders == 0 ? "ICE" : "HIDERS"
        }
        if settings.isAssassin {
            return leadingAssassin.isEmpty ? "" : "ASSASSIN:" + leadingAssassin
        }
        if aliveSeekers == 0 { return "HIDERS" }
        if aliveHiders == 0 { return "SEEKER" }
        return "HIDERS"
    }

    func updateOwnZoneState(_ rt: GameRuntime) {
        guard let me = livePlayers[playerId], me.alive, let loc = lastLocation,
              lastLocationAtMs > 0, AppTime.nowMs() - lastLocationAtMs <= 25_000 else {
            outsideSinceMs = 0
            zoneWarningSeconds = 0
            return
        }
        let frame = rt.zoneFrame
        let distance = Geo.distance(loc.lat, loc.lng, frame.current.lat, frame.current.lng)
        let tolerance = min(22.0, max(6.0, loc.accuracy * 0.5))
        if distance > Double(frame.current.radiusMeters) + tolerance {
            let now = AppTime.nowMs()
            if outsideSinceMs <= 0 { outsideSinceMs = now }
            let outsideFor = (now - outsideSinceMs) / 1000
            let grace = Int64(max(5, rt.lobby.settings.graceSeconds))
            zoneWarningSeconds = Int(max(0, grace - outsideFor))
            if outsideFor >= grace {
                _ = eliminateSelfByZone()
            }
        } else {
            outsideSinceMs = 0
            zoneWarningSeconds = 0
        }
    }

    // MARK: - Location

    func updateLocation(lat: Double, lng: Double, accuracy: Double) {
        lastLocation = (lat, lng, accuracy)
        lastLocationAtMs = AppTime.nowMs()
        locationTick += 1
        guard let rt = runtime, !rt.ended else { return }
        let point = LocationPoint(lat: lat, lng: lng, accuracy: accuracy, elapsedMs: AppTime.nowMs())
        trackDistance(point)
        recordReplaySample(playerId, rt.elapsedMs, lat, lng)
    }

    // MARK: - Distance statistics

    func resetRoundStats() {
        roundDistanceMeters = 0
        pendingStatDistance = 0
        lastStatsSaveElapsed = AppTime.nowMs()
        distanceAnchor = nil
        statsFlushed = false
    }

    func trackDistance(_ point: LocationPoint) {
        if statsFlushed || point.accuracy > 60 { return }
        guard let anchor = distanceAnchor else {
            distanceAnchor = point
            return
        }
        let gapMs = point.elapsedMs - anchor.elapsedMs
        if gapMs <= 0 {
            distanceAnchor = point
            return
        }
        let delta = Geo.distance(anchor.lat, anchor.lng, point.lat, point.lng)
        if gapMs > 30_000 || delta / (Double(gapMs) / 1000.0) > 10.0 {
            distanceAnchor = point
            return
        }
        if delta < 2.0 { return }
        roundDistanceMeters += delta
        pendingStatDistance += delta
        distanceAnchor = point
        let now = AppTime.nowMs()
        if now - lastStatsSaveElapsed < 5000 { return }
        lastStatsSaveElapsed = now
        let saveNow = pendingStatDistance
        pendingStatDistance = 0
        PlayerStats.addDistance(saveNow)
    }

    func flushRoundStats() {
        if statsFlushed { return }
        statsFlushed = true
        let saveNow = pendingStatDistance
        pendingStatDistance = 0
        PlayerStats.addDistance(saveNow)
    }

    // MARK: - Replay

    func startReplay(_ snapshot: LobbySnapshot, _ rt: GameRuntime) {
        let recording = GameReplay()
        recording.id = "replay-\(AppTime.wallMs())-\(Int.random(in: 1000...9999))"
        recording.gameId = snapshot.gameId
        recording.code = snapshot.code
        recording.startedAt = rt.startedWallMs
        recording.centerLat = rt.centerLat
        recording.centerLng = rt.centerLng
        recording.initialRadiusMeters = snapshot.settings.initialRadiusMeters
        recording.shrinkMetersPerMinute = snapshot.settings.shrinkMetersPerMinute
        recording.hidePhaseMs = rt.hidePhaseMs
        recording.roundDurationMs = snapshot.settings.roundDurationMs
        recording.mode = snapshot.settings.mode
        recording.zoneSeed = rt.zoneGeometry.seed
        for p in snapshot.players {
            recording.addPlayer(p.id, p.name, p.role)
        }
        if let location = lastLocation {
            recording.addSample(playerId, rt.elapsedMs, location.lat, location.lng)
        }
        replay = recording
        replayId = ""
        replaySaved = false
    }

    func recordReplaySample(_ pid: String, _ elapsedMs: Int64, _ lat: Double, _ lng: Double) {
        replay?.addSample(pid, elapsedMs, lat, lng)
    }

    @discardableResult
    func finalizeReplay(reason: String, winner: String) -> String {
        flushRoundStats()
        if replaySaved { return replayId }
        guard let recording = replay else { return "" }
        if !recording.hasData {
            replaySaved = true
            return ""
        }
        let elapsed = runtime?.elapsedMs ?? 0
        recording.durationMs = max(1000, max(elapsed, recording.maxSampleTime))
        recording.endedAt = AppTime.wallMs()
        if recording.startedAt <= 0 {
            recording.startedAt = recording.endedAt - recording.durationMs
        }
        recording.endReason = reason
        recording.winner = winner
        let saved = ReplayStore.save(recording)
        replayId = saved
        if !saved.isEmpty { replaySaved = true }
        return saved
    }

    @discardableResult
    func ensureReplaySaved(reason: String, winner: String) -> String {
        return finalizeReplay(reason: reason, winner: winner)
    }

    var hasReplayData: Bool {
        return replay?.hasData ?? false
    }

    // MARK: - Shop

    func resetShopState() {
        shopAliveAccumMs = 0
        shopCoinsSpent = 0
        shopLastTickElapsed = AppTime.nowMs()
        shopGhostUntilHuntMs = [:]
        shopRadarUntilHuntMs = [:]
        shopDecoys = [:]
        iceThawHoldStart = [:]
    }

    func updateSurvivalCoins() {
        let now = AppTime.nowMs()
        let last = shopLastTickElapsed
        shopLastTickElapsed = now
        guard let rt = runtime, !rt.ended, let me = me, me.alive, last > 0 else { return }
        let delta = now - last
        if delta > 0 { shopAliveAccumMs += delta }
    }

    var coinsEarned: Int {
        updateSurvivalCoins()
        return Int(shopAliveAccumMs / Int64(ShopCatalog.secondsPerCoin * 1000))
    }

    var coinBalance: Int {
        updateSurvivalCoins()
        let earned = Int(shopAliveAccumMs / Int64(ShopCatalog.secondsPerCoin * 1000))
        return max(0, earned - shopCoinsSpent)
    }

    var myGhostRemainingMs: Int64 {
        guard let rt = runtime, !rt.ended else { return 0 }
        let hunt = rt.huntingElapsedMs
        guard let until = shopGhostUntilHuntMs[playerId] else { return 0 }
        return max(0, until - hunt)
    }

    var radarRemainingMs: Int64 {
        guard let rt = runtime, !rt.ended, canUseRevealRole() else { return 0 }
        let hunt = rt.huntingElapsedMs
        guard let until = shopRadarUntilHuntMs[playerId] else { return 0 }
        return max(0, until - hunt)
    }

    func canUseRevealRole() -> Bool {
        guard let rt = runtime, let me = me, me.alive else { return false }
        let settings = rt.lobby.settings
        if settings.isZombie { return me.isZombie }
        if settings.isAssassin { return me.isAssassin }
        return me.isSeeker
    }

    func isRadarRevealing(_ p: Player?) -> Bool {
        guard let p = p, isRadarActive, let rt = runtime else { return false }
        let settings = rt.lobby.settings
        if settings.isZombie {
            return p.isHider && !p.infected
        }
        if settings.isAssassin {
            if let me = me, p.id == me.targetId { return true }
            return !settings.assassinTargetPingOnly
        }
        return p.isHider
    }

    var isZombieSenseActive: Bool {
        guard let rt = runtime, !rt.ended, !rt.inHidePhase, let me = me,
              me.alive, me.isZombie, rt.lobby.settings.isZombie else { return false }
        let interval = Int64(max(15, rt.lobby.settings.zombieSenseIntervalSeconds)) * 1000
        let phase = rt.huntingElapsedMs % interval
        return phase < 4000
    }

    var isRadarActive: Bool { radarRemainingMs > 0 }

    var myDecoyRemainingMs: Int64 {
        guard let rt = runtime, !rt.ended else { return 0 }
        let hunt = rt.huntingElapsedMs
        var remaining: Int64 = 0
        for decoy in shopDecoys.values where decoy.ownerId == playerId && decoy.untilHuntMs > hunt {
            remaining = max(remaining, decoy.untilHuntMs - hunt)
        }
        return remaining
    }

    func activeDecoyMarkers() -> [DecoyMarker] {
        guard let rt = runtime, !rt.ended else { return [] }
        let hunt = rt.huntingElapsedMs
        let expired = shopDecoys.compactMap { $0.value.untilHuntMs <= hunt ? $0.key : nil }
        for id in expired {
            shopDecoys.removeValue(forKey: id)
        }
        return shopDecoys.values.map { $0.copy() }
    }

    func isValidCoordinate(_ lat: Double, _ lng: Double) -> Bool {
        return !lat.isNaN && !lng.isNaN && abs(lat) <= 90.0 && abs(lng) <= 180.0
            && !(lat == 0.0 && lng == 0.0)
    }

    func addDecoyLocked(_ id: String, _ ownerId: String, _ ownerName: String,
                                _ lat: Double, _ lng: Double, _ untilHuntMs: Int64) {
        var decoy = DecoyMarker()
        decoy.id = id
        decoy.ownerId = ownerId
        decoy.ownerName = ownerName
        decoy.lat = lat
        decoy.lng = lng
        decoy.untilHuntMs = untilHuntMs
        shopDecoys[id] = decoy
    }

    func isPlayerGhosted(_ id: String, _ huntElapsedMs: Int64) -> Bool {
        guard let until = shopGhostUntilHuntMs[id] else { return false }
        return until > huntElapsedMs
    }

    func shopSuccessMessage(_ item: ShopCatalog.Item) -> String {
        if ShopCatalog.isDecoy(item) {
            if item.id == ShopCatalog.itemZombieDecoy { return L10n.t("shop_zombie_decoy_placed") }
            if item.id == ShopCatalog.itemAssassinTrack { return L10n.t("shop_assassin_track_placed") }
            if item.id == ShopCatalog.itemIceDecoy { return L10n.t("shop_ice_decoy_placed") }
            return L10n.t("shop_decoy_placed")
        }
        if ShopCatalog.isGhost(item) {
            if item.id == ShopCatalog.itemZombieCamo { return L10n.t("shop_zombie_camo_active") }
            if item.id == ShopCatalog.itemAssassinShadow { return L10n.t("shop_assassin_shadow_active") }
            return L10n.t("shop_ghost_active_message")
        }
        if item.id == ShopCatalog.itemZombieSense { return L10n.t("shop_zombie_sense_active") }
        if item.id == ShopCatalog.itemAssassinRadar { return L10n.t("shop_assassin_target_radar_active") }
        if item.id == ShopCatalog.itemIceThermal { return L10n.t("shop_ice_thermal_active") }
        return L10n.t("shop_radar_active_message")
    }

    func buyShopItem(_ itemId: String, lat: Double = .nan, lng: Double = .nan) -> ShopResult {
        let item = ShopCatalog.find(itemId)
        guard let rt = runtime, !rt.ended else {
            return ShopResult(success: false, message: L10n.t("shop_error_round_over"))
        }
        let settings = rt.lobby.settings
        guard settings.shopEnabled else {
            return ShopResult(success: false, message: L10n.t("shop_error_disabled"))
        }
        if rt.inHidePhase {
            return ShopResult(success: false, message: L10n.t("shop_error_not_started"))
        }
        guard let item = item, ShopCatalog.itemsFor(settings).contains(item) else {
            return ShopResult(success: false, message: L10n.t("shop_error_unknown_item"))
        }
        guard connected else {
            return ShopResult(success: false, message: L10n.t("shop_error_no_connection"))
        }
        guard let me = me, me.alive else {
            return ShopResult(success: false, message: L10n.t("shop_error_out"))
        }
        let tea = ShopCatalog.isThaw(item)
        if me.frozen && !tea {
            return ShopResult(success: false, message: L10n.t("shop_error_frozen"))
        }
        if tea && !me.frozen {
            return ShopResult(success: false, message: L10n.t("shop_error_tea_not_frozen"))
        }
        if !ShopCatalog.canUse(item, me) {
            return ShopResult(success: false, message: L10n.t(ShopCatalog.roleLabelKey(item)))
        }
        if ShopCatalog.isDecoy(item) && !isValidCoordinate(lat, lng) {
            return ShopResult(success: false, message: L10n.t("shop_error_decoy_tap"))
        }
        updateSurvivalCoins()
        let hunt = rt.huntingElapsedMs
        let price = ShopCatalog.priceFor(settings, item)
        let effectId = UUID().uuidString
        var untilHuntMs: Int64 = 0

        let balance = Int(shopAliveAccumMs / Int64(ShopCatalog.secondsPerCoin * 1000)) - shopCoinsSpent
        if balance < price {
            return ShopResult(success: false,
                              message: L10n.t("shop_error_coins", price, max(0, balance)))
        }
        if ShopCatalog.isGhost(item) {
            if let active = shopGhostUntilHuntMs[playerId], active > hunt {
                return ShopResult(success: false, message: L10n.t("shop_error_ghost_active"))
            }
            let interval = Int64(max(10, settings.pingIntervalSeconds)) * 1000
            let nextPing = ((hunt / interval) + 1) * interval
            untilHuntMs = nextPing + 2000
        } else if ShopCatalog.isRadar(item) {
            if let active = shopRadarUntilHuntMs[playerId], active > hunt {
                return ShopResult(success: false, message: L10n.t("shop_error_radar_active"))
            }
            untilHuntMs = hunt + 10_000
        } else if ShopCatalog.isDecoy(item) {
            untilHuntMs = hunt + 45_000
        }
        shopCoinsSpent += price
        if ShopCatalog.isDecoy(item) {
            addDecoyLocked(effectId, playerId, me.name, lat, lng, untilHuntMs)
        } else if ShopCatalog.isGhost(item) {
            shopGhostUntilHuntMs[playerId] = untilHuntMs
        } else if ShopCatalog.isRadar(item) {
            shopRadarUntilHuntMs[playerId] = untilHuntMs
        }

        if tea {
            if var p = livePlayers[playerId] {
                p.frozen = false
                p.frozenSinceHuntMs = 0
                livePlayers[playerId] = p
            }
            iceThawHoldStart.removeValue(forKey: playerId)
            publishEvent("THAW", extra: ["victimId": playerId, "byId": playerId])
            notifyPlayersChanged()
            notifyShopChanged()
            return ShopResult(success: true, message: L10n.t("shop_tea_thawed"))
        }

        var extra: [String: Any] = [
            "item": item.id,
            "effectId": effectId,
            "untilHuntMs": untilHuntMs
        ]
        if ShopCatalog.isDecoy(item) {
            extra["lat"] = lat
            extra["lng"] = lng
        }
        publishEvent("SHOP", extra: extra)
        notifyShopChanged()
        return ShopResult(success: true, message: shopSuccessMessage(item))
    }

    func handleShopUse(_ sender: String, _ o: [String: Any]) {
        guard let rt = runtime, !rt.ended, !sender.isEmpty, sender != playerId,
              rt.lobby.settings.shopEnabled else { return }
        let settings = rt.lobby.settings
        guard let item = ShopCatalog.find(o.str("item")),
              ShopCatalog.itemsFor(settings).contains(item),
              !ShopCatalog.isThaw(item) else { return }
        guard let owner = livePlayers[sender], owner.alive, !owner.frozen,
              ShopCatalog.canUse(item, owner) else { return }
        let hunt = rt.huntingElapsedMs
        var untilHuntMs = o.int64("untilHuntMs", 0)
        if untilHuntMs <= hunt { return }
        let effectId = o.str("effectId", sender + "-" + String(o.int64("ts", 0)))
        if ShopCatalog.isDecoy(item) {
            let lat = o.dbl("lat", .nan)
            let lng = o.dbl("lng", .nan)
            if !isValidCoordinate(lat, lng) { return }
            untilHuntMs = min(untilHuntMs, hunt + 45_000 + 5000)
            addDecoyLocked(effectId, sender, owner.name, lat, lng, untilHuntMs)
        } else if ShopCatalog.isGhost(item) {
            shopGhostUntilHuntMs[sender] = untilHuntMs
        } else if ShopCatalog.isRadar(item) {
            shopRadarUntilHuntMs[sender] = untilHuntMs
        }
        notifyShopChanged()
    }

    // MARK: - Chat

    func sendChat(_ rawText: String, scope: String) -> Bool {
        guard runtime != nil, let me = me, connected else { return false }
        var text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { return false }
        if text.count > 300 { text = String(text.prefix(300)) }
        var message = ChatMessage()
        message.id = UUID().uuidString
        message.senderId = playerId
        message.senderName = me.name
        message.role = me.teamKey
        message.scope = scope == ChatMessage.scopeTeam ? ChatMessage.scopeTeam : ChatMessage.scopeAll
        message.text = text
        message.timestamp = AppTime.wallMs()
        addChat(message)
        publishEvent("CHAT", extra: [
            "msgId": message.id,
            "name": message.senderName,
            "role": message.role,
            "scope": message.scope,
            "text": message.text
        ])
        return true
    }

    func addChat(_ message: ChatMessage) {
        if message.id.isEmpty { return }
        if chatIds.contains(message.id) { return }
        chatIds.insert(message.id)
        chatMessages.append(message)
        while chatMessages.count > 200 {
            let removed = chatMessages.removeFirst()
            chatIds.remove(removed.id)
        }
    }

    func resetChat() {
        chatMessages = []
        chatIds = []
    }

    // MARK: - Match helpers

    func resetPlayerForRound(_ player: inout Player) {
        player.alive = true
        player.connected = true
        player.eliminatedReason = ""
        player.infected = false
        player.frozen = false
        player.kills = 0
        player.infectedAtHuntMs = 0
        player.frozenSinceHuntMs = 0
        player.hasLocation = false
        player.lastSeenElapsed = 0
        player.catchHash = ""
        player.targetId = ""
    }

    func generateCatchCodeIfNeeded() {
        guard let me = livePlayers[playerId], me.isHider else {
            myCatchCode = ""
            myCatchHash = ""
            return
        }
        myCatchCode = String(format: "%04d", 1000 + Int.random(in: 0..<9000))
        myCatchHash = Hash.sha256(myCatchCode + "|" + playerId)
    }

    func refreshPlayers() {
        var snapshot = livePlayers.values.map { player -> Player in
            var copy = player
            if let lobbyPlayer = lobby?.findPlayer(player.id) {
                copy.name = lobbyPlayer.name
                if !lobbyPlayer.role.isEmpty { copy.role = lobbyPlayer.role }
            }
            return copy
        }
        snapshot.sort { left, right in
            if left.id == playerId { return true }
            if right.id == playerId { return false }
            return left.name.localizedCaseInsensitiveCompare(right.name) == .orderedAscending
        }
        players = snapshot
    }

    func notifyPlayersChanged() {
        refreshPlayers()
        playersRevision += 1
        onPlayersChanged?()
    }

    func seedLiveFromLobby(_ snapshot: LobbySnapshot) {
        livePlayers = [:]
        for p in snapshot.players {
            livePlayers[p.id] = p
        }
    }

    func cleanName(_ raw: String?) -> String {
        let fallback = L10n.t("game_player_name_placeholder")
        let trimmed = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        var clean = trimmed.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        if clean.isEmpty { clean = fallback }
        return String(clean.prefix(20))
    }

    func randomCode() -> String {
        return String(format: "%04d", 1000 + Int.random(in: 0..<9000))
    }

    func fail(_ message: String) {
        errorMessage = message
        busy = false
        statusText = ""
    }

    func notifyError(_ message: String) {
        errorMessage = message
        onError?(message)
    }

    /// Adds the per-transport failure reasons to the generic connection error
    /// so a failed connection attempt can be diagnosed on the device.
    func connectionFailureMessage(_ key: String) -> String {
        let base = L10n.t(key)
        guard !lastConnectionDiagnostics.isEmpty else { return base }
        return base + "\n\n" + L10n.t("error_connection_detail", lastConnectionDiagnostics)
    }

    func notifyShopChanged() {
        shopRevision += 1
        onShopChanged?()
    }

    func notifyHuntStarted() {
        if huntStartNotified { return }
        huntStartNotified = true
        onHuntStarted?()
    }

    func winnerNotificationTitle(_ winner: String) -> String {
        if winner == "SEEKER" { return L10n.t("game_winner_seeker") }
        if winner == "HIDERS" { return L10n.t("game_winners_hiders") }
        if winner == "ZOMBIES" { return L10n.t("game_winner_zombies") }
        if winner == "SURVIVORS" { return L10n.t("game_winner_survivors") }
        if winner == "ICE" { return L10n.t("game_winner_ice_hunter") }
        if winner.hasPrefix("ASSASSIN:") {
            let id = String(winner.dropFirst("ASSASSIN:".count))
            let name = findPlayer(id)?.name ?? ""
            return L10n.t("game_winner_assassin", name.isEmpty ? "?" : name)
        }
        return L10n.t("replay_round_over")
    }

    func endNotificationText(_ reason: String, _ winner: String) -> String {
        switch reason {
        case "ALLE_RAUS": return L10n.t("replay_end_all_out")
        case "ZEIT": return L10n.t("replay_end_time")
        case "SUCHER_RAUS": return L10n.t("replay_end_seekers_out")
        case "HOST_BEENDET": return L10n.t("replay_end_host")
        case "HOST_VERLASSEN": return L10n.t("replay_end_host_left")
        case "ALLE_INFIZIERT": return L10n.t("end_all_infected")
        case "ZOMBIES_RAUS": return L10n.t("end_zombie_out")
        case "ALLE_EINGEFROREN": return L10n.t("end_all_frozen")
        case "LETZTER_ATTENTAETER": return L10n.t("end_last_assassin")
        case "ZEIT_ZOMBIE": return L10n.t(winner == "ZOMBIES" ? "end_time_zombies" : "end_time_survivors")
        case "ZEIT_EIS": return L10n.t(winner == "ICE" ? "end_time_ice" : "end_time_hiders_ice")
        case "ZEIT_ATTENTAETER": return L10n.t("end_time_assassin")
        default: return L10n.t("end_default")
        }
    }
}

// MARK: - MQTT transport

extension GameClient: CocoaMQTTDelegate {
    func connect(completion: @escaping (Bool) -> Void) {
        connectionTimeout?.invalidate()
        connectionTimeout = nil
        dropMQTT()
        connectToken += 1
        connectAttemptIndex = 0
        connectErrors = []
        lastConnectionDiagnostics = ""
        activeTransport = ""
        connectionCompletion = completion
        startConnectionAttempt(index: 0)
    }

    /// Tries the transports in order: MQTT over TLS (8883), secure WebSocket
    /// (8084) and finally plain MQTT (1883). Each attempt has its own timeout
    /// and failure reasons are collected for the error dialog.
    private func startConnectionAttempt(index: Int) {
        guard connectionCompletion != nil else { return }
        let transports = MQTTTransport.allCases
        guard index < transports.count else {
            finishConnectionAttempts()
            return
        }
        connectAttemptIndex = index
        let transport = transports[index]
        currentTransport = transport
        let compact = playerId.replacingOccurrences(of: "-", with: "")
        let clientId = "zj-" + String(compact.prefix(18)) + "-" + String(Int.random(in: 1000...9999))
        let client: CocoaMQTT
        switch transport {
        case .tls:
            client = CocoaMQTT(clientID: clientId, host: Self.brokerHost, port: 8883)
            client.enableSSL = true
        case .wss:
            let webSocket = CocoaMQTTWebSocket(uri: "/mqtt")
            webSocket.enableSSL = true
            client = CocoaMQTT(clientID: clientId, host: Self.brokerHost, port: 8084, socket: webSocket)
            client.enableSSL = true
        case .tcp:
            client = CocoaMQTT(clientID: clientId, host: Self.brokerHost, port: 1883)
            client.enableSSL = false
        }
        client.backgroundOnSocket = false
        client.cleanSession = true
        client.autoReconnect = false
        client.keepAlive = 30
        client.delegate = self
        mqtt = client
        connectionTimeout?.invalidate()
        connectionTimeout = Timer.scheduledTimer(withTimeInterval: 8, repeats: false) { [weak self, weak client] _ in
            guard let self = self, let client = client,
                  client === self.mqtt, self.connectAttemptIndex == index else { return }
            self.failCurrentConnectionAttempt(reason: "timeout")
        }
        if !client.connect() {
            failCurrentConnectionAttempt(reason: "start failed")
        }
    }

    private func failCurrentConnectionAttempt(reason: String) {
        connectionTimeout?.invalidate()
        connectionTimeout = nil
        let label = currentTransport.label
        let index = connectAttemptIndex
        connectErrors.append("\(label): \(reason)")
        let failed = mqtt
        mqtt = nil
        connected = false
        failed?.autoReconnect = false
        failed?.delegate = nil
        failed?.disconnect()
        guard connectionCompletion != nil else { return }
        if index + 1 < MQTTTransport.allCases.count {
            let token = connectToken
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                guard let self = self, token == self.connectToken,
                      self.connectionCompletion != nil else { return }
                self.startConnectionAttempt(index: index + 1)
            }
        } else {
            finishConnectionAttempts()
        }
    }

    private func finishConnectionAttempts() {
        connectionTimeout?.invalidate()
        connectionTimeout = nil
        lastConnectionDiagnostics = connectErrors.joined(separator: " · ")
        let pending = connectionCompletion
        connectionCompletion = nil
        pending?(false)
    }

    /// Drops the current client immediately without triggering another
    /// transport attempt. Late callbacks are ignored because `mqtt` is nil.
    private func dropMQTT() {
        let client = mqtt
        mqtt = nil
        connected = false
        client?.autoReconnect = false
        client?.delegate = nil
        client?.disconnect()
    }

    private static func describeConnectionError(_ error: Error?) -> String {
        guard let error = error as NSError? else { return "disconnected" }
        var text = "\(error.domain) \(error.code)"
        let description = error.localizedDescription
        if !description.isEmpty, description.count <= 60 {
            text += ": \(description)"
        }
        return text
    }

    func subscribe(_ topic: String) {
        subscriptions.insert(topic)
        mqtt?.subscribe(topic, qos: .qos1)
    }

    func publishRaw(_ topic: String, _ object: [String: Any], retained: Bool, qos: CocoaMQTTQoS) {
        guard connected, let client = mqtt, client.connState == .connected else { return }
        _ = client.publish(topic, withString: JSON.encode(object), qos: qos, retained: retained)
    }

    func publishLobby(_ snapshot: LobbySnapshot, retained: Bool) {
        var copy = snapshot
        copy.updatedAt = AppTime.wallMs()
        if host { lobby = copy }
        publishRaw(lobbyTopic, copy.json, retained: retained, qos: .qos1)
    }

    func baseEvent(_ type: String) -> [String: Any] {
        return ["type": type, "pid": playerId, "ts": AppTime.wallMs()]
    }

    func publishEvent(_ type: String, extra: [String: Any] = [:], qos: CocoaMQTTQoS = .qos1) {
        var event = baseEvent(type)
        for (key, value) in extra { event[key] = value }
        publishRaw(eventTopic, event, retained: false, qos: qos)
    }

    func disconnectQuietly() {
        abortConnectionAttempts()
        retireMQTT()
    }

    /// Keeps the socket alive briefly so the last QoS 1 events (END /
    /// LOBBY_CLOSED / LEAVE) can be acknowledged before the app leaves.
    func retireMQTT() {
        let client = mqtt
        mqtt = nil
        connected = false
        client?.autoReconnect = false
        guard let client = client else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            client.delegate = nil
            client.disconnect()
        }
    }

    private func abortConnectionAttempts() {
        connectToken += 1
        connectionTimeout?.invalidate()
        connectionTimeout = nil
        connectionCompletion = nil
        connectErrors = []
    }

    func mqtt(_ mqtt: CocoaMQTT, didConnectAck ack: CocoaMQTTConnAck) {
        DispatchQueue.main.async { [weak self, weak mqtt] in
            guard let self = self, let mqtt = mqtt, mqtt === self.mqtt else { return }
            if ack == .accept {
                self.connected = true
                self.connectionTimeout?.invalidate()
                self.connectionTimeout = nil
                self.activeTransport = self.currentTransport.label
                mqtt.autoReconnect = true
                mqtt.autoReconnectTimeInterval = 2
                mqtt.maxAutoReconnectTimeInterval = 30
                if let completion = self.connectionCompletion {
                    self.connectionCompletion = nil
                    self.connectErrors = []
                    completion(true)
                } else {
                    for topic in self.subscriptions { mqtt.subscribe(topic, qos: .qos1) }
                    if self.host, let snapshot = self.lobby, snapshot.state == LobbySnapshot.stateLobby {
                        self.publishLobby(snapshot, retained: true)
                    }
                    self.publishHeartbeat()
                }
            } else if self.connectionCompletion != nil {
                self.connected = false
                self.failCurrentConnectionAttempt(reason: "CONNACK \(ack)")
            }
        }
    }

    func mqtt(_ mqtt: CocoaMQTT, didPublishMessage message: CocoaMQTTMessage, id: UInt16) {}

    func mqtt(_ mqtt: CocoaMQTT, didPublishAck id: UInt16) {}

    func mqtt(_ mqtt: CocoaMQTT, didReceiveMessage message: CocoaMQTTMessage, id: UInt16) {
        DispatchQueue.main.async { [weak self, weak mqtt] in
            guard let self = self, let mqtt = mqtt, mqtt === self.mqtt, let text = message.string else { return }
            if message.topic == self.lobbyTopic {
                self.handleLobbyPayload(text)
            } else if message.topic == self.eventTopic {
                self.handleEventPayload(text)
            }
        }
    }

    func mqtt(_ mqtt: CocoaMQTT, didSubscribeTopics success: NSDictionary, failed: [String]) {}

    func mqtt(_ mqtt: CocoaMQTT, didUnsubscribeTopics topics: [String]) {}

    func mqttDidPing(_ mqtt: CocoaMQTT) {}

    func mqttDidReceivePong(_ mqtt: CocoaMQTT) {}

    func mqttDidDisconnect(_ mqtt: CocoaMQTT, withError err: Error?) {
        DispatchQueue.main.async { [weak self, weak mqtt] in
            guard let self = self, let mqtt = mqtt, mqtt === self.mqtt else { return }
            self.connected = false
            if self.connectionCompletion != nil {
                self.failCurrentConnectionAttempt(reason: Self.describeConnectionError(err))
            }
        }
    }
}
