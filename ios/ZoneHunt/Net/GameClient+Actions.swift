import Foundation
import CocoaMQTT

extension GameClient {
    // MARK: - Small timer helper

    @discardableResult
    func makeGameTimer(_ seconds: TimeInterval, repeats: Bool = false,
                       _ block: @escaping () -> Void) -> Timer {
        let timer = Timer(timeInterval: max(0.001, seconds), repeats: repeats) { _ in block() }
        RunLoop.main.add(timer, forMode: .common)
        return timer
    }

    // MARK: - Host timers

    func startHostTimers(_ rt: GameRuntime) {
        stopHostTimers()
        let interval = Int64(max(10, rt.lobby.settings.pingIntervalSeconds)) * 1000
        let firstPing = max(0, rt.hideRemainingMs) + interval
        scheduleHostPing(afterMs: firstPing)

        let remaining = max(1000, max(0, rt.hideRemainingMs) + rt.remainingMs)
        hostEndTimer = makeGameTimer(Double(remaining) / 1000.0) { [weak self] in
            guard let self = self, self.host, let current = self.runtime, !current.ended else { return }
            self.hostEndTimer = nil
            self.finishHostTimeUp()
        }
        startIceWatcher(rt)
    }

    func stopHostTimers() {
        pingTimer?.invalidate()
        pingTimer = nil
        hostEndTimer?.invalidate()
        hostEndTimer = nil
        iceWatchTimer?.invalidate()
        iceWatchTimer = nil
    }

    private func scheduleHostPing(afterMs: Int64) {
        pingTimer?.invalidate()
        pingTimer = makeGameTimer(Double(max(1, afterMs)) / 1000.0) { [weak self] in
            guard let self = self else { return }
            self.pingTimer = nil
            self.hostPingTick()
        }
    }

    private func hostPingTick() {
        guard host, activeSession, let rt = runtime, !rt.ended else { return }
        if rt.inHidePhase {
            scheduleHostPing(afterMs: max(1000, rt.hideRemainingMs))
            return
        }
        if connected {
            publishEvent("PING", extra: ["radius": rt.currentRadiusMeters], qos: .qos1)
        }
        deliverPing()
        let interval = Int64(max(10, rt.lobby.settings.pingIntervalSeconds)) * 1000
        scheduleHostPing(afterMs: interval)
    }

    // MARK: - Ping snapshots and map visibility

    func deliverPing() {
        guard let rt = runtime, !rt.ended, !rt.inHidePhase else { return }
        let now = AppTime.nowMs()
        // Local trigger and broker echo can arrive almost together.
        if lastPingAtMs > 0 && now - lastPingAtMs < 1500 { return }
        lastPingAtMs = now
        capturePingSnapshot()
        onPing?()
        pingRevision += 1
    }

