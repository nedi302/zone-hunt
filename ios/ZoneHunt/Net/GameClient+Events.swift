import Foundation
import CocoaMQTT

extension GameClient {
    // MARK: - Retained lobby document

    func handleLobbyPayload(_ text: String) {
        if host { return }
        guard let object = JSON.decode(text) else { return }
        let snapshot = LobbySnapshot.from(object)
        guard snapshot.code == code, !snapshot.gameId.isEmpty else { return }

        if !joinRequested {
            let age = AppTime.wallMs() - snapshot.updatedAt
            if snapshot.state == LobbySnapshot.stateLobby && snapshot.updatedAt > 0 && age > 90_000 {
                notifyError(L10n.t("error_lobby_inactive"))
                return
            }
            if snapshot.state != LobbySnapshot.stateLobby {
                notifyError(L10n.t("error_game_started"))
                return
            }
            gameId = snapshot.gameId
            lobby = snapshot
            joinRequested = true
            subscribe(eventTopic)
            publishEvent("JOIN", extra: ["name": myName], qos: .qos1)
            return
        }

        if !admitted {
            if snapshot.state == LobbySnapshot.stateLobby {
                if snapshot.hasPlayer(playerId) {
                    admitted = true
                    joinTimeoutTimer?.invalidate()
                    joinTimeoutTimer = nil
                    gameId = snapshot.gameId
                    lobby = snapshot
                    seedLiveFromLobby(snapshot)
                    busy = false
                    statusText = ""
                    phase = .lobby
                    notifyLobbyChanged()
                }
            } else if snapshot.state == LobbySnapshot.stateRunning {
                notifyError(L10n.t("error_started_before_join"))
            } else if snapshot.state == LobbySnapshot.stateEnded {
                notifyError(L10n.t("error_lobby_closed"))
            }
            return
        }

        if snapshot.state == LobbySnapshot.stateLobby {
            lobby = snapshot
            seedLiveFromLobby(snapshot)
            notifyLobbyChanged()
        } else if snapshot.state == LobbySnapshot.stateEnded && runtime == nil {
            notifyError(L10n.t("error_lobby_closed"))
        }
    }

    // MARK: - Event routing

    func handleEventPayload(_ text: String) {
        guard let o = JSON.decode(text), let type = o["type"] as? String else { return }
        let sender = o.str("pid")
        switch type {
        case "JOIN":
            handleJoinEvent(sender: sender,
                            name: o.str("name", L10n.t("game_player_name_placeholder")))
        case "LEAVE":
            handleLeaveEvent(sender: sender, inGame: o.boolean("inGame", false))
        case "START":
            if !host { handleStartEvent(o) }
        case "HB":
            handleHeartbeat(sender: sender, o: o)
        case "PING":
            deliverPing()
        case "CHAT":
            handleChatEvent(sender: sender, o: o)
        case "MEETUP":
            handleMeetupEvent(sender: sender, o: o)
        case "SHOP":
            handleShopUse(sender, o)
        case "CATCH":
            handleCatchEvent(sender: sender, victimId: o.str("victimId"),
                             sinceHuntMs: o.int64("sinceHuntMs", 0))
        case "KILL":
            handleAssassinKillEvent(killerId: o.str("killerId", sender),
                                    victimId: o.str("victimId"))
        case "THAW":
            handleThawEvent(victimId: o.str("victimId"), byId: o.str("byId", sender))
        case "TARGETS":
            handleTargetsEvent(o)
        case "OUT":
            handleElimination(sender: sender, victimId: o.str("victimId"),
                              reason: o.str("reason", "ZONE"))
        case "END":
            handleEndEvent(reason: o.str("reason", "ENDE"), winner: o.str("winner"))
        case "LOBBY_CLOSED":
            if runtime == nil {
                notifyError(L10n.t("error_host_closed"))
            }
        default:
            break
        }
    }

    // MARK: - Lobby events

    func handleJoinEvent(sender: String, name: String) {
        guard host, var snapshot = lobby,
              snapshot.state == LobbySnapshot.stateLobby else { return }
        guard !sender.isEmpty, sender != playerId, !snapshot.hasPlayer(sender) else { return }
        guard snapshot.players.count < GameSettings.maxPlayers else { return }
        var player = Player()
        player.id = sender
        player.name = cleanName(name)
        snapshot.players.append(player)
        if isAssassinLobbyLocked(snapshot) {
            clearAssassinTargetsLocked(&snapshot)
        }
        snapshot.updatedAt = AppTime.wallMs()
        lobby = snapshot
        publishLobby(snapshot, retained: true)
        notifyLobbyChanged()
    }

