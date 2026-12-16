import Foundation

extension GameClient {
    // MARK: - Ping snapshots and map visibility

    func deliverPing() {
        guard let rt = runtime, !rt.ended, !rt.inHidePhase else { return }
        let now = AppTime.nowMs()
        // Broker echo and the host's local trigger arrive almost together.
        if lastPingAtMs > 0 && now - lastPingAtMs < 1500 { return }
        lastPingAtMs = now
        let targetOnly = rt.lobby.settings.isAssassin
            && rt.lobby.settings.assassinTargetPingOnly
        let myTarget = livePlayers[playerId]?.targetId ?? ""
        var snapshot: [Player] = []
        for player in livePlayers.values where player.alive && player.hasLocation {
            // Assassin mode with "target only" reveals nothing but the own
            // target; Android filters at capture time exactly like this.
            if targetOnly && player.id != playerId && player.id != myTarget {
                continue
            }
            snapshot.append(player)
        }
        pingSnapshot = snapshot
    }

    func isPingVisible(_ player: Player) -> Bool {
        guard let settings = runtime?.lobby.settings else { return false }
        if settings.isZombie {
            return player.isHider && !player.infected
        }
        if settings.isAssassin {
            if let me = livePlayers[playerId], !me.targetId.isEmpty,
               player.id == me.targetId {
                return true
            }
            return !settings.assassinTargetPingOnly
        }
        return player.isHider
    }

    func teamLiveEligible(_ me: Player, _ other: Player) -> Bool {
        guard !me.role.isEmpty, me.role == other.role else { return false }
        if let settings = runtime?.lobby.settings, settings.isAssassin,
           settings.assassinTargetPingOnly {
            return !me.targetId.isEmpty && other.id == me.targetId
        }
        return true
    }

    func isFresh(_ player: Player) -> Bool {
        return player.lastSeenElapsed > 0 && AppTime.nowMs() - player.lastSeenElapsed < 15_000
    }

    func visibleMapPlayers() -> [Player] {
        guard let rt = runtime else { return [] }
        if rt.isMeetupActive {
            return players.filter { $0.id != playerId && $0.hasLocation && isFresh($0) }
        }
        guard !rt.ended, let me = livePlayers[playerId] else { return [] }
        var shown: [String: Player] = [:]
        for pinged in pingSnapshot where pinged.id != playerId {
            guard let current = livePlayers[pinged.id], current.alive,
                  isPingVisible(current) else { continue }
            var marker = pinged
            marker.name = current.name
            marker.role = current.role
            marker.infected = current.infected
            marker.frozen = current.frozen
            if isTeamLiveActive && me.alive && teamLiveEligible(me, current)
                && isFresh(current) {
                marker.lat = current.lat
                marker.lng = current.lng
            }
            shown[current.id] = marker
        }
        if isTeamLiveActive && me.alive {
            for current in livePlayers.values where current.id != playerId {
                if shown[current.id] != nil { continue }
                guard current.alive, current.hasLocation, isFresh(current),
                      teamLiveEligible(me, current) else { continue }
                shown[current.id] = current
            }
        }
        return Array(shown.values)
    }

    func ownCoordinate() -> (lat: Double, lng: Double)? {
        guard let location = lastLocation else { return nil }
        return (location.lat, location.lng)
    }

    // MARK: - Catch

    func canCatchNow() -> Bool {
        guard let rt = runtime, !rt.ended, !rt.inHidePhase,
              let me = livePlayers[playerId], me.alive, !me.frozen else { return false }
        if rt.lobby.settings.isZombie {
            return me.isZombie && zombieProtectionRemainingMs(me) <= 0
        }
        return me.isSeeker
    }

    func zombieProtectionRemainingMs(_ player: Player) -> Int64 {
        guard let rt = runtime, rt.lobby.settings.isZombie,
              player.infected, player.infectedAtHuntMs > 0 else { return 0 }
        let protection = Int64(max(5, rt.lobby.settings.zombieConversionSeconds)) * 1000
        return max(0, protection - (rt.huntingElapsedMs - player.infectedAtHuntMs))
    }