    func capturePingSnapshot() {
        guard let rt = runtime, !rt.ended else {
            pingSnapshot = []
            return
        }
        let hunt = rt.huntingElapsedMs
        let settings = rt.lobby.settings
        let me = livePlayers[playerId]
        let targetOnly = settings.isAssassin && settings.assassinTargetPingOnly
        var snapshot: [Player] = []
        for player in livePlayers.values {
            if !player.alive || !player.hasLocation || isPlayerGhosted(player.id, hunt) {
                continue
            }
            if targetOnly, let me = me, player.id != me.id, player.id != me.targetId {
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

    // MARK: - Heartbeat

    func startHeartbeat() {
        stopHeartbeat()
        publishHeartbeat()
        heartbeatTimer = makeGameTimer(4.0, repeats: true) { [weak self] in
            guard let self = self, self.activeSession, self.runtime != nil else { return }
            self.publishHeartbeat()
        }
    }

    func stopHeartbeat() {
        heartbeatTimer?.invalidate()
        heartbeatTimer = nil
    }

    func publishHeartbeat() {
        guard let rt = runtime, connected, !(rt.ended && !rt.isMeetupActive) else { return }
        var extra: [String: Any] = ["alive": isAliveLocal()]
        if let location = lastLocation {
            extra["lat"] = location.lat
            extra["lng"] = location.lng
            extra["acc"] = location.accuracy
        }
        if !myCatchHash.isEmpty {
            extra["hash"] = myCatchHash
        }
        if let state = livePlayers[playerId] {
            if state.infected {
                extra["infected"] = true
                extra["infectedAt"] = state.infectedAtHuntMs
            }
            if state.frozen {
                extra["frozen"] = true
                extra["frozenSince"] = state.frozenSinceHuntMs
            }
            if state.kills > 0 {
                extra["kills"] = state.kills
            }
            if !state.targetId.isEmpty {
                extra["targetId"] = state.targetId
            }
        }
        publishEvent("HB", extra: extra, qos: .qos1)
    }

    func isAliveLocal() -> Bool {
        return livePlayers[playerId]?.alive ?? true
    }

    // MARK: - Phase watchers

    func startPhaseWatchers(_ rt: GameRuntime) {
        stopPhaseWatchers()
        huntStartNotified = false
        lastZonePercent = 100
        let hideRemaining = rt.hideRemainingMs
        if hideRemaining > 0 {
            hidePhaseTimer = makeGameTimer(Double(hideRemaining + 100) / 1000.0) { [weak self] in
                guard let self = self else { return }
                self.hidePhaseTimer = nil
                guard let current = self.runtime, current === rt,
                      !current.ended, !self.huntStartNotified else { return }
                self.notifyHuntStarted()
            }
        } else {
            notifyHuntStarted()
        }
        zoneWatchTimer = makeGameTimer(5.0, repeats: true) { [weak self] in
            self?.zoneWatchTick(rt)
        }
        pingWatchTimer = makeGameTimer(1.0, repeats: true) { [weak self] in
            self?.pingWatchTick(rt)
        }
    }

    func stopPhaseWatchers() {
        hidePhaseTimer?.invalidate()
        hidePhaseTimer = nil
        zoneWatchTimer?.invalidate()
        zoneWatchTimer = nil
        pingWatchTimer?.invalidate()
        pingWatchTimer = nil
    }

    private func zoneWatchTick(_ rt: GameRuntime) {
        guard let current = runtime, current === rt, !current.ended else { return }
        if current.lobby.settings.shrinkMetersPerMinute > 0 && !current.inHidePhase {
            let initial = max(1, current.lobby.settings.initialRadiusMeters)
            let radius = current.currentRadiusMeters
            var crossed = 100
            for stage in [90, 80, 70, 60, 50, 40, 30, 20, 10] {
                if radius * 100 <= initial * stage {
                    crossed = stage
                }
            }
            if crossed < lastZonePercent {
                lastZonePercent = crossed
                onZoneShrinking?(radius, crossed)
            }
        }
    }

    private func pingWatchTick(_ rt: GameRuntime) {
        guard let current = runtime, current === rt, !current.ended else { return }
        if !current.inHidePhase {
            let interval = Int64(max(10, current.lobby.settings.pingIntervalSeconds)) * 1000
            let now = AppTime.nowMs()
            let since = lastPingAtMs > 0 ? now - lastPingAtMs : current.huntingElapsedMs
            if since >= interval + 4000 {
                deliverPing()
            }
        }
    }

    // MARK: - Meetup

    @discardableResult
    func startMeetup() -> Bool {
        guard let rt = runtime, rt.ended else {
            notifyError(L10n.t("game_meetup_not_ended"))
            return false
        }
        guard connected else {
            notifyError(L10n.t("error_no_connection"))
            return false
        }
        if rt.isMeetupActive { return true }
        rt.meetupActive = true
        rt.meetupEndsAtWallMs = AppTime.wallMs() + 5 * 60_000
        rt.meetupStarterId = playerId
        rt.meetupStarterName = myName
        startMeetupRuntime()
        publishMeetupEvent(active: true)
        return true
    }

    func endMeetupAsHost() {
        guard host, let rt = runtime, rt.meetupActive else { return }
        rt.clearMeetup()
        stopMeetupRuntime()
        publishMeetupEvent(active: false)
    }

    func startMeetupRuntime() {
        guard let rt = runtime, rt.isMeetupActive else { return }
        startHeartbeat()
        startMeetupWatch()
        notifyMeetupChanged()
        notifyPlayersChanged()
    }

    func stopMeetupRuntime() {
        stopHeartbeat()
        stopMeetupWatch()
        notifyMeetupChanged()
    }

    func startMeetupWatch() {
        stopMeetupWatch()
        meetupWatchTimer = makeGameTimer(1.0, repeats: true) { [weak self] in
            self?.meetupWatchTick()
        }
    }

    func stopMeetupWatch() {
        meetupWatchTimer?.invalidate()
        meetupWatchTimer = nil
    }

    private func meetupWatchTick() {
        guard let rt = runtime, rt.meetupActive else {
            stopMeetupWatch()
            return
        }
        if !rt.isMeetupActive {
            rt.clearMeetup()
            stopMeetupWatch()
            stopHeartbeat()
            notifyMeetupChanged()
            notifyPlayersChanged()
        }
    }

    func publishMeetupEvent(active: Bool) {
        guard let rt = runtime else { return }
        var extra: [String: Any] = ["active": active, "durationMs": 5 * 60_000]
        if active {
            extra["endsAt"] = rt.meetupEndsAtWallMs
            extra["starterId"] = rt.meetupStarterId
            extra["starterName"] = rt.meetupStarterName
        }
        publishEvent("MEETUP", extra: extra, qos: .qos1)
    }

    func notifyMeetupChanged() {
        meetupActive = runtime?.isMeetupActive ?? false
        meetupRemainingMs = runtime?.meetupRemainingMs ?? 0
        onMeetupChanged?()
    }

    // MARK: - Catch and eliminations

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

    func submitCatch(targetId: String, enteredCode: String) -> CatchResult {
        guard let rt = runtime, !rt.ended else {
            return CatchResult(success: false, message: L10n.t("error_round_over"))
        }
        if rt.inHidePhase {
            return CatchResult(success: false, message: L10n.t("error_hide_running"))
        }
        let settings = rt.lobby.settings
        let zombieMode = settings.isZombie
        let iceMode = settings.isIce
        guard let me = me, zombieMode ? me.isZombie : me.isSeeker else {
            return CatchResult(success: false,
                               message: L10n.t(zombieMode ? "error_only_zombie" : "error_only_seeker"))
        }
        if !me.alive {
            return CatchResult(success: false, message: L10n.t("error_you_out"))
        }
        if me.frozen {
            return CatchResult(success: false, message: L10n.t("error_frozen"))
        }
        if zombieMode && me.infected && me.infectedAtHuntMs > 0 {
            let protection = Int64(max(5, settings.zombieConversionSeconds)) * 1000
            let remaining = protection - (rt.huntingElapsedMs - me.infectedAtHuntMs)
            if remaining > 0 {
                let seconds = Int(ceil(Double(remaining) / 1000.0))
                return CatchResult(success: false,
                                   message: L10n.t("error_zombie_protected", seconds))
            }
        }
        if targetId.isEmpty || targetId == playerId {
            return CatchResult(success: false, message: L10n.t("error_choose_hider"))
        }
        let cleanCode = enteredCode.filter { ch in
            guard let scalar = ch.unicodeScalars.first, ch.unicodeScalars.count == 1 else { return false }
            return scalar.value >= 48 && scalar.value <= 57
        }
        if cleanCode.count != 4 {
            return CatchResult(success: false, message: L10n.t("error_enter_catch"))
        }
        guard let target = livePlayers[targetId] else {
            return CatchResult(success: false, message: L10n.t("error_player_not_found"))
        }
        if !target.isHider || target.infected {
            return CatchResult(success: false, message: L10n.t("error_not_hider"))
        }
        if !target.alive {
            return CatchResult(success: false, message: L10n.t("error_already_out", target.name))
        }
        if iceMode && target.frozen {
            return CatchResult(success: false, message: L10n.t("error_already_out", target.name))
        }
        if target.catchHash.isEmpty {
            return CatchResult(success: false, message: L10n.t("error_no_catch_code"))
        }
        if !Hash.matches(cleanCode, targetId, target.catchHash) {
            return CatchResult(success: false, message: L10n.t("error_wrong_catch_code", target.name))
        }
        if !connected {
            return CatchResult(success: false, message: L10n.t("error_catch_no_connection"))
        }

        let nowHunt = rt.huntingElapsedMs
        handleCatchEvent(sender: playerId, victimId: targetId, sinceHuntMs: nowHunt)
        publishEvent("CATCH", extra: ["victimId": targetId, "sinceHuntMs": nowHunt], qos: .qos1)

        var messageKey = "notify_caught"
        if zombieMode {
            messageKey = "notify_infected"
        } else if iceMode {
            messageKey = "notify_frozen"
        }
        return CatchResult(success: true, message: L10n.t(messageKey, target.name))
    }

    func handleCatchEvent(sender: String, victimId: String, sinceHuntMs: Int64) {
        guard let rt = runtime, !rt.ended, !victimId.isEmpty else { return }
        let settings = rt.lobby.settings
        if settings.isClassic {
            handleElimination(sender: sender, victimId: victimId, reason: "GEFANGEN")
            return
        }
        let selfVictim = victimId == playerId
        let catcher = findPlayer(sender)?.name ?? ""
        var changed = false
        if settings.isZombie {
            guard var victim = livePlayers[victimId], victim.alive,
                  !victim.isSeeker, !victim.infected else { return }
            victim.infected = true
            victim.infectedAtHuntMs = sinceHuntMs > 0 ? sinceHuntMs : rt.huntingElapsedMs
            victim.frozen = false
            victim.frozenSinceHuntMs = 0
            livePlayers[victimId] = victim
            changed = true
            if changed {
                notifyPlayersChanged()
                if selfVictim { onSelfInfected?(catcher) }
            }
        } else if settings.isIce {
            guard var victim = livePlayers[victimId], victim.alive,
                  victim.isHider, !victim.infected, !victim.frozen else { return }
            victim.frozen = true
            victim.frozenSinceHuntMs = sinceHuntMs > 0 ? sinceHuntMs : rt.huntingElapsedMs
            livePlayers[victimId] = victim
            changed = true
            if changed {
                notifyPlayersChanged()
                if selfVictim { onSelfFrozen?(catcher) }
            }
        }
        if changed && host {
            hostCheckEnd()
        }
    }

    func handleElimination(sender: String, victimId: String, reason: String) {
        guard let rt = runtime, !rt.ended, !victimId.isEmpty else { return }
        var changed = false
        let isSelf = victimId == playerId
        let assassinMode = rt.lobby.settings.isAssassin
        if var player = livePlayers[victimId], player.alive {
            player.alive = false
            player.eliminatedReason = reason
            player.connected = true
            player.frozen = false
            player.frozenSinceHuntMs = 0
            livePlayers[victimId] = player
            changed = true
        }
        if changed && assassinMode {
            _ = repairAssassinTargets()
        }
        if !changed { return }
        notifyPlayersChanged()
        if isSelf {
            onSelfEliminated?(reason)
        }
        if host {
            if assassinMode {
                publishAssassinTargets()
            }
            hostCheckEnd()
        }
    }

    @discardableResult
    func eliminateSelfByZone() -> Bool {
        guard let rt = runtime, !rt.ended, !rt.inHidePhase else { return false }
        guard var player = livePlayers[playerId], player.alive else { return false }
        player.alive = false
        player.eliminatedReason = "ZONE"
        livePlayers[playerId] = player
        publishEvent("OUT", extra: ["victimId": playerId, "reason": "ZONE"], qos: .qos1)
        notifyPlayersChanged()
        onSelfEliminated?("ZONE")
        if host {
            if rt.lobby.settings.isAssassin {
                _ = repairAssassinTargets()
                publishAssassinTargets()
            }
            hostCheckEnd()
        }
        return true
    }

    // MARK: - Assassin

    func javaStringHash(_ value: String) -> Int32 {
        var hash: Int32 = 0
        for unit in value.utf16 {
            hash = 31 &* hash &+ Int32(bitPattern: UInt32(unit))
        }
        return hash
    }

    private func javaShuffle(_ ids: inout [String], seed: Int64) {
        guard ids.count > 1 else { return }
        var random = JavaRandom(seed: seed)
        var index = ids.count - 1
        while index > 0 {
            let swap = random.nextInt(index + 1)
            ids.swapAt(index, swap)
            index -= 1
        }
    }

    func assignAssassinTargetsLocked(_ players: inout [Player]) {
        let seedId = gameId.isEmpty ? (lobby?.gameId ?? "") : gameId
        assignAssassinTargetsLocked(&players, seedGameId: seedId)
    }

    func assignAssassinTargetsLocked(_ players: inout [Player], seedGameId: String) {
        var ids: [String] = []
        for player in players where !player.id.isEmpty {
            ids.append(player.id)
        }
        if ids.count < 2 {
            for index in players.indices {
                players[index].targetId = ""
            }
            return
        }
        javaShuffle(&ids, seed: Int64(javaStringHash(seedGameId)))
        for index in 0..<ids.count {
            let id = ids[index]
            let target = ids[(index + 1) % ids.count]
            if let playerIndex = players.firstIndex(where: { $0.id == id }) {
                players[playerIndex].targetId = target
            }
        }
    }

    /// Repairs missing, dead or self-referencing assassin targets. A killer
    /// inherits the target chain of the eliminated player.
    @discardableResult
    func repairAssassinTargets() -> Bool {
        let alive = livePlayers.values
            .filter { $0.alive && $0.isAssassin }
            .sorted { $0.id < $1.id }
        if alive.count < 2 {
            var changed = false
            for player in alive where !player.targetId.isEmpty {
                guard var live = livePlayers[player.id] else { continue }
                live.targetId = ""
                livePlayers[player.id] = live
                changed = true
            }
            return changed
        }
        var changed = false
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
            if target.isEmpty || target == live.id {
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
        return changed
    }

    func publishAssassinTargets() {
        guard host else { return }
        var targets: [String: String] = [:]
        for player in livePlayers.values where player.isAssassin && player.alive {
            targets[player.id] = player.targetId
        }
        publishEvent("TARGETS", extra: ["targets": targets], qos: .qos1)
    }

    func handleTargetsEvent(_ o: [String: Any]) {
        guard !host, let targets = o.obj("targets") else { return }
        for (id, value) in targets {
            guard var player = livePlayers[id] else { continue }
            if let text = value as? String {
                player.targetId = text
            } else if let number = value as? NSNumber {
                player.targetId = number.stringValue
            } else {
                player.targetId = ""
            }
            livePlayers[id] = player
        }
        notifyPlayersChanged()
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

    func submitAssassinKill() -> CatchResult {
        guard let rt = runtime, !rt.ended else {
            return CatchResult(success: false, message: L10n.t("error_round_over"))
        }
        if rt.inHidePhase {
            return CatchResult(success: false, message: L10n.t("error_hide_running"))
        }
        let settings = rt.lobby.settings
        guard settings.isAssassin else {
            return CatchResult(success: false, message: L10n.t("error_only_assassin"))
        }
        guard let me = livePlayers[playerId], me.isAssassin, me.alive else {
            return CatchResult(success: false, message: L10n.t("error_you_out"))
        }
        if me.frozen {
            return CatchResult(success: false, message: L10n.t("error_frozen"))
        }
        if me.targetId.isEmpty {
            return CatchResult(success: false, message: L10n.t("error_no_target"))
        }
        guard let target = livePlayers[me.targetId], target.alive else {
            return CatchResult(success: false, message: L10n.t("game_target_none"))
        }
        if !target.hasLocation {
            return CatchResult(success: false, message: L10n.t("game_kill_no_position"))
        }
        guard let location = lastLocation else {
            return CatchResult(success: false, message: L10n.t("error_gps_missing_join"))
        }
        let distance = Geo.distance(location.lat, location.lng, target.lat, target.lng)
        let radius = max(10, settings.assassinKillRadiusMeters)
        if distance > Double(radius) {
            let distanceText = Geo.formatDistance(Int(distance.rounded()))
            let radiusText = Geo.formatDistance(radius)
            return CatchResult(success: false,
                               message: L10n.t("game_kill_too_far", distanceText, radiusText))
        }
        if !connected {
            return CatchResult(success: false, message: L10n.t("error_catch_no_connection"))
        }

        let targetName = target.name
        guard var victim = livePlayers[target.id], victim.alive else {
            return CatchResult(success: false, message: L10n.t("error_already_out", targetName))
        }
        guard var killer = livePlayers[playerId], killer.alive else {
            return CatchResult(success: false, message: L10n.t("error_you_out"))
        }
        victim.alive = false
        victim.eliminatedReason = "ATTENTAT"
        victim.frozen = false
        victim.frozenSinceHuntMs = 0
        livePlayers[victim.id] = victim
        killer.kills += 1
        livePlayers[killer.id] = killer
        _ = repairAssassinTargets()
        var newTargetName = ""
        if let updated = livePlayers[playerId], !updated.targetId.isEmpty,
           let next = livePlayers[updated.targetId] {
            newTargetName = next.name
        }
        let aliveAfter = countAliveAssassins()
        notifyPlayersChanged()
        publishEvent("KILL", extra: ["killerId": playerId, "victimId": target.id], qos: .qos1)
        if host {
            publishAssassinTargets()
            hostCheckEnd()
        }
        let message: String
        if aliveAfter <= 1 {
            message = L10n.t("game_kill_last", targetName)
        } else if !newTargetName.isEmpty {
            message = L10n.t("game_kill_success", targetName, newTargetName)
        } else {
            message = L10n.t("game_target_none")
        }
        return CatchResult(success: true, message: message)
    }

    func handleAssassinKillEvent(killerId: String, victimId: String) {
        guard let rt = runtime, !rt.ended, !victimId.isEmpty,
              !killerId.isEmpty, killerId != victimId else { return }
        guard rt.lobby.settings.isAssassin else { return }
        let isSelf = victimId == playerId
        guard var victim = livePlayers[victimId], victim.alive else { return }
        victim.alive = false
        victim.eliminatedReason = "ATTENTAT"
        victim.frozen = false
        victim.frozenSinceHuntMs = 0
        livePlayers[victimId] = victim
        if var killer = livePlayers[killerId], killer.alive, killer.isAssassin {
            killer.kills += 1
            livePlayers[killerId] = killer
        }
        _ = repairAssassinTargets()
        notifyPlayersChanged()
        if isSelf {
            onSelfEliminated?("ATTENTAT")
        }
        if host {
            publishAssassinTargets()
            hostCheckEnd()
        }
    }

    // MARK: - Ice mode

    func handleThawEvent(victimId: String, byId: String) {
        guard !victimId.isEmpty else { return }
        _ = applyThaw(victimId: victimId, byId: byId, announce: true)
    }

    @discardableResult
    func applyThaw(victimId: String, byId: String, announce: Bool) -> Bool {
        guard let rt = runtime, !rt.ended, !victimId.isEmpty else { return false }
        guard var player = livePlayers[victimId], player.alive, player.frozen else { return false }
        player.frozen = false
        player.frozenSinceHuntMs = 0
        livePlayers[victimId] = player
        iceThawHoldStart.removeValue(forKey: victimId)
        if announce {
            notifyPlayersChanged()
            if victimId == playerId {
                onSelfThawed?(findPlayer(byId)?.name ?? "")
            } else if byId == playerId {
                onTeammateThawed?(findPlayer(victimId)?.name ?? "", findPlayer(byId)?.name ?? "")
            }
        }
        return true
    }

    @discardableResult
    func applyMelt(victimId: String) -> Bool {
        guard let rt = runtime, !rt.ended, !victimId.isEmpty else { return false }
        let isSelf = victimId == playerId
        guard var player = livePlayers[victimId], player.alive, player.frozen else { return false }
        player.frozen = false
        player.frozenSinceHuntMs = 0
        player.alive = false
        player.eliminatedReason = "ERFROREN"
        livePlayers[victimId] = player
        iceThawHoldStart.removeValue(forKey: victimId)
        notifyPlayersChanged()
        if isSelf {
            onSelfEliminated?("ERFROREN")
        }
        return true
    }

    func startIceWatcher(_ rt: GameRuntime) {
        guard host, rt.lobby.settings.isIce else { return }
        iceWatchTimer?.invalidate()
        iceWatchTimer = makeGameTimer(1.0, repeats: true) { [weak self] in
            guard let self = self, self.host, let current = self.runtime,
                  current === rt, !current.ended else { return }
            self.tickIceWatcher(current)
        }
    }

    func tickIceWatcher(_ rt: GameRuntime) {
        let settings = rt.lobby.settings
        guard settings.isIce else { return }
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
                iceThawHoldStart.removeValue(forKey: player.id)
                continue
            }
            stillFrozen.insert(player.id)
            guard let helper = nearestThawHelper(snapshot, frozen: player, radius: radius) else {
                iceThawHoldStart.removeValue(forKey: player.id)
                continue
            }
            var started = iceThawHoldStart[player.id]
            if started == nil {
                iceThawHoldStart[player.id] = now
                started = now
            }
            if now - (started ?? now) >= holdMs {
                thawed.append((player.id, helper.id))
                iceThawHoldStart.removeValue(forKey: player.id)
            }
        }
        iceThawHoldStart = iceThawHoldStart.filter { stillFrozen.contains($0.key) }
        for id in melted {
            guard applyMelt(victimId: id) else { continue }
            publishEvent("OUT", extra: ["victimId": id, "reason": "ERFROREN"], qos: .qos1)
        }
        for (victimId, helperId) in thawed {
            guard applyThaw(victimId: victimId, byId: helperId, announce: true) else { continue }
            publishEvent("THAW", extra: ["victimId": victimId, "byId": helperId], qos: .qos1)
        }
        if !melted.isEmpty || !thawed.isEmpty {
            hostCheckEnd()
        }
    }

    func nearestThawHelper(_ players: [Player], frozen: Player, radius: Double) -> Player? {
        guard frozen.hasLocation else { return nil }
        var best: Player?
        var bestDistance = Double.greatestFiniteMagnitude
        for player in players {
            if player.id == frozen.id || !player.alive || player.frozen || player.infected
                || !player.isHider || !player.hasLocation {
                continue
            }
            let distance = Geo.distance(frozen.lat, frozen.lng, player.lat, player.lng)
            if distance <= radius && distance < bestDistance {
                bestDistance = distance
                best = player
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

    // MARK: - Host lobby actions

    func isAssassinLobbyLocked(_ snapshot: LobbySnapshot? = nil) -> Bool {
        guard let lobby = snapshot ?? lobby else { return false }
        return lobby.settings.isAssassin
    }

    func clearAssassinTargetsLocked(_ snapshot: inout LobbySnapshot) {
        for index in snapshot.players.indices {
            snapshot.players[index].targetId = ""
        }
        if snapshot.settings.isAssassin {
            snapshot.seekerMode = "RANDOM"
        }
    }

    func hasValidAssassinTargetsLocked(_ players: [Player]) -> Bool {
        if players.count < 2 { return false }
        var targets: Set<String> = []
        for player in players {
            let targetId = player.targetId
            if targetId.isEmpty || targetId == player.id { return false }
            if !players.contains(where: { $0.id == targetId }) { return false }
            if !targets.insert(targetId).inserted { return false }
        }
        return targets.count == players.count
    }

    func idKey(_ ids: [String]) -> String {
        return ids.sorted().joined(separator: ",")
    }

    func setSeekerChoice(mode: String, selectedIds: [String]) {
        guard host, var snapshot = lobby, snapshot.state == LobbySnapshot.stateLobby,
              !isAssassinLobbyLocked(snapshot) else { return }
        var clean: [String] = []
        if mode == "PLAYER" {
            for id in selectedIds where snapshot.hasPlayer(id) && !clean.contains(id) {
                clean.append(id)
            }
        }
        let maxSeekers = max(1, snapshot.players.count - 1)
        while clean.count > maxSeekers {
            clean.removeLast()
        }
        if clean.isEmpty {
            snapshot.seekerMode = "RANDOM"
            snapshot.setSeekerIds([])
        } else {
            snapshot.seekerMode = "PLAYER"
            snapshot.setSeekerIds(clean)
        }
        snapshot.updatedAt = AppTime.wallMs()
        lobby = snapshot
        publishLobby(snapshot, retained: true)
        notifyLobbyChanged()
    }

    func setSeekerChoice(mode: String, selectedId: String) {
        setSeekerChoice(mode: mode, selectedIds: selectedId.isEmpty ? [] : [selectedId])
    }

    func toggleSeeker(_ id: String) {
        guard host, let snapshot = lobby, snapshot.state == LobbySnapshot.stateLobby,
              !isAssassinLobbyLocked(snapshot) else { return }
        var ids = snapshot.seekerIds
        if let index = ids.firstIndex(of: id) {
            ids.remove(at: index)
        } else {
            ids.append(id)
        }
        setSeekerChoice(mode: ids.isEmpty ? "RANDOM" : "PLAYER", selectedIds: ids)
    }

    func rollRandomSeeker() {
        guard host, var snapshot = lobby, snapshot.state == LobbySnapshot.stateLobby,
              !snapshot.players.isEmpty, !isAssassinLobbyLocked(snapshot) else { return }
        let maxSeekers = max(1, snapshot.players.count - 1)
        let count = min(max(1, snapshot.seekerIds.count), maxSeekers)
        let previousKey = idKey(snapshot.seekerIds)
        var chosen: [String] = []
        for _ in 0..<20 {
            var pool = snapshot.players.map { $0.id }
            pool.shuffle()
            chosen = Array(pool.prefix(count))
            if idKey(chosen) != previousKey { break }
        }
        snapshot.seekerMode = "RANDOM"
        snapshot.setSeekerIds(chosen)
        snapshot.updatedAt = AppTime.wallMs()
        lobby = snapshot
        publishLobby(snapshot, retained: true)
        notifyLobbyChanged()
    }

    func setAssassinTargets(_ assignments: [String: String]) {
        guard host, var snapshot = lobby, snapshot.state == LobbySnapshot.stateLobby,
              isAssassinLobbyLocked(snapshot) else { return }
        var clean: [String: String] = [:]
        for player in snapshot.players {
            guard let targetId = assignments[player.id], !targetId.isEmpty,
                  targetId != player.id, snapshot.hasPlayer(targetId) else { return }
            clean[player.id] = targetId
        }
        if clean.count != snapshot.players.count { return }
        if Set(clean.values).count != snapshot.players.count { return }
        for index in snapshot.players.indices {
            snapshot.players[index].targetId = clean[snapshot.players[index].id] ?? ""
        }
        snapshot.seekerMode = "PLAYER"
        snapshot.setSeekerIds([])
        snapshot.updatedAt = AppTime.wallMs()
        lobby = snapshot
        publishLobby(snapshot, retained: true)
        notifyLobbyChanged()
    }

    func rollRandomAssassinTargets() {
        guard host, var snapshot = lobby, snapshot.state == LobbySnapshot.stateLobby,
              isAssassinLobbyLocked(snapshot), snapshot.players.count >= 2 else { return }
        var ids = snapshot.players.map { $0.id }
        ids.shuffle()
        for index in 0..<ids.count {
            let id = ids[index]
            let target = ids[(index + 1) % ids.count]
            if let playerIndex = snapshot.players.firstIndex(where: { $0.id == id }) {
                snapshot.players[playerIndex].targetId = target
            }
        }
        snapshot.seekerMode = "RANDOM"
        snapshot.setSeekerIds([])
        snapshot.updatedAt = AppTime.wallMs()
        lobby = snapshot
        publishLobby(snapshot, retained: true)
        notifyLobbyChanged()
    }

    func updateLobbySettings(_ settings: GameSettings) {
        guard host, var snapshot = lobby, snapshot.state == LobbySnapshot.stateLobby else { return }
        let previousMode = GameSettings.normalizeMode(snapshot.settings.mode)
        snapshot.settings = settings
        let mode = GameSettings.normalizeMode(snapshot.settings.mode)
        var selected = snapshot.seekerIds
        if mode == GameSettings.modeAssassin {
            selected = []
            if previousMode != GameSettings.modeAssassin {
                clearAssassinTargetsLocked(&snapshot)
            }
            if !hasValidAssassinTargetsLocked(snapshot.players) {
                snapshot.seekerMode = "RANDOM"
            }
        } else {
            clearAssassinTargetsLocked(&snapshot)
            let maxSeekers = max(1, snapshot.players.count - 1)
            while selected.count > maxSeekers {
                selected.removeLast()
            }
            snapshot.seekerMode = selected.isEmpty ? "RANDOM" : "PLAYER"
        }
        snapshot.setSeekerIds(selected)
        snapshot.updatedAt = AppTime.wallMs()
        lobby = snapshot
        publishLobby(snapshot, retained: true)
        notifyLobbyChanged()
    }

    func notifyLobbyChanged() {
        refreshPlayers()
        lobbyRevision += 1
        onLobbyChanged?(lobby)
    }

    @discardableResult
    func startGame() -> Bool {
        guard host, connected else {
            notifyError(L10n.t("error_no_connection"))
            return false
        }
        guard let location = lastLocation else {
            notifyError(L10n.t("error_gps_missing_join"))
            return false
        }
        guard var snapshot = lobby, snapshot.state == LobbySnapshot.stateLobby,
              runtime == nil else { return false }
        guard snapshot.players.count >= 2 else {
            notifyError(L10n.t("error_need_second_player"))
            return false
        }
        let activeSettings = snapshot.settings
        let mode = GameSettings.normalizeMode(activeSettings.mode)
        var chosen: [String] = []
        if mode == GameSettings.modeAssassin {
            let validTargets = hasValidAssassinTargetsLocked(snapshot.players)
            let manualTargets = validTargets && snapshot.seekerMode == "PLAYER"
            for index in snapshot.players.indices {
                snapshot.players[index].role = "ASSASSIN"
                snapshot.players[index].alive = true
                snapshot.players[index].connected = true
                snapshot.players[index].eliminatedReason = ""
                snapshot.players[index].infected = false
                snapshot.players[index].frozen = false
                snapshot.players[index].kills = 0
                snapshot.players[index].infectedAtHuntMs = 0
                snapshot.players[index].frozenSinceHuntMs = 0
                if !validTargets {
                    snapshot.players[index].targetId = ""
                }
            }
            if !validTargets {
                let seedId = gameId.isEmpty ? snapshot.gameId : gameId
                assignAssassinTargetsLocked(&snapshot.players, seedGameId: seedId)
            }
            snapshot.seekerMode = manualTargets ? "PLAYER" : "RANDOM"
            snapshot.setSeekerIds(chosen)
        } else {
            for id in snapshot.seekerIds where snapshot.hasPlayer(id) && !chosen.contains(id) {
                chosen.append(id)
            }
            let maxSeekers = max(1, snapshot.players.count - 1)
            while chosen.count > maxSeekers {
                chosen.removeLast()
            }
            if chosen.isEmpty {
                let index = Int.random(in: 0..<snapshot.players.count)
                chosen.append(snapshot.players[index].id)
            }
            for index in snapshot.players.indices {
                let isSeeker = chosen.contains(snapshot.players[index].id)
                snapshot.players[index].role = isSeeker ? "SEEKER" : "HIDER"
                snapshot.players[index].alive = true
                snapshot.players[index].connected = true
                snapshot.players[index].eliminatedReason = ""
                snapshot.players[index].infected = false
                snapshot.players[index].frozen = false
                snapshot.players[index].kills = 0
                snapshot.players[index].infectedAtHuntMs = 0
                snapshot.players[index].frozenSinceHuntMs = 0
                snapshot.players[index].targetId = ""
            }
            snapshot.seekerMode = "PLAYER"
            snapshot.setSeekerIds(chosen)
        }
        snapshot.settings.mode = mode
        snapshot.state = LobbySnapshot.stateRunning
        snapshot.updatedAt = AppTime.wallMs()
        gameId = snapshot.gameId
        let finalLobby = snapshot
        livePlayers = [:]
        for player in finalLobby.players {
            livePlayers[player.id] = player
        }
        if let local = livePlayers[playerId], local.isHider {
            generateCatchCodeIfNeeded()
        } else {
            myCatchCode = ""
            myCatchHash = ""
        }
        resetChat()
        huntStartNotified = false
        lastZonePercent = 100
        resetRoundStats()
        resetShopState()
        pingSnapshot = []
        lastPingAtMs = 0
        outsideSinceMs = 0
        zoneWarningSeconds = 0
        iceThawHoldStart = [:]
        meetupActive = false
        meetupRemainingMs = 0
        let rt = GameRuntime(lobby: finalLobby, centerLat: location.lat, centerLng: location.lng,
                             startedUptimeMs: AppTime.nowMs())
        runtime = rt
        lobby = finalLobby
        joinTimeoutTimer?.invalidate()
        joinTimeoutTimer = nil
        stopHostKeepalive()
        startReplay(finalLobby, rt)
        startHeartbeat()
        startPhaseWatchers(rt)
        startHostTimers(rt)
        notifyGameStarted()
        publishLobby(finalLobby, retained: true)
        var event = baseEvent("START")
        event["snapshot"] = finalLobby.json
        event["centerLat"] = rt.centerLat
        event["centerLng"] = rt.centerLng
        publishRaw(eventTopic, event, retained: false, qos: .qos1)
        return true
    }

    // MARK: - Counts and ending

    func countAliveSeekers() -> Int {
        return livePlayers.values.filter { $0.isSeeker && $0.alive }.count
    }

    func countAliveHiders() -> Int {
        return livePlayers.values.filter { $0.isHider && $0.alive }.count
    }

    func countAliveSurvivors() -> Int {
        return livePlayers.values.filter { $0.isSurvivor && $0.alive }.count
    }

    func countAliveZombies() -> Int {
        return livePlayers.values.filter { $0.isZombie && $0.alive }.count
    }

    func countActiveHiders() -> Int {
        return livePlayers.values.filter { $0.isHider && !$0.infected && $0.alive && !$0.frozen }.count
    }

    func countAliveAssassins() -> Int {
        return livePlayers.values.filter { $0.isAssassin && $0.alive }.count
    }

    func lastAliveAssassin() -> String {
        return livePlayers.values.first(where: { $0.isAssassin && $0.alive })?.id ?? ""
    }

    func leadingAssassin() -> String {
        var best: Player?
        for player in livePlayers.values where player.isAssassin && player.alive {
            if let current = best {
                if player.kills > current.kills
                    || (player.kills == current.kills && player.id < current.id) {
                    best = player
                }
            } else {
                best = player
            }
        }
        return best?.id ?? ""
    }

    func hostCheckEnd() {
        guard host, let targetRuntime = runtime, !targetRuntime.ended else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
            guard let self = self, self.host, let rt = self.runtime,
                  rt === targetRuntime, !rt.ended else { return }
            let settings = rt.lobby.settings
            if settings.isZombie {
                if self.countAliveZombies() == 0 {
                    self.finishHostGame(reason: "ZOMBIES_RAUS", winner: "SURVIVORS")
                } else if self.countAliveSurvivors() == 0 {
                    self.finishHostGame(reason: "ALLE_INFIZIERT", winner: "ZOMBIES")
                }
                return
            }
            if settings.isIce {
                if self.countAliveSeekers() == 0 {
                    self.finishHostGame(reason: "SUCHER_RAUS", winner: "HIDERS")
                } else if self.countActiveHiders() == 0 {
                    self.finishHostGame(reason: "ALLE_EINGEFROREN", winner: "ICE")
                }
                return
            }
            if settings.isAssassin {
                let last = self.lastAliveAssassin()
                if self.countAliveAssassins() <= 1 {
                    self.finishHostGame(reason: "LETZTER_ATTENTAETER",
                                        winner: last.isEmpty ? "" : "ASSASSIN:" + last)
                }
                return
            }
            let aliveSeekers = self.countAliveSeekers()
            let aliveHiders = self.countAliveHiders()
            if aliveSeekers == 0 {
                self.finishHostGame(reason: "SUCHER_RAUS", winner: "HIDERS")
            } else if aliveHiders == 0 {
                self.finishHostGame(reason: "ALLE_RAUS", winner: "SEEKER")
            }
        }
    }

    func finishHostTimeUp() {
        guard host, let rt = runtime, !rt.ended else { return }
        let settings = rt.lobby.settings
        if settings.isZombie {
            let survivorsLeft = countAliveSurvivors() > 0
            finishHostGame(reason: "ZEIT_ZOMBIE", winner: survivorsLeft ? "SURVIVORS" : "ZOMBIES")
            return
        }
        if settings.isIce {
            let hidersLeft = countActiveHiders() > 0
            finishHostGame(reason: "ZEIT_EIS", winner: hidersLeft ? "HIDERS" : "ICE")
            return
        }
        if settings.isAssassin {
            let leader = leadingAssassin()
            finishHostGame(reason: "ZEIT_ATTENTAETER",
                           winner: leader.isEmpty ? "" : "ASSASSIN:" + leader)
            return
        }
        finishHostGame(reason: "ZEIT", winner: countAliveHiders() > 0 ? "HIDERS" : "SEEKER")
    }

    func endGameAsHost() {
        guard host else { return }
        finishHostGame(reason: "HOST_BEENDET", winner: "")
    }

    func finishHostGame(reason: String, winner: String) {
        guard host, let rt = runtime, !rt.ended else { return }
        rt.ended = true
        rt.endReason = reason
        rt.winner = winner
        var endedSnapshot: LobbySnapshot
        if var current = lobby {
            current.state = LobbySnapshot.stateEnded
            current.updatedAt = AppTime.wallMs()
            lobby = current
            endedSnapshot = current
        } else {
            endedSnapshot = rt.lobby
            endedSnapshot.state = LobbySnapshot.stateEnded
            endedSnapshot.updatedAt = AppTime.wallMs()
            lobby = endedSnapshot
        }
        stopHostTimers()
        stopHeartbeat()
        stopPhaseWatchers()
        stopMeetupWatch()
        _ = finalizeReplay(reason: reason, winner: winner)
        notifyGameEnded(reason: reason, winner: winner)
        publishEvent("END", extra: ["reason": reason, "winner": winner], qos: .qos1)
        var copy = endedSnapshot
        copy.updatedAt = AppTime.wallMs()
        publishLobby(copy, retained: true)
        refreshPlayers()
    }

    func notifyGameStarted() {
        phase = .game
        busy = false
        statusText = ""
        tick = AppTime.wallMs()
        onGameStarted?()
    }

    func notifyGameEnded(reason: String, winner: String) {
        tick = AppTime.wallMs()
        refreshPlayers()
        onGameEnded?(reason, winner)
    }
}
