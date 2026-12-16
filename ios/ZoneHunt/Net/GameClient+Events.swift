import Foundation
import CocoaMQTT

extension GameClient {
    // MARK: - Retained lobby document

    func handleLobbyPayload(_ text: String) {
        guard let object = JSON.decode(text) else { return }
        let snapshot = LobbySnapshot.from(object)
        guard snapshot.code == code, !snapshot.gameId.isEmpty else { return }

        if !joinRequested {
            if snapshot.state != LobbySnapshot.stateLobby {
                busy = false
                fail(L10n.t("error_game_started"))
                disconnectQuietly()
                phase = .home
                return
            }
            if snapshot.updatedAt > 0 && AppTime.wallMs() - snapshot.updatedAt > 90_000 {
                busy = false
                fail(L10n.t("error_lobby_inactive"))
                disconnectQuietly()
                phase = .home
                return
            }
            gameId = snapshot.gameId
            lobby = snapshot
            joinRequested = true
            seedLiveFromLobby(snapshot)
            subscribe(eventTopic)
            publishEvent("JOIN", extra: ["name": myName])
            return
        }

        if !admitted {
            if snapshot.state == LobbySnapshot.stateLobby && snapshot.hasPlayer(playerId) {
                admitted = true
                joinTimeoutTimer?.invalidate()
                joinTimeoutTimer = nil
                lobby = snapshot
                seedLiveFromLobby(snapshot)
                busy = false
                phase = .lobby
                statusText = ""
                refreshPlayers()
            } else if snapshot.state == LobbySnapshot.stateRunning {
                busy = false
                fail(L10n.t("error_started_before_join"))
                disconnectQuietly()
                phase = .home
            } else if snapshot.state == LobbySnapshot.stateEnded {
                busy = false
                fail(L10n.t("error_lobby_closed"))
                disconnectQuietly()
                phase = .home
            }
            return
        }

        guard snapshot.state == LobbySnapshot.stateLobby else { return }
        lobby = snapshot
        isHost = snapshot.hostId == playerId
        seedLiveFromLobby(snapshot)
        refreshPlayers()
    }

    // MARK: - Event routing

    func handleEventPayload(_ text: String) {
        guard let o = JSON.decode(text), let type = o["type"] as? String else { return }
        let sender = o.str("pid")
        switch type {
        case "JOIN":
            handleJoinEvent(sender: sender, name: o.str("name", "Player"))
        case "LEAVE":
            handleLeaveEvent(sender: sender, inGame: o.boolean("inGame"))
        case "START":
            handleStartEvent(o)
        case "HB":
            handleHeartbeat(sender: sender, o: o)
        case "PING":
            deliverPing()
        case "CHAT":
            handleChatEvent(sender: sender, o: o)
        case "MEETUP":
            handleMeetupEvent(sender: sender, o: o)
        case "CATCH":
            if sender != playerId {
                applyCatch(sender: sender, victimId: o.str("victimId"),
                           sinceHuntMs: o.int64("sinceHuntMs"))
            }
        case "KILL":
            if sender != playerId {
                handleKillEvent(killerId: o.str("killerId", sender),
                                victimId: o.str("victimId"))
            }
        case "THAW":
            handleThawEvent(victimId: o.str("victimId"))
        case "TARGETS":
            handleTargetsEvent(o)
        case "OUT":
            handleOutEvent(victimId: o.str("victimId"), reason: o.str("reason", "ZONE"))
        case "END":
            handleEndEvent(reason: o.str("reason", "ENDE"), winner: o.str("winner"))
        case "LOBBY_CLOSED":
            if runtime == nil && phase != .home {
                fail(L10n.t("error_host_closed"))
                resetToHome()
            }
        default:
            break
        }
    }

    // MARK: - Lobby events

    func handleJoinEvent(sender: String, name: String) {
        guard host, var snapshot = lobby, snapshot.state == LobbySnapshot.stateLobby else { return }
        guard !sender.isEmpty, sender != playerId, !snapshot.hasPlayer(sender) else { return }
        guard snapshot.players.count < GameSettings.maxPlayers else { return }
        var player = Player()
        player.id = sender
        player.name = cleanName(name)
        snapshot.players.append(player)
        if snapshot.settings.isAssassin {
            for index in snapshot.players.indices { snapshot.players[index].targetId = "" }
        }
        snapshot.updatedAt = AppTime.wallMs()
        lobby = snapshot
        livePlayers[sender] = player
        publishLobby(snapshot, retained: true)
        refreshPlayers()
    }

