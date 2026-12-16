import Foundation
import Combine
import CocoaMQTT

enum AppScreen: Equatable {
    case home
    case lobby
    case game
}

struct ChatDraft {
    var text = ""
    var teamOnly = false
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

    // MARK: Session state
    let playerId = UUID().uuidString
    var myName = ""
    var code = ""
    var gameId = ""
    var runtime: GameRuntime?
    var livePlayers: [String: Player] = [:]
    var myCatchHash = ""
    var lastLocation: (lat: Double, lng: Double, accuracy: Double)?
    var joinRequested = false
    var admitted = false
    var activeSession = false
    var host = false
    var destroying = false

    var mqtt: CocoaMQTT?
    var subscriptions: Set<String> = []
    var connectionCompletion: ((Bool) -> Void)?
    var connectionTimeout: Timer?
    var heartbeatTimer: Timer?
    var pingTimer: Timer?
    var keepaliveTimer: Timer?
    var uiTimer: Timer?
    var outsideSinceMs: Int64 = 0
    var chatIds: Set<String> = []
    var iceHoldStart: [String: Int64] = [:]
    var lastPingAtMs: Int64 = 0

    // MARK: Topic names
    var lobbyTopic: String { "zonenjagd/v1/lobby/" + code }
    var eventTopic: String { "zonenjagd/v1/game/" + gameId + "/events" }

    var me: Player? {
        if let p = livePlayers[playerId] { return p }
        return lobby?.findPlayer(playerId)
    }

    var isTeamLiveActive: Bool {
        (runtime?.lobby.settings.teamLive ?? lobby?.settings.teamLive ?? false)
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

    // MARK: - Lifecycle

    override init() {
        super.init()
        startUiTimer()
    }

    deinit {
        uiTimer?.invalidate()
    }

    func resetToHome() {
        stopAllTimers()
        retireMQTT()
        phase = .home
        lobby = nil
        players = []
        pingSnapshot = []
        chatMessages = []
        chatIds = []
        runtime = nil
        livePlayers = [:]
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
        iceHoldStart = [:]
        lastPingAtMs = 0
        subscriptions = []
        connectionCompletion = nil
        startUiTimer()
    }

    // MARK: - Session creation

    func createGame(playerName: String, settings: GameSettings) {
        resetToHome()
        let name = cleanName(playerName)
        guard !name.isEmpty else {
            fail(L10n.t("error_name_required"))
            return
        }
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

        connect { ok in
            guard ok else {
                self.busy = false
                self.fail(L10n.t("error_connection"))
                return
            }
            self.subscribe(self.eventTopic)
            self.publishLobby(snapshot, retained: true)
            self.activeSession = true
            self.startHostKeepalive()
            self.busy = false
            self.phase = .lobby
            self.statusText = ""
        }
    }

    func joinGame(playerName: String, code rawCode: String) {
        resetToHome()
        let name = cleanName(playerName)
        let trimmed = rawCode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            fail(L10n.t("error_name_required"))
            return
        }
        guard trimmed.count == 4, Int(trimmed) != nil else {
            fail(L10n.t("error_code_invalid"))
            return
        }
        host = false
        isHost = false
        myName = name
        code = trimmed
        busy = true
        statusText = L10n.t("status_connecting")
        connect { ok in
            guard ok else {
                self.busy = false
                self.fail(L10n.t("error_connection_join"))
                return
            }
            self.subscribe(self.lobbyTopic)
            self.startJoinTimeout()
        }
    }

    var joinTimeoutTimer: Timer?

    func startJoinTimeout() {
        joinTimeoutTimer?.invalidate()
        joinTimeoutTimer = Timer.scheduledTimer(withTimeInterval: 20, repeats: false) { [weak self] _ in
            guard let self = self, !self.admitted else { return }
            self.busy = false
            self.fail(L10n.t("error_lobby_not_found"))
            self.disconnectQuietly()
            self.phase = .home
        }
    }

    // MARK: - Lobby actions

    func toggleSeeker(_ id: String) {
        guard host, var snapshot = lobby, snapshot.state == LobbySnapshot.stateLobby else { return }
        var ids = snapshot.seekerIds
        if let index = ids.firstIndex(of: id) {
            ids.remove(at: index)
        } else if ids.count < max(1, snapshot.players.count - 1) {
            ids.append(id)
        }
        snapshot.seekerIds = ids
        snapshot.seekerMode = ids.isEmpty ? "RANDOM" : "PLAYER"
        snapshot.updatedAt = AppTime.wallMs()
        lobby = snapshot
        publishLobby(snapshot, retained: true)
    }

    func updateLobbySettings(_ settings: GameSettings) {
        guard host, var snapshot = lobby, snapshot.state == LobbySnapshot.stateLobby else { return }
        snapshot.settings = settings
        snapshot.updatedAt = AppTime.wallMs()
        lobby = snapshot
        publishLobby(snapshot, retained: true)
    }