    func catchTargets() -> [Player] {
        guard let rt = runtime, canCatchNow() else { return [] }
        let members = livePlayers.values.filter { player in
            guard player.id != playerId, player.alive else { return false }
            if rt.lobby.settings.isZombie { return player.isSurvivor }
            return player.isHider
        }
        return members.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// Returns nil on success, otherwise a localized error message.
    func submitCatch(targetId: String, enteredCode: String) -> String? {
        guard let rt = runtime, !rt.ended else { return L10n.t("error_round_over") }
        if rt.inHidePhase { return L10n.t("error_hide_running") }
        let settings = rt.lobby.settings
        guard let me = livePlayers[playerId] else { return L10n.t("error_player_not_found") }
        if settings.isZombie {
            guard me.isZombie else { return L10n.t("error_only_zombie") }
            let protection = zombieProtectionRemainingMs(me)
            if protection > 0 {
                return L10n.t("error_zombie_protected", Int(ceil(Double(protection) / 1000.0)))
            }
        } else {
            guard me.isSeeker else { return L10n.t("error_only_seeker") }
        }
        guard me.alive else { return L10n.t("error_you_out") }
        guard !me.frozen else { return L10n.t("error_frozen") }
        guard !targetId.isEmpty, targetId != playerId else { return L10n.t("error_choose_hider") }
        let code = enteredCode.filter { $0.isASCII && $0.isNumber }
        guard code.count == 4 else { return L10n.t("error_enter_catch") }
        guard let target = livePlayers[targetId] else { return L10n.t("error_player_not_found") }
        if settings.isZombie {
            guard target.isSurvivor else { return L10n.t("error_not_hider") }
        } else {
            guard target.isHider else { return L10n.t("error_not_hider") }
        }
        guard target.alive else { return L10n.t("error_already_out", target.name) }
        if settings.isIce && target.frozen {
            return L10n.t("error_already_out", target.name)
        }
        guard !target.catchHash.isEmpty else { return L10n.t("error_no_catch_code") }
        guard Hash.sha256(code + "|" + targetId) == target.catchHash else {
            return L10n.t("error_wrong_catch_code", target.name)
        }
        guard connected else { return L10n.t("error_catch_no_connection") }
        let hunt = rt.huntingElapsedMs
        applyCatch(sender: playerId, victimId: targetId, sinceHuntMs: hunt)
        publishEvent("CATCH", extra: ["victimId": targetId, "sinceHuntMs": hunt])
        if host { hostCheckEnd() }
        return nil
    }

    @discardableResult
    func applyCatch(sender: String, victimId: String, sinceHuntMs: Int64) -> Bool {
        guard let rt = runtime, !rt.ended, !victimId.isEmpty,
              var victim = livePlayers[victimId], victim.alive else { return false }
        let settings = rt.lobby.settings
        var changed = false
        if settings.isClassic {
            victim.alive = false
            victim.eliminatedReason = "GEFANGEN"
            victim.frozen = false
            changed = true
        } else if settings.isZombie {
            if !victim.isSeeker && !victim.infected {
                victim.infected = true
                victim.infectedAtHuntMs = sinceHuntMs > 0 ? sinceHuntMs : rt.huntingElapsedMs
                victim.frozen = false
                victim.frozenSinceHuntMs = 0
                changed = true
            }
        } else if settings.isIce {
            if victim.isHider && !victim.infected && !victim.frozen {
                victim.frozen = true
                victim.frozenSinceHuntMs = sinceHuntMs > 0 ? sinceHuntMs : rt.huntingElapsedMs
                changed = true
            }
        }
        guard changed else { return false }
        livePlayers[victimId] = victim
        refreshPlayers()
        if host { hostCheckEnd() }
        return true
    }

    // MARK: - Eliminations

    func handleOutEvent(victimId: String, reason: String) {
        guard let rt = runtime, !rt.ended, !victimId.isEmpty,
              var player = livePlayers[victimId], player.alive else { return }
        player.alive = false
        player.eliminatedReason = reason
        player.frozen = false
        player.frozenSinceHuntMs = 0
        livePlayers[victimId] = player
        iceHoldStart[victimId] = nil
        refreshPlayers()
        if rt.lobby.settings.isAssassin {
            let repaired = repairAssassinTargets()
            if repaired && host {
                publishAssassinTargets()
            }
        }
        if host { hostCheckEnd() }
    }

    // MARK: - Assassin

    func assignAssassinTargets(_ players: inout [Player]) {
        var ids = players.filter { $0.alive }.map { $0.id }
        guard ids.count > 1 else {
            if ids.count == 1, let index = players.firstIndex(where: { $0.id == ids[0] }) {
                players[index].targetId = ""
            }
            return
        }
        ids.shuffle()
        for index in 0..<ids.count {
            let id = ids[index]
            let target = ids[(index + 1) % ids.count]
            if let playerIndex = players.firstIndex(where: { $0.id == id }) {
                players[playerIndex].targetId = target
            }
        }
    }

    @discardableResult
    func repairAssassinTargets() -> Bool {
        let alive = livePlayers.values
            .filter { $0.alive && $0.isAssassin }
            .sorted { $0.id < $1.id }
        var changed = false
        if alive.count < 2 {
            for player in alive where !player.targetId.isEmpty {
                guard var live = livePlayers[player.id] else { continue }
                live.targetId = ""
                livePlayers[player.id] = live
                changed = true
            }
            if changed { refreshPlayers() }
            return changed
        }
        for player in alive {
            guard var live = livePlayers[player.id] else { continue }
            var target = live.targetId
            var seen: Set<String> = []
            while !target.isEmpty && seen.insert(target).inserted {
                guard let next = livePlayers[target] else {
                    target = ""
                    break
                }
                if next.alive { break }
                target = next.targetId
            }
            let targetAlive = !target.isEmpty && (livePlayers[target]?.alive ?? false)
            if !targetAlive || target == live.id {
                if let index = alive.firstIndex(where: { $0.id == live.id }) {
                    target = alive[(index + 1) % alive.count].id
                } else {
                    target = ""
                }
            }
            if target != live.targetId {
                live.targetId = target
                livePlayers[live.id] = live
                changed = true
            }
        }
        if changed { refreshPlayers() }
        return changed
    }

    func publishAssassinTargets() {
        guard host else { return }
        var targets: [String: String] = [:]
        for player in livePlayers.values where player.isAssassin && player.alive {
            targets[player.id] = player.targetId
        }
        publishEvent("TARGETS", extra: ["targets": targets])
    }

    func handleTargetsEvent(_ o: [String: Any]) {
        guard !host, let targets = o.obj("targets") else { return }
        for (id, value) in targets {
            guard var player = livePlayers[id] else { continue }
            player.targetId = value as? String ?? ""
            livePlayers[id] = player
        }
        refreshPlayers()
    }

    func myAssassinTarget() -> Player? {
        guard let me = livePlayers[playerId], me.isAssassin, !me.targetId.isEmpty else { return nil }
        return livePlayers[me.targetId]
    }

    func assassinTargetDistance() -> Double? {
        guard let target = myAssassinTarget(), target.hasLocation,
              let location = lastLocation else { return nil }
        return Geo.distance(location.lat, location.lng, target.lat, target.lng)
    }

    func submitAssassinKill() -> String? {
        guard let rt = runtime, !rt.ended else { return L10n.t("error_round_over") }
        if rt.inHidePhase { return L10n.t("error_hide_running") }
        guard rt.lobby.settings.isAssassin else { return L10n.t("error_only_assassin") }
        guard let me = livePlayers[playerId], me.isAssassin else {
            return L10n.t("error_only_assassin")
        }
        guard me.alive else { return L10n.t("error_you_out") }
        guard !me.frozen else { return L10n.t("error_frozen") }
        guard let target = myAssassinTarget(), target.alive else {
            return L10n.t("game_target_none")
        }
        guard target.hasLocation else { return L10n.t("game_kill_no_position") }
        guard let location = lastLocation else { return L10n.t("error_gps_missing_join") }
        let distance = Geo.distance(location.lat, location.lng, target.lat, target.lng)
        let radius = Double(max(10, rt.lobby.settings.assassinKillRadiusMeters))
        guard distance <= radius else {
            return L10n.t("game_kill_too_far",
                          Geo.formatDistance(Int(distance.rounded())),
                          Geo.formatDistance(Int(radius)))
        }
        guard connected else { return L10n.t("error_catch_no_connection") }
        applyKill(killerId: playerId, victimId: target.id)
        publishEvent("KILL", extra: ["killerId": playerId, "victimId": target.id])
        _ = repairAssassinTargets()
        if host {
            publishAssassinTargets()
            hostCheckEnd()
        }
        return nil
    }

    func applyKill(killerId: String, victimId: String) {
        guard !victimId.isEmpty, killerId != victimId,
              var victim = livePlayers[victimId], victim.alive else { return }
        victim.alive = false
        victim.eliminatedReason = "ATTENTAT"
        victim.frozen = false
        victim.frozenSinceHuntMs = 0
        livePlayers[victimId] = victim
        if var killer = livePlayers[killerId], killer.alive, killer.isAssassin {
            killer.kills += 1
            livePlayers[killerId] = killer
        }
        refreshPlayers()
    }

    func handleKillEvent(killerId: String, victimId: String) {
        guard let rt = runtime, !rt.ended, !victimId.isEmpty,
              !killerId.isEmpty, killerId != victimId else { return }
        guard rt.lobby.settings.isAssassin else { return }
        applyKill(killerId: killerId, victimId: victimId)
        _ = repairAssassinTargets()
        if host {
            publishAssassinTargets()
            hostCheckEnd()
        }
    }

    // MARK: - Ice mode

    func handleThawEvent(victimId: String) {
        guard !victimId.isEmpty, var victim = livePlayers[victimId],
              victim.alive, victim.frozen else { return }
        victim.frozen = false
        victim.frozenSinceHuntMs = 0
        livePlayers[victimId] = victim
        iceHoldStart[victimId] = nil
        refreshPlayers()
    }

    func iceWatcher(_ rt: GameRuntime) {
        guard host, !rt.ended, rt.lobby.settings.isIce else { return }
        let settings = rt.lobby.settings
        let hunt = rt.huntingElapsedMs
        let now = AppTime.nowMs()
        let meltMs = Int64(max(20, settings.iceMeltSeconds)) * 1000
        let holdMs = Int64(max(3, settings.iceThawHoldSeconds)) * 1000
        let radius = Double(max(5, settings.iceThawRadiusMeters))
        let snapshot = Array(livePlayers.values)
        var melted: [String] = []
        var thawed: [(String, String)] = []
        var stillFrozen: Set<String> = []

        for player in snapshot {
            guard player.alive, player.frozen, player.isHider else { continue }
            if hunt - player.frozenSinceHuntMs >= meltMs {
                melted.append(player.id)
                iceHoldStart[player.id] = nil
                continue
            }
            stillFrozen.insert(player.id)
            let helper = nearestThawHelper(player, players: snapshot, radius: radius)
            guard let helper = helper else {
                iceHoldStart[player.id] = nil
                continue
            }
            if iceHoldStart[player.id] == nil { iceHoldStart[player.id] = now }
            if now - (iceHoldStart[player.id] ?? now) >= holdMs {
                thawed.append((player.id, helper.id))
                iceHoldStart[player.id] = nil
            }
        }
        let staleKeys = iceHoldStart.keys.filter { !stillFrozen.contains($0) }
        for key in staleKeys { iceHoldStart[key] = nil }

        for id in melted {
            guard var victim = livePlayers[id], victim.alive, victim.frozen else { continue }
            victim.frozen = false
            victim.frozenSinceHuntMs = 0
            victim.alive = false
            victim.eliminatedReason = "ERFROREN"
            livePlayers[id] = victim
            publishEvent("OUT", extra: ["victimId": id, "reason": "ERFROREN"])
        }
        for (victimId, helperId) in thawed {
            handleThawEvent(victimId: victimId)
            publishEvent("THAW", extra: ["victimId": victimId, "byId": helperId])
        }
        if !melted.isEmpty || !thawed.isEmpty {
            refreshPlayers()
            hostCheckEnd()
        }
    }

    func nearestThawHelper(_ frozen: Player, players: [Player], radius: Double) -> Player? {
        guard frozen.hasLocation else { return nil }
        var best: Player?
        var bestDistance = radius
        for player in players where player.id != frozen.id {
            guard player.alive, !player.frozen, !player.infected, player.isHider,
                  player.hasLocation else { continue }
            let distance = Geo.distance(frozen.lat, frozen.lng, player.lat, player.lng)
            if distance <= bestDistance {
                best = player
                bestDistance = distance
            }
        }
        return best
    }

    func frozenRemainingSeconds(_ player: Player) -> Int {
        guard let rt = runtime, player.frozen else { return 0 }
        let melt = Int64(max(20, rt.lobby.settings.iceMeltSeconds)) * 1000
        let elapsed = rt.huntingElapsedMs - player.frozenSinceHuntMs
        return Int(max(0, (melt - elapsed) / 1000))
    }
}