    func handleLeaveEvent(sender: String, inGame: Bool) {
        guard host else { return }
        guard var snapshot = lobby else { return }
        if !inGame && snapshot.state == LobbySnapshot.stateLobby {
            snapshot.players.removeAll { $0.id == sender }
            var ids = snapshot.seekerIds
            ids.removeAll { $0 == sender }
            snapshot.seekerIds = ids
            if ids.isEmpty { snapshot.seekerMode = "RANDOM" }
            snapshot.updatedAt = AppTime.wallMs()
            lobby = snapshot
            livePlayers[sender] = nil
            publishLobby(snapshot, retained: true)
            refreshPlayers()
            return
        }
        if runtime != nil, !(runtime?.ended ?? true) {
            handleOutEvent(victimId: sender, reason: "VERLASSEN")
        }
    }

    // MARK: - Start

    func handleStartEvent(_ o: [String: Any]) {
        guard runtime == nil else { return }
        guard let snapshotJson = o.obj("snapshot") else { return }
        let snapshot = LobbySnapshot.from(snapshotJson)
        let lat = o.dbl("centerLat", .nan)
        let lng = o.dbl("centerLng", .nan)
        guard !lat.isNaN, !lng.isNaN else { return }
        gameId = snapshot.gameId
        lobby = snapshot
        livePlayers = [:]
        for player in snapshot.players { livePlayers[player.id] = player }
        pingSnapshot = []
        lastPingAtMs = 0
        outsideSinceMs = 0
        zoneWarningSeconds = 0
        iceHoldStart = [:]
        chatMessages = []
        chatIds = []
        keepaliveTimer?.invalidate()
        keepaliveTimer = nil
        matchMeetup(active: false, endsAt: 0, starterId: "", starterName: "")
        generateCatchCodeIfNeeded()
        isHost = snapshot.hostId == playerId
        host = isHost
        refreshPlayers()
        runtime = GameRuntime(lobby: snapshot, centerLat: lat, centerLng: lng,
                             startedUptimeMs: AppTime.nowMs())
        phase = .game
        startGameTimers()
    }

    // MARK: - Heartbeats

    func handleHeartbeat(sender: String, o: [String: Any]) {
        guard let rt = runtime, !sender.isEmpty else { return }
        if rt.ended && !rt.isMeetupActive { return }
        guard var player = livePlayers[sender] else { return }
        var becameOut = false
        var stateChanged = false
        player.lastSeenElapsed = AppTime.nowMs()
        player.connected = true
        if o.has("lat") && o.has("lng") {
            player.lat = o.dbl("lat")
            player.lng = o.dbl("lng")
            player.accuracy = o.dbl("acc")
            player.hasLocation = true
        }
        if !rt.ended {
            let hash = o.str("hash")
            if !hash.isEmpty { player.catchHash = hash }

            let infected = o.boolean("infected", player.infected)
            if infected != player.infected {
                player.infected = infected
                stateChanged = true
            }
            if o.has("infectedAt") {
                player.infectedAtHuntMs = o.int64("infectedAt", player.infectedAtHuntMs)
            }

            let frozen = o.boolean("frozen", player.frozen)
            if frozen != player.frozen {
                player.frozen = frozen
                player.frozenSinceHuntMs = frozen
                    ? o.int64("frozenSince", rt.huntingElapsedMs)
                    : 0
                stateChanged = true
            } else if frozen && o.has("frozenSince") {
                player.frozenSinceHuntMs = o.int64("frozenSince", player.frozenSinceHuntMs)
            }

            let kills = o.int("kills", player.kills)
            if kills != player.kills {
                player.kills = kills
                stateChanged = true
            }
            if player.alive && !o.boolean("alive", true) {
                player.alive = false
                player.eliminatedReason = "AUSGESCHIEDEN"
                becameOut = true
            }
            if !player.alive && player.eliminatedReason.isEmpty {
                player.eliminatedReason = "AUSGESCHIEDEN"
            }
        }
        livePlayers[sender] = player
        if sender == playerId && player.hasLocation {
            lastLocation = (player.lat, player.lng, player.accuracy)
        }
        refreshPlayers()
        if !rt.ended && (becameOut || stateChanged) {
            if rt.lobby.settings.isAssassin {
                let repaired = repairAssassinTargets()
                if repaired && host {
                    publishAssassinTargets()
                }
            }
            if host { hostCheckEnd() }
        }
    }