    func startGame() {
        guard host, var snapshot = lobby, snapshot.state == LobbySnapshot.stateLobby else { return }
        guard snapshot.players.count >= 2 else {
            fail(L10n.t("error_need_second_player"))
            return
        }
        guard let location = lastLocation else {
            fail(L10n.t("error_gps_missing_join"))
            return
        }
        let settings = snapshot.settings
        switch settings.mode {
        case GameSettings.modeAssassin:
            for index in snapshot.players.indices {
                snapshot.players[index].role = "ASSASSIN"
                resetPlayerForRound(&snapshot.players[index])
                snapshot.players[index].targetId = ""
            }
            assignAssassinTargets(&snapshot.players)
            snapshot.seekerMode = "RANDOM"
            snapshot.seekerIds = []
        default:
            var chosen = snapshot.seekerIds.filter { id in snapshot.players.contains { $0.id == id } }
            while chosen.count > max(1, snapshot.players.count - 1) {
                chosen.removeLast()
            }
            if chosen.isEmpty {
                let randomIndex = Int.random(in: 0..<snapshot.players.count)
                chosen = [snapshot.players[randomIndex].id]
            }
            for index in snapshot.players.indices {
                snapshot.players[index].role = chosen.contains(snapshot.players[index].id) ? "SEEKER" : "HIDER"
                resetPlayerForRound(&snapshot.players[index])
                snapshot.players[index].targetId = ""
            }
            snapshot.seekerMode = "PLAYER"
            snapshot.seekerIds = chosen
        }
        snapshot.settings.mode = GameSettings.normalizeMode(settings.mode)
        snapshot.state = LobbySnapshot.stateRunning
        snapshot.updatedAt = AppTime.wallMs()
        lobby = snapshot

        livePlayers = [:]
        for p in snapshot.players { livePlayers[p.id] = p }
        generateCatchCodeIfNeeded()
        chatMessages = []
        chatIds = []
        pingSnapshot = []
        lastPingAtMs = 0
        outsideSinceMs = 0
        zoneWarningSeconds = 0
        iceHoldStart = [:]
        keepaliveTimer?.invalidate()
        keepaliveTimer = nil
        matchMeetup(active: false, endsAt: 0, starterId: "", starterName: "")
        let newRuntime = GameRuntime(lobby: snapshot, centerLat: location.lat,
                                     centerLng: location.lng, startedUptimeMs: AppTime.nowMs())
        runtime = newRuntime
        phase = .game
        publishLobby(snapshot, retained: true)
        publishEvent("START", extra: [
            "snapshot": snapshot.json,
            "centerLat": location.lat,
            "centerLng": location.lng
        ])
        startGameTimers()
    }

    func setCenterFromCurrentLocation() {
        guard host, var snapshot = lobby, snapshot.state == LobbySnapshot.stateLobby,
              let location = lastLocation else { return }
        snapshot.updatedAt = AppTime.wallMs()
        lobby = snapshot
        if !activeSession { return }
        _ = location
    }

    // MARK: - Leave

    func leaveSession() {
        let wasHost = host
        let wasRunning = runtime != nil && !(runtime?.ended ?? false)
        if activeSession, connected {
            if wasHost {
                if wasRunning {
                    finishHostGame(reason: "HOST_BEENDET", winner: "")
                } else {
                    if var snapshot = lobby {
                        snapshot.state = LobbySnapshot.stateEnded
                        snapshot.updatedAt = AppTime.wallMs()
                        lobby = snapshot
                        publishLobby(snapshot, retained: true)
                    }
                    publishEvent("LOBBY_CLOSED")
                }
            } else {
                publishEvent("LEAVE", extra: ["inGame": runtime != nil])
            }
        }
        resetToHome()
    }