    func handleLeaveEvent(sender: String, inGame: Bool) {
        guard host else { return }
        if !inGame, var snapshot = lobby,
           snapshot.state == LobbySnapshot.stateLobby {
            snapshot.players.removeAll { $0.id == sender }
            var selected = snapshot.seekerIds
            if selected.contains(sender) {
                selected.removeAll { $0 == sender }
                snapshot.setSeekerIds(selected)
                snapshot.seekerMode = selected.isEmpty ? "RANDOM" : "PLAYER"
            }
            if isAssassinLobbyLocked(snapshot) {
                clearAssassinTargetsLocked(&snapshot)
            }
            snapshot.updatedAt = AppTime.wallMs()
            lobby = snapshot
            publishLobby(snapshot, retained: true)
            notifyLobbyChanged()
            return
        }
        guard let rt = runtime, !rt.ended, var left = livePlayers[sender] else { return }
        if left.alive {
            left.alive = false
            left.eliminatedReason = "VERLASSEN"
            livePlayers[sender] = left
        }
        if rt.lobby.settings.isAssassin {
            _ = repairAssassinTargets()
            publishAssassinTargets()
        }
        publishEvent("OUT", extra: ["victimId": left.id, "reason": "VERLASSEN"], qos: .qos1)
        notifyPlayersChanged()
        hostCheckEnd()
    }

    // MARK: - Start (guest)

    func handleStartEvent(_ o: [String: Any]) {
        guard runtime == nil else { return }
        guard let snapshotJson = o.obj("snapshot") else { return }
        let snapshot = LobbySnapshot.from(snapshotJson)
        let lat = o.dbl("centerLat", .nan)
        let lng = o.dbl("centerLng", .nan)
        guard !lat.isNaN, !lng.isNaN else { return }

        if !snapshot.gameId.isEmpty { gameId = snapshot.gameId }
        lobby = snapshot
        livePlayers = [:]
        pingSnapshot = []
        for player in snapshot.players {
            livePlayers[player.id] = player
        }
        if let me = livePlayers[playerId], me.isHider {
            generateCatchCodeIfNeeded()
        } else {
            myCatchCode = ""
            myCatchHash = ""
        }
        resetRoundStats()
        resetShopState()
        let rt = GameRuntime(lobby: snapshot, centerLat: lat, centerLng: lng,
                             startedUptimeMs: AppTime.nowMs())
        runtime = rt
        startReplay(snapshot, rt)
        resetChat()
        huntStartNotified = false
        lastZonePercent = 100
        lastPingAtMs = 0
        outsideSinceMs = 0
        zoneWarningSeconds = 0
        meetupActive = false
        meetupRemainingMs = 0
        startHeartbeat()
        startPhaseWatchers(rt)
        notifyGameStarted()
    }

    // MARK: - Heartbeats

    func handleHeartbeat(sender: String, o: [String: Any]) {
        guard let rt = runtime, !sender.isEmpty,
              !(rt.ended && !rt.isMeetupActive) else { return }
        guard var player = livePlayers[sender] else { return }
        var becameOut = false
        var stateChanged = false
        player.lastSeenElapsed = AppTime.nowMs()
        player.connected = true
        if o.has("lat") && o.has("lng") {
            let lat = o.dbl("lat")
            let lng = o.dbl("lng")
            player.lat = lat
            player.lng = lng
            player.accuracy = o.dbl("acc", 0)
            player.hasLocation = true
            if sender != playerId && !rt.ended {
                recordReplaySample(sender, rt.elapsedMs, lat, lng)
            }
        }
        if rt.ended {
            // During the post-round live map only positions matter. The
            // final roles and elimination state stay frozen.
            livePlayers[sender] = player
            refreshPlayers()
            return
        }
        let hash = o.str("hash")
        if !hash.isEmpty {
            player.catchHash = hash
        }
        let infected = o.boolean("infected", player.infected)
        if infected != player.infected {
            player.infected = infected
            stateChanged = true
        }
        let frozen = o.boolean("frozen", player.frozen)
        if frozen != player.frozen {
            player.frozen = frozen
            if frozen {
                player.frozenSinceHuntMs = o.int64("frozenSince", rt.huntingElapsedMs)
            } else {
                player.frozenSinceHuntMs = 0
            }
            stateChanged = true
        } else if frozen && o.has("frozenSince") {
            player.frozenSinceHuntMs = o.int64("frozenSince", player.frozenSinceHuntMs)
        }
        let kills = o.int("kills", player.kills)
        if kills != player.kills {
            player.kills = kills
            stateChanged = true
        }
        if o.has("infectedAt") {
            player.infectedAtHuntMs = o.int64("infectedAt", player.infectedAtHuntMs)
        }
        if player.alive && !o.boolean("alive", true) {
            player.alive = false
            player.eliminatedReason = "AUSGESCHIEDEN"
            becameOut = true
        }
        if !player.alive && player.eliminatedReason.isEmpty {
            player.eliminatedReason = "AUSGESCHIEDEN"
        }
        livePlayers[sender] = player
        if becameOut || stateChanged {
            if rt.lobby.settings.isAssassin {
                let repaired = repairAssassinTargets()
                if repaired && host {
                    publishAssassinTargets()
                }
            }
            notifyPlayersChanged()
        }
        if host && (becameOut || stateChanged) {
            hostCheckEnd()
        }
        refreshPlayers()
    }