    // MARK: - Chat

    func sendChat(_ rawText: String, teamOnly: Bool) -> Bool {
        guard runtime != nil, connected, let me = livePlayers[playerId] else { return false }
        var text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return false }
        if text.count > 300 { text = String(text.prefix(300)) }
        var message = ChatMessage()
        message.id = UUID().uuidString
        message.senderId = playerId
        message.senderName = me.name
        message.role = me.teamKey
        message.scope = teamOnly ? ChatMessage.scopeTeam : ChatMessage.scopeAll
        message.text = text
        message.timestamp = AppTime.wallMs()
        addChat(message)
        var extra = message.json
        extra.removeValue(forKey: "senderId")
        publishEvent("CHAT", extra: extra)
        return true
    }

    func addChat(_ message: ChatMessage) {
        guard !message.text.isEmpty, !message.id.isEmpty else { return }
        guard !chatIds.contains(message.id) else { return }
        chatIds.insert(message.id)
        chatMessages.append(message)
        if chatMessages.count > 250 {
            chatMessages.removeFirst(chatMessages.count - 250)
        }
    }

    func handleChatEvent(sender: String, o: [String: Any]) {
        guard runtime != nil else { return }
        var text = o.str("text").trimmingCharacters(in: .whitespacesAndNewlines)
        let msgId = o.str("msgId")
        let senderId = o.str("senderId", sender)
        guard !text.isEmpty, !msgId.isEmpty, !senderId.isEmpty else { return }
        if text.count > 300 { text = String(text.prefix(300)) }
        let scope = o.str("scope") == ChatMessage.scopeTeam ? ChatMessage.scopeTeam : ChatMessage.scopeAll
        var role = o.str("role")
        var senderName = o.str("name", "Player")
        if let player = livePlayers[senderId] {
            role = player.teamKey
            if !player.name.isEmpty { senderName = player.name }
        }
        if scope == ChatMessage.scopeTeam {
            guard let me = livePlayers[playerId], me.teamKey == role else { return }
        }
        var message = ChatMessage()
        message.id = msgId
        message.senderId = senderId
        message.senderName = senderName
        message.role = role
        message.scope = scope
        message.text = text
        message.timestamp = o.int64("ts", AppTime.wallMs())
        addChat(message)
    }

    // MARK: - Meetup

    func startMeetup() {
        guard let rt = runtime, rt.ended else {
            fail(L10n.t("game_meetup_not_ended"))
            return
        }
        guard connected else {
            fail(L10n.t("error_no_connection"))
            return
        }
        if rt.isMeetupActive { return }
        let endsAt = AppTime.wallMs() + 5 * 60_000
        matchMeetup(active: true, endsAt: endsAt, starterId: playerId, starterName: myName)
        publishEvent("MEETUP", extra: [
            "active": true,
            "durationMs": 5 * 60_000,
            "endsAt": endsAt,
            "starterId": playerId,
            "starterName": myName
        ])
    }

    func endMeetupAsHost() {
        guard host, let rt = runtime, rt.meetupActive else { return }
        matchMeetup(active: false, endsAt: 0, starterId: "", starterName: "")
        publishEvent("MEETUP", extra: ["active": false, "durationMs": 5 * 60_000])
    }

    func handleMeetupEvent(sender: String, o: [String: Any]) {
        guard let rt = runtime, rt.ended else { return }
        let active = o.boolean("active")
        if !active {
            let hostId = rt.lobby.hostId
            guard sender == hostId else { return }
            matchMeetup(active: false, endsAt: 0, starterId: "", starterName: "")
            refreshPlayers()
            return
        }
        let now = AppTime.wallMs()
        let duration = max(30_000, min(5 * 60_000, o.int64("durationMs", 5 * 60_000)))
        var endsAt = o.int64("endsAt", now + duration)
        if endsAt <= now || endsAt > now + 5 * 60_000 + 60_000 {
            endsAt = now + duration
        }
        if !rt.meetupActive {
            matchMeetup(active: true, endsAt: endsAt,
                        starterId: o.str("starterId", sender),
                        starterName: o.str("starterName"))
            publishHeartbeat()
            refreshPlayers()
        }
    }

    // MARK: - End

    func handleEndEvent(reason: String, winner: String) {
        guard let rt = runtime, !rt.ended else { return }
        rt.ended = true
        rt.endReason = reason
        rt.winner = winner
        if var snapshot = lobby {
            snapshot.state = LobbySnapshot.stateEnded
            snapshot.updatedAt = AppTime.wallMs()
            lobby = snapshot
        }
        stopGameTimers()
        keepaliveTimer?.invalidate()
        keepaliveTimer = nil
        matchMeetup(active: false, endsAt: 0, starterId: "", starterName: "")
        refreshPlayers()
    }

    func finishHostTimeUp(_ rt: GameRuntime) {
        guard host, !rt.ended else { return }
        let settings = rt.lobby.settings
        if settings.isZombie {
            finishHostGame(reason: "ZEIT_ZOMBIE",
                           winner: aliveCount { $0.isSurvivor } > 0 ? "SURVIVORS" : "ZOMBIES")
        } else if settings.isIce {
            finishHostGame(reason: "ZEIT_EIS",
                           winner: activeHiderCount() > 0 ? "HIDERS" : "ICE")
        } else if settings.isAssassin {
            let leader = leadingAssassin()
            finishHostGame(reason: "ZEIT_ATTENTAETER",
                           winner: leader.isEmpty ? "" : "ASSASSIN:" + leader)
        } else {
            finishHostGame(reason: "ZEIT",
                           winner: aliveCount { $0.isHider } > 0 ? "HIDERS" : "SEEKER")
        }
    }

    func finishHostGame(reason: String, winner: String) {
        guard host, let rt = runtime, !rt.ended else { return }
        rt.ended = true
        rt.endReason = reason
        rt.winner = winner
        stopGameTimers()
        keepaliveTimer?.invalidate()
        keepaliveTimer = nil
        var endedSnapshot = lobby ?? rt.lobby
        endedSnapshot.state = LobbySnapshot.stateEnded
        endedSnapshot.updatedAt = AppTime.wallMs()
        lobby = endedSnapshot
        // Android publishes END before the retained lobby document so guests
        // freeze their result screen first and the lobby update cannot race it.
        publishEvent("END", extra: ["reason": reason, "winner": winner])
        publishLobby(endedSnapshot, retained: true)
        refreshPlayers()
    }

    func hostCheckEnd() {
        guard host, let rt = runtime, !rt.ended else { return }
        let settings = rt.lobby.settings
        if settings.isZombie {
            if aliveCount({ $0.isZombie }) == 0 {
                finishHostGame(reason: "ZOMBIES_RAUS", winner: "SURVIVORS")
            } else if aliveCount({ $0.isSurvivor }) == 0 {
                finishHostGame(reason: "ALLE_INFIZIERT", winner: "ZOMBIES")
            }
            return
        }
        if settings.isIce {
            if aliveCount({ $0.isSeeker }) == 0 {
                finishHostGame(reason: "SUCHER_RAUS", winner: "HIDERS")
            } else if activeHiderCount() == 0 {
                finishHostGame(reason: "ALLE_EINGEFROREN", winner: "ICE")
            }
            return
        }
        if settings.isAssassin {
            let assassins = alivePlayers().filter { $0.isAssassin }
            if assassins.count <= 1 {
                let winner = assassins.count == 1 ? "ASSASSIN:" + assassins[0].id : ""
                finishHostGame(reason: "LETZTER_ATTENTAETER", winner: winner)
            }
            return
        }
        let seekers = aliveCount { $0.isSeeker }
        let hiders = aliveCount { $0.isHider }
        if seekers == 0 {
            finishHostGame(reason: "SUCHER_RAUS", winner: "HIDERS")
        } else if hiders == 0 {
            finishHostGame(reason: "ALLE_RAUS", winner: "SEEKER")
        }
    }

    // MARK: - Counts

    func alivePlayers() -> [Player] {
        return livePlayers.values.filter { $0.alive }
    }

    func aliveCount(_ predicate: (Player) -> Bool) -> Int {
        return livePlayers.values.filter { $0.alive && predicate($0) }.count
    }

    func activeHiderCount() -> Int {
        return livePlayers.values.filter { $0.alive && $0.isSurvivor && !$0.frozen }.count
    }

    func leadingAssassin() -> String {
        let alive = alivePlayers().filter { $0.isAssassin }
        if alive.isEmpty { return "" }
        let sorted = alive.sorted { $0.kills > $1.kills }
        return sorted[0].id
    }
}