    func endGameAsHost() {
        guard host else { return }
        finishHostGame(reason: "HOST_BEENDET", winner: "")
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
            guard let self = self, self.host, let snapshot = self.lobby,
                  snapshot.state == LobbySnapshot.stateLobby else { return }
            self.publishLobby(snapshot, retained: true)
        }
    }

    func startGameTimers() {
        heartbeatTimer?.invalidate()
        heartbeatTimer = Timer.scheduledTimer(withTimeInterval: 4, repeats: true) { [weak self] _ in
            self?.publishHeartbeat()
        }
        // Android publishes its first heartbeat right away so the live map and
        // teammate positions are available during the hide phase.
        publishHeartbeat()
        pingTimer?.invalidate()
        pingTimer = nil
        scheduleHostPing(first: true)
    }

    /// Host ping schedule: the first ping happens one interval after the hide
    /// phase, then once per interval. Every client also has a local fallback.
    func scheduleHostPing(first: Bool) {
        guard host, let rt = runtime, !rt.ended else { return }
        let intervalMs = Int64(max(10, rt.lobby.settings.pingIntervalSeconds)) * 1000
        let delayMs = first ? rt.hideRemainingMs + intervalMs : intervalMs
        let delay = max(0.2, Double(delayMs) / 1000.0)
        pingTimer?.invalidate()
        pingTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            guard let self = self, let current = self.runtime, !current.ended else { return }
            if current.inHidePhase {
                self.scheduleHostPing(first: true)
                return
            }
            self.publishEvent("PING", extra: ["radius": current.currentRadiusMeters])
            self.deliverPing()
            self.scheduleHostPing(first: false)
        }
    }

    func stopGameTimers() {
        heartbeatTimer?.invalidate()
        heartbeatTimer = nil
        pingTimer?.invalidate()
        pingTimer = nil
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
        keepaliveTimer?.invalidate()
        keepaliveTimer = nil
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
            meetupActive = false
            meetupRemainingMs = 0
            rt.clearMeetup()
            stopGameTimers()
            refreshPlayers()
        }
        meetupActive = rt.isMeetupActive
        meetupRemainingMs = rt.meetupRemainingMs
        if rt.isMeetupActive {
            return
        }
        if !rt.ended && !rt.inHidePhase {
            updateOwnZoneState(rt)
            if host && rt.lobby.settings.isIce {
                iceWatcher(rt)
            }
            let interval = Int64(max(10, rt.lobby.settings.pingIntervalSeconds)) * 1000
            let since = lastPingAtMs > 0 ? AppTime.nowMs() - lastPingAtMs : rt.huntingElapsedMs
            if since >= interval + 4000 {
                deliverPing()
            }
        }
        if host && !rt.ended && rt.elapsedMs >= rt.hidePhaseMs + rt.durationMs {
            finishHostTimeUp(rt)
        }
    }

    func updateOwnZoneState(_ rt: GameRuntime) {
        guard let me = livePlayers[playerId], me.alive,
              let loc = lastLocation else {
            outsideSinceMs = 0
            zoneWarningSeconds = 0
            return
        }
        let frame = rt.zoneFrame
        let distance = Geo.distance(loc.lat, loc.lng, frame.current.lat, frame.current.lng)
        let tolerance = min(22.0, max(6.0, loc.accuracy * 0.5))
        if distance > Double(frame.current.radiusMeters) + tolerance {
            if outsideSinceMs == 0 { outsideSinceMs = AppTime.nowMs() }
            let outsideFor = (AppTime.nowMs() - outsideSinceMs) / 1000
            let grace = Int64(max(5, rt.lobby.settings.graceSeconds))
            zoneWarningSeconds = Int(max(0, grace - outsideFor))
            if outsideFor >= grace {
                eliminateSelfByZone()
            }
        } else {
            outsideSinceMs = 0
            zoneWarningSeconds = 0
        }
    }

    func eliminateSelfByZone() {
        guard let rt = runtime, !rt.ended, !rt.inHidePhase else { return }
        guard var me = livePlayers[playerId], me.alive else { return }
        me.alive = false
        me.eliminatedReason = "ZONE"
        livePlayers[playerId] = me
        publishEvent("OUT", extra: ["victimId": playerId, "reason": "ZONE"])
        refreshPlayers()
        if host { hostCheckEnd() }
    }

    func publishHeartbeat() {
        guard connected, let rt = runtime else { return }
        if rt.ended && !rt.isMeetupActive { return }
        var event: [String: Any] = ["alive": livePlayers[playerId]?.alive ?? true]
        if let loc = lastLocation {
            event["lat"] = loc.lat
            event["lng"] = loc.lng
            event["acc"] = loc.accuracy
        }
        if !myCatchHash.isEmpty { event["hash"] = myCatchHash }
        if let me = livePlayers[playerId] {
            // Always send both flags explicitly. If a single catch/thaw event
            // is lost, the next heartbeat still corrects the remote state.
            event["infected"] = me.infected
            if me.infected { event["infectedAt"] = me.infectedAtHuntMs }
            event["frozen"] = me.frozen
            if me.frozen { event["frozenSince"] = me.frozenSinceHuntMs }
            if me.kills > 0 { event["kills"] = me.kills }
        }
        publishEvent("HB", extra: event, qos: .qos0)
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
        myCatchCode = String(format: "%04d", Int.random(in: 1000...9999))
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

    func seedLiveFromLobby(_ snapshot: LobbySnapshot) {
        for p in snapshot.players {
            var live = livePlayers[p.id] ?? p
            live.name = p.name
            live.role = p.role
            if p.role == "ASSASSIN" { live.role = p.role }
            if live.id.isEmpty { live.id = p.id }
            livePlayers[p.id] = live
        }
        refreshPlayers()
    }

    func cleanName(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return String(trimmed.prefix(20))
    }

    func randomCode() -> String {
        return String(format: "%04d", Int.random(in: 1000...9999))
    }

    func fail(_ message: String) {
        errorMessage = message
        busy = false
        statusText = ""
    }

    func updateLocation(lat: Double, lng: Double, accuracy: Double) {
        lastLocation = (lat, lng, accuracy)
        locationTick += 1
        if var me = livePlayers[playerId], !me.hasLocation {
            me.lat = lat
            me.lng = lng
            me.accuracy = accuracy
            me.hasLocation = true
            livePlayers[playerId] = me
        }
    }

    func matchMeetup(active: Bool, endsAt: Int64, starterId: String, starterName: String) {
        guard let rt = runtime else { return }
        if active {
            rt.meetupActive = true
            rt.meetupEndsAtWallMs = endsAt
            rt.meetupStarterId = starterId
            rt.meetupStarterName = starterName
            meetupActive = true
            startGameTimers()
        } else {
            rt.clearMeetup()
            meetupActive = false
            meetupRemainingMs = 0
            stopGameTimers()
        }
    }
}