    // MARK: - Chat

    func handleChatEvent(sender: String, o: [String: Any]) {
        guard runtime != nil else { return }
        var text = o.str("text").trimmingCharacters(in: .whitespacesAndNewlines)
        let msgId = o.str("msgId")
        let senderId = o.str("senderId", sender)
        guard !text.isEmpty, !msgId.isEmpty, !senderId.isEmpty else { return }
        if text.utf16.count > 300 {
            let units = Array(text.utf16.prefix(300))
            text = String(decoding: units, as: UTF16.self)
        }
        let scope = o.str("scope") == ChatMessage.scopeTeam
            ? ChatMessage.scopeTeam : ChatMessage.scopeAll
        var role = o.str("role")
        var senderName = o.str("name", L10n.t("game_player_name_placeholder"))
        if let p = livePlayers[senderId] {
            role = p.teamKey
            if !p.name.isEmpty {
                senderName = p.name
            }
        }
        if scope == ChatMessage.scopeTeam {
            guard let current = me, current.teamKey == role else { return }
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

    func handleMeetupEvent(sender: String, o: [String: Any]) {
        guard let rt = runtime, rt.ended, !sender.isEmpty else { return }
        let active = o.boolean("active", false)
        if !active {
            let hostId = rt.lobby.hostId
            guard !hostId.isEmpty, hostId == sender else { return }
            let wasActive = rt.meetupActive
            rt.clearMeetup()
            if wasActive {
                stopMeetupRuntime()
                notifyPlayersChanged()
            }
            return
        }
        let now = AppTime.wallMs()
        let duration = max(30_000, min(5 * 60_000, o.int64("durationMs", 5 * 60_000)))
        var endsAt = o.int64("endsAt", now + duration)
        if endsAt <= now || endsAt > now + 5 * 60_000 + 60_000 {
            endsAt = now + duration
        }
        if !rt.meetupActive {
            rt.meetupActive = true
            rt.meetupEndsAtWallMs = endsAt
            rt.meetupStarterId = o.str("starterId", sender)
            rt.meetupStarterName = o.str("starterName")
            startMeetupRuntime()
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
        stopHeartbeat()
        stopPhaseWatchers()
        _ = finalizeReplay(reason: reason, winner: winner)
        notifyGameEnded(reason: reason, winner: winner)
    }

    // MARK: - Leaving / shutdown

    func leaveSession() {
        leaveCurrentSession()
    }

    func leaveCurrentSession() {
        if !activeSession && mqtt == nil {
            shutdown()
            return
        }
        let wasHost = host
        let rt = runtime
        let runningGame = rt != nil && !(rt?.ended ?? false)
        let inGame = rt != nil
        var ended: LobbySnapshot?
        if wasHost, var snapshot = lobby {
            snapshot.state = LobbySnapshot.stateEnded
            snapshot.updatedAt = AppTime.wallMs()
            lobby = snapshot
            ended = snapshot
        }
        if rt != nil {
            _ = finalizeReplay(reason: wasHost ? "HOST_BEENDET" : "VERLASSEN", winner: "")
        }
        activeSession = false
        generation += 1
        stopSessionTimers()
        onLocationStop?()
        if connected, mqtt != nil {
            if wasHost {
                if let snapshot = ended {
                    publishLobby(snapshot, retained: true)
                }
                if runningGame {
                    publishEvent("END", extra: ["reason": "HOST_BEENDET", "winner": ""],
                                 qos: .qos1)
                } else {
                    publishEvent("LOBBY_CLOSED", extra: [:], qos: .qos1)
                }
            } else {
                publishEvent("LEAVE", extra: ["inGame": inGame], qos: .qos1)
            }
        }
        retireMQTT()
        resetToHome()
    }

    func shutdown() {
        generation += 1
        activeSession = false
        stopSessionTimers()
        onLocationStop?()
        disconnectQuietly()
        resetToHome()
    }

    func stopSessionTimers() {
        stopHostTimers()
        stopHostKeepalive()
        stopPhaseWatchers()
        stopMeetupWatch()
        stopHeartbeat()
        joinTimeoutTimer?.invalidate()
        joinTimeoutTimer = nil
    }

    // MARK: - Compatibility helpers

    func alivePlayers() -> [Player] {
        return livePlayers.values.filter { $0.alive }
    }

    func aliveCount(_ predicate: (Player) -> Bool) -> Int {
        return livePlayers.values.filter { $0.alive && predicate($0) }.count
    }

    func activeHiderCount() -> Int {
        return livePlayers.values.filter { $0.alive && $0.isSurvivor && !$0.frozen }.count
    }
}