// MARK: - MQTT

extension GameClient: CocoaMQTTDelegate {
    func connect(completion: @escaping (Bool) -> Void) {
        let compact = playerId.replacingOccurrences(of: "-", with: "")
        let clientId = "zj-" + String(compact.prefix(18)) + "-" + String(Int.random(in: 1000...9999))
        let client = CocoaMQTT(clientID: clientId, host: "broker.emqx.io", port: 8883)
        client.enableSSL = true
        client.cleanSession = true
        client.autoReconnect = true
        client.autoReconnectTimeInterval = 2
        client.maxAutoReconnectTimeInterval = 30
        client.keepAlive = 30
        client.delegate = self
        mqtt = client
        connectionCompletion = completion
        connectionTimeout?.invalidate()
        connectionTimeout = Timer.scheduledTimer(withTimeInterval: 15, repeats: false) { [weak self] _ in
            guard let self = self, self.connectionCompletion != nil else { return }
            let pending = self.connectionCompletion
            self.connectionCompletion = nil
            self.retireMQTT()
            pending?(false)
        }
        _ = client.connect()
    }

    func subscribe(_ topic: String) {
        subscriptions.insert(topic)
        mqtt?.subscribe(topic, qos: .qos1)
    }

    func publishRaw(_ topic: String, _ object: [String: Any], retained: Bool, qos: CocoaMQTTQoS) {
        guard let client = mqtt, client.connState == .connected else { return }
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

    func mqtt(_ mqtt: CocoaMQTT, didConnectAck ack: CocoaMQTTConnAck) {
        guard mqtt === self.mqtt else { return }
        if ack == .accept {
            connected = true
            connectionTimeout?.invalidate()
            connectionTimeout = nil
            if let completion = connectionCompletion {
                connectionCompletion = nil
                completion(true)
            } else {
                // Automatic reconnect: restore all topic subscriptions.
                for topic in subscriptions { mqtt.subscribe(topic, qos: .qos1) }
                if host, let snapshot = lobby, snapshot.state == LobbySnapshot.stateLobby {
                    publishLobby(snapshot, retained: true)
                }
                publishHeartbeat()
            }
        } else {
            connected = false
            let pending = connectionCompletion
            connectionCompletion = nil
            retireMQTT()
            pending?(false)
        }
    }

    func mqtt(_ mqtt: CocoaMQTT, didPublishMessage message: CocoaMQTTMessage, id: UInt16) {}

    func mqtt(_ mqtt: CocoaMQTT, didPublishAck id: UInt16) {}

    func mqtt(_ mqtt: CocoaMQTT, didReceiveMessage message: CocoaMQTTMessage, id: UInt16) {
        guard mqtt === self.mqtt, let text = message.string else { return }
        if message.topic == lobbyTopic {
            handleLobbyPayload(text)
        } else if message.topic == eventTopic {
            handleEventPayload(text)
        }
    }

    func mqtt(_ mqtt: CocoaMQTT, didSubscribeTopics success: NSDictionary, failed: [String]) {}

    func mqtt(_ mqtt: CocoaMQTT, didUnsubscribeTopics topics: [String]) {}

    func mqttDidPing(_ mqtt: CocoaMQTT) {}

    func mqttDidReceivePong(_ mqtt: CocoaMQTT) {}

    func mqttDidDisconnect(_ mqtt: CocoaMQTT, withError err: Error?) {
        guard mqtt === self.mqtt else { return }
        connected = false
        if connectionCompletion != nil {
            connectionTimeout?.invalidate()
            let pending = connectionCompletion
            connectionCompletion = nil
            retireMQTT()
            pending?(false)
        }
    }
}
