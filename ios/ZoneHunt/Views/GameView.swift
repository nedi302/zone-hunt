import SwiftUI
import MapKit

// MARK: - GameView Main View

struct GameView: View {
    @ObservedObject var client: GameClient
    @ObservedObject var location: LocationService

    @State private var showChat = false
    @State private var showAction = false
    @State private var showHelp = false
    @State private var showLeave = false
    @State private var showEndRound = false
    @State private var resultsDismissed = false
    @State private var codeVisible = false
    @State private var codeToken = 0
    @State private var recenter = 0

    private var runtime: GameRuntime? { client.runtime }

    var body: some View {
        ZStack {
            if let rt = runtime {
                GameMapView(zoneFrame: rt.zoneFrame,
                            players: client.visibleMapPlayers(),
                            isOutside: client.zoneWarningSeconds > 0,
                            recenterToken: recenter,
                            onSelect: { player in
                                // Handle player selection (for overview, chat targeting)
                                // Forward to appropriate handler based on mode
                            })
                    .ignoresSafeArea()

                VStack(spacing: 8) {
                    topBar(rt)
                    bannerStack(rt)
                    Spacer(minLength: 0)
                    if rt.ended {
                        if resultsDismissed {
                            endedMapControls(rt)
                        }
                    } else {
                        bottomControls(rt)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.top, 6)
                .padding(.bottom, 10)

                if rt.ended && !resultsDismissed {
                    resultsOverlay(rt)
                }

                if codeVisible {
                    codeOverlay
                }
            } else {
                AppBackground()
                ProgressView().tint(Theme.mint)
            }
        }
        .sheet(isPresented: $showChat) {
            ChatView(client: client)
        }
        .sheet(isPresented: $showAction) {
            GameActionView(client: client)
        }
        .sheet(isPresented: $showHelp) {
            GameHelpView(client: client)
        }
        .confirmationDialog(L10n.t("game_leave_title"), isPresented: $showLeave,
                            titleVisibility: .visible) {
            Button(L10n.t("game_leave_game"), role: .destructive) {
                client.leaveSession()
            }
            Button(L10n.t("cancel"), role: .cancel) {}
        } message: {
            Text(L10n.t(client.isHost ? "game_leave_message_host" : "game_leave_message_guest"))
        }
        .confirmationDialog(L10n.t("game_end_round_title"), isPresented: $showEndRound,
                            titleVisibility: .visible) {
            Button(L10n.t("game_end"), role: .destructive) {
                client.endGameAsHost()
            }
            Button(L10n.t("cancel"), role: .cancel) {}
        } message: {
            Text(L10n.t("game_end_round_message"))
        }
        .alert(L10n.t("app_name"), isPresented: Binding(
            get: { client.errorMessage != nil },
            set: { if !$0 { client.errorMessage = nil } }
        )) {
            Button(L10n.t("ok"), role: .cancel) { client.errorMessage = nil }
        } message: {
            Text(client.errorMessage ?? "")
        }
        .onChange(of: client.meetupActive) { active in
            if active { resultsDismissed = true }
        }
        // Code auto-hide timer
        .onAppear {
            // Clean up code overlay after 30 seconds if still visible
            DispatchQueue.main.asyncAfter(deadline: .now() + 30) {
                if codeVisible { hideCode() }
            }
        }
    }

    // MARK: - Top HUD

    private func topBar(_ rt: GameRuntime) -> some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                rolePill
                Spacer()
                connectionPill
                Button {
                    recenter += 1
                } label: {
                    Image(systemName: "location.fill")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(.white)
                        .frame(width: 32, height: 32)
                        .background(Circle().fill(Theme.cardStrong))
                }
                menuButton(rt)
            }
            HStack(spacing: 8) {
                GameStatCard(label: L10n.t("game_time"),
                             value: timerText(rt),
                             tint: rt.inHidePhase ? Theme.orange : Theme.mint)
                GameStatCard(label: L10n.t("game_zone_label"),
                             value: zoneValue(rt),
                             tint: client.zoneWarningSeconds > 0 ? Theme.red : Theme.mint)
                GameStatCard(label: aliveLabel(rt),
                             value: aliveValue(rt),
                             tint: Theme.orange)
            }
        }
    }

    private var rolePill: some View {
        HStack(spacing: 6) {
            if let me = client.me {
                Circle()
                    .fill(Theme.roleColor(for: me, inSettings: runtime?.lobby.settings))
                    .frame(width: 7, height: 7)
                Text(client.myRoleName)
                    .font(.system(size: 11, weight: .black, design: .rounded))
                    .tracking(1)
                    .foregroundColor(Theme.roleColor(for: me, inSettings: runtime?.lobby.settings))
            } else {
                Text(L10n.t("game_in_game"))
                    .font(.system(size: 11, weight: .black, design: .rounded))
                    .foregroundColor(Theme.mint)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(Capsule().fill(Theme.cardStrong))
        .overlay(Capsule().stroke(Theme.border, lineWidth: 1))
    }

    private var connectionPill: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(client.connected ? Theme.mint : Theme.orange)
                .frame(width: 7, height: 7)
            if !client.connected {
                Text(L10n.t("game_reconnecting"))
                    .font(.system(size: 9, weight: .bold, design: .rounded))
                    .foregroundColor(Theme.orange)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 7)
        .background(Capsule().fill(Theme.cardStrong))
    }

    private func menuButton(_ rt: GameRuntime) -> some View {
        Menu {
            Button {
                showHelp = true
            } label: {
                Label(L10n.t("game_help_rules"), systemImage: "questionmark.circle")
            }
            Button {
                showChat = true
            } label: {
                Label(L10n.t("chat_title"), systemImage: "bubble.left.and.bubble.right")
            }
            if client.isHost && !rt.ended {
                Button {
                    showEndRound = true
                } label: {
                    Label(L10n.t("game_end_round"), systemImage: "flag.checkered")
                }
            }
            Button(role: .destructive) {
                showLeave = true
            } label: {
                Label(L10n.t("game_leave_game"), systemImage: "rectangle.portrait.and.arrow.right")
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 14, weight: .bold))
                .foregroundColor(.white)
                .frame(width: 32, height: 32)
                .background(Circle().fill(Theme.cardStrong))
        }
    }

    private func zoneValue(_ rt: GameRuntime) -> String {
        let settings = runtime?.lobby.settings
        if settings?.isZombie == true {
            return "\(rt.currentRadiusMeters) m"
        }
        if settings?.isIce == true {
            return "\(rt.currentRadiusMeters) m"
        }
        if settings?.isAssassin == true {
            return "\(rt.currentRadiusMeters) m"
        }
        // Classic mode
        return "\(rt.currentRadiusMeters) m"
    }

    // MARK: - Banners

    private func bannerStack(_ rt: GameRuntime) -> some View {
        VStack(spacing: 6) {
            if rt.isMeetupActive {
                meetupBanner(rt)
            }
            if rt.inHidePhase {
                hidePhaseBanner(rt)
            }
            if !rt.ended && !rt.inHidePhase && client.zoneWarningSeconds > 0,
               let me = client.me, me.alive {
                zoneBanner
            }
            if !rt.ended && !rt.inHidePhase && pingBannerVisible {
                pingBanner
            }
            if !rt.ended, let me = client.me, me.alive, me.frozen {
                frozenBanner(rt, me)
            }
            if !rt.ended, let me = client.me, me.alive, let protection = protectionSeconds(me), protection > 0 {
                infectedBanner(protection)
            }
        }
    }

    private func meetupBanner(_ rt: GameRuntime) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "dot.radiowaves.left.and.right")
                .font(.system(size: 12, weight: .bold))
                .foregroundColor(Theme.mint)
            Text(L10n.t("game_meetup_title"))
                .font(.system(size: 11, weight: .black, design: .rounded))
                .tracking(1.4)
                .foregroundColor(Theme.mint)
            Text(L10n.t("game_meetup_banner", Geo.formatClock(rt.meetupRemainingMs)))
                .font(.system(size: 12, weight: .bold, design: .rounded))
                .foregroundColor(.white)
                .monospacedDigit()
            Spacer()
            if client.isHost {
                Button {
                    client.endMeetupAsHost()
                } label: {
                    Text(L10n.t("game_meetup_stop"))
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .foregroundColor(Theme.red)
                }
            }
            Button {
                showChat = true
            } label: {
                Image(systemName: "bubble.left.fill")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(Theme.textSecondary)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Theme.background.opacity(0.92))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Theme.mint.opacity(0.35), lineWidth: 1)
        )
    }

    private func hidePhaseBanner(_ rt: GameRuntime) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "eye.slash.fill")
                .font(.system(size: 14, weight: .bold))
                .foregroundColor(Theme.orange)
            VStack(alignment: .leading, spacing: 1) {
                Text(L10n.t("game_hide_phase"))
                    .font(.system(size: 11, weight: .black, design: .rounded))
                    .tracking(1.4)
                    .foregroundColor(Theme.orange)
                Text(hideSubtitle(rt))
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundColor(.white)
                    .lineLimit(2)
            }
            Spacer()
            Text(Geo.formatClock(rt.hideRemainingMs))
                .font(.system(size: 22, weight: .black, design: .monospaced))
                .foregroundColor(Theme.orange)
                .monospacedDigit()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Theme.background.opacity(0.92))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Theme.orange.opacity(0.4), lineWidth: 1)
        )
    }

    private var zoneBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 13, weight: .bold))
            Text(L10n.t("game_outside_zone"))
                .font(.system(size: 12, weight: .bold, design: .rounded))
            Spacer()
            Text("\(client.zoneWarningSeconds) s")
                .font(.system(size: 13, weight: .black, design: .rounded))
                .monospacedDigit()
        }
        .foregroundColor(.white)
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Theme.red.opacity(0.88))
        )
    }

    private var pingBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "antenna.radiowaves.left.and.right")
                .font(.system(size: 13, weight: .bold))
            Text(L10n.t("game_ping_banner_long"))
                .font(.system(size: 12, weight: .bold, design: .rounded))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .foregroundColor(.black)
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Theme.orange)
        )
    }

    private func frozenBanner(_ rt: GameRuntime, _ me: Player) -> some View {
        let melt = Int64(max(20, rt.lobby.settings.iceMeltSeconds)) * 1000
        let remaining = max(0, melt - (rt.huntingElapsedMs - me.frozenSinceHuntMs))
        return HStack(spacing: 10) {
            Image(systemName: "snowflake")
                .font(.system(size: 16, weight: .bold))
                .foregroundColor(Theme.cyan)
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.t("game_frozen_title"))
                    .font(.system(size: 11, weight: .black, design: .rounded))
                    .tracking(1.4)
                    .foregroundColor(Theme.cyan)
                Text(L10n.t("game_frozen_text",
                            rt.lobby.settings.iceThawRadiusMeters,
                            rt.lobby.settings.iceThawHoldSeconds,
                            Geo.formatClock(remaining)))
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundColor(.white)
                    .fixedSize(horizontal: false, vertical: true)
                Text(L10n.t("game_frozen_cannot_act"))
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .foregroundColor(Theme.textSecondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Theme.background.opacity(0.94))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Theme.cyan.opacity(0.5), lineWidth: 1)
        )
    }

    private func infectedBanner(_ seconds: Int) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "bolt.heart.fill")
                .font(.system(size: 13, weight: .bold))
            Text(L10n.t("game_infected_banner", seconds))
                .font(.system(size: 12, weight: .bold, design: .rounded))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .foregroundColor(.white)
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Theme.purple.opacity(0.85))
        )
    }

    // MARK: - Bottom controls

    private func bottomControls(_ rt: GameRuntime) -> some View {
        VStack(spacing: 8) {
            if let me = client.me, !me.alive {
                outCard(me)
            } else {
                objectiveCard(rt)
                HStack(spacing: 8) {
                    actionButton(icon: "bubble.left.and.bubble.right",
                                 title: L10n.t("chat_title"),
                                 tint: Theme.mint) {
                        showChat = true
                    }
                    if canAct(rt) {
                        actionButton(icon: actionIcon(rt),
                                     title: actionTitle(rt),
                                     tint: Theme.red, primary: true) {
                            showAction = true
                        }
                    }
                }
            }
        }
    }

    private func objectiveCard(_ rt: GameRuntime) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "target")
                .font(.system(size: 13, weight: .bold))
                .foregroundColor(Theme.mint)
            .padding(.top, 1)
            VStack(alignment: .leading, spacing: 2) {
                Text(objectiveTitle(rt))
                    .font(.system(size: 10, weight: .black, design: .rounded))
                    .tracking(1.2)
                    .foregroundColor(Theme.mint)
                Text(objectiveText(rt))
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundColor(.white)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Theme.background.opacity(0.88))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Theme.border, lineWidth: 1)
        )
    }

    private func outCard(_ me: Player) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(L10n.t("game_out_title"))
                .font(.system(size: 11, weight: .black, design: .rounded))
                .tracking(1.4)
                .foregroundColor(Theme.red)
            Text(outReasonText(me.eliminatedReason))
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .foregroundColor(.white)
                .fixedSize(horizontal: false, vertical: true)
            Text(L10n.t("out_watch_suffix"))
                .font(.system(size: 10, weight: .medium, design: .rounded))
                .foregroundColor(Theme.textSecondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Theme.background.opacity(0.9))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Theme.red.opacity(0.45), lineWidth: 1)
        )
    }

    private func actionButton(icon: String, title: String, tint: Color,
                               primary: Bool = false,
                               action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .bold))
                Text(title)
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .foregroundColor(primary ? .black : tint)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(primary ? tint : Theme.cardStrong)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(primary ? tint : Theme.border, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Ended map controls

    private func endedMapControls(_ rt: GameRuntime) -> some View {
        HStack(spacing: 8) {
            Button {
                resultsDismissed = false
            } label: {
                Label(L10n.t("game_meetup_results"), systemImage: "list.bullet.rectangle")
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .foregroundColor(.black)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(Capsule().fill(Theme.mint))
            }
            Spacer()
            Button {
                showChat = true
            } label: {
                Image(systemName: "bubble.left.and.bubble.right.fill")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(.white)
                    .padding(11)
                    .background(Circle().fill(Theme.cardStrong))
            }
            if !rt.isMeetupActive {
                Button {
                    startMeetup()
                } label: {
                    Label(L10n.t("game_end_meetup_show"), systemImage: "map.fill")
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                        .foregroundColor(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(Capsule().fill(Theme.cardStrong))
                }
            }
        }
    }

    // MARK: - Results overlay

    private func resultsOverlay(_ rt: GameRuntime) -> some View {
        ZStack {
            LinearGradient(colors: [Theme.backgroundTop.opacity(0.97), Theme.background.opacity(0.99)],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
            ScrollView(showsIndicators: false) {
                VStack(spacing: 16) {
                    resultsHeader(rt)
                    resultsStats(rt)
                    meetupControls(rt)
                    HStack(spacing: 8) {
                        Button {
                            showChat = true
                        } label: {
                            Label(L10n.t("chat_title"), systemImage: "bubble.left.and.bubble.right")
                        }
                        .buttonStyle(SecondaryButtonStyle())
                        Button {
                            showLeave = true
                        } label: {
                            Label(L10n.t("game_leave_game"), systemImage: "rectangle.portrait.and.arrow.right")
                        }
                        .buttonStyle(SecondaryButtonStyle())
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 26)
                .padding(.bottom, 30)
            }
        }
        .transition(.opacity)
    }

    private func resultsHeader(_ rt: GameRuntime) -> some View {
        VStack(spacing: 10) {
            Capsule()
                .fill(badgeColor(rt).opacity(0.16))
                .frame(height: 26)
                .overlay(
                    Text(badgeText(rt))
                        .font(.system(size: 10, weight: .black, design: .rounded))
                        .tracking(1.6)
                        .foregroundColor(badgeColor(rt))
                )
                .fixedSize()
            Text(endTitle(rt))
                .font(.system(size: 30, weight: .black, design: .rounded))
                .foregroundColor(iWon(rt) ? Theme.mint : .white)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Text(endReasonText(rt))
                .font(.system(size: 13, weight: .medium, design: .rounded))
                .foregroundColor(Theme.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 16)
        .padding(.horizontal, 14)
        .cardStyle()
    }

    private func resultsStats(_ rt: GameRuntime) -> some View {
        HStack(spacing: 8) {
            ResultStat(label: L10n.t("game_time"), value: resultDuration(rt))
            ResultStat(label: mainStatLabel(rt), value: mainStatValue(rt))
            ResultStat(label: thirdStatLabel(rt), value: thirdStatValue(rt))
        }
    }

    private func meetupControls(_ rt: GameRuntime) -> some View {
        VStack(spacing: 8) {
            Button {
                if rt.isMeetupActive {
                    resultsDismissed = true
                } else {
                    startMeetup()
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "map.fill")
                    Text(rt.isMeetupActive
                         ? L10n.t("game_meetup_banner", Geo.formatClock(rt.meetupRemainingMs))
                         : L10n.t("game_end_meetup"))
                }
            }
            .buttonStyle(PrimaryButtonStyle())
            if rt.isMeetupActive && client.isHost {
                Button {
                    client.endMeetupAsHost()
                } label: {
                    Text(L10n.t("game_meetup_stop"))
                }
                .buttonStyle(SecondaryButtonStyle())
            }
            Text(L10n.t("game_meetup_started"))
                .font(.system(size: 10, weight: .medium, design: .rounded))
                .foregroundColor(Theme.textSecondary)
        }
    }

    // MARK: - Catch code

    private var codeOverlay: some View {
        ZStack {
            Color.black.opacity(0.6)
                .ignoresSafeArea()
                .onTapGesture { hideCode() }
            VStack(spacing: 14) {
                Text(L10n.t("game_your_catch_code"))
                    .font(.system(size: 11, weight: .black, design: .rounded))
                    .tracking(2)
                    .foregroundColor(Theme.mint)
                Text(client.myCatchCode.isEmpty ? "••••" : client.myCatchCode)
                    .font(.system(size: 52, weight: .black, design: .monospaced))
                    .tracking(8)
                    .foregroundColor(.white)
                    .monospacedDigit()
                Text(client.myCatchCode.isEmpty
                     ? L10n.t("game_catch_code_preparing")
                     : L10n.t("game_code_visible_30"))
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundColor(Theme.textSecondary)
                    .multilineTextAlignment(.center)
                Text(L10n.t("game_code_hint"))
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .foregroundColor(Theme.textSecondary)
                    .multilineTextAlignment(.center)
                Button {
                    hideCode()
                } label: {
                    Text(L10n.t("hide"))
                }
                .buttonStyle(SecondaryButtonStyle())
            }
            .padding(22)
            .frame(maxWidth: 300)
            .background(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(Theme.backgroundTop)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .stroke(Theme.mint.opacity(0.35), lineWidth: 1)
            )
        }
    }

    private func revealCode() {
        codeVisible = true
        codeToken += 1
        let token = codeToken
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) {
            if codeToken == token { codeVisible = false }
        }
    }

    private func hideCode() {
        codeVisible = false
        codeToken += 1
    }

    // MARK: - Helpers

    private func timerText(_ rt: GameRuntime) -> String {
        return rt.inHidePhase ? Geo.formatClock(rt.hideRemainingMs) : Geo.formatClock(rt.remainingMs)
    }

    private func hideSubtitle(_ rt: GameRuntime) -> String {
        if let me = client.me, !me.isSeeker {
            return L10n.t("game_wait_hide", Int(ceil(Double(rt.hideRemainingMs) / 1000.0)))
        }
        return L10n.t("game_hide_phase_sub")
    }

    private func aliveLabel(_ rt: GameRuntime) -> String {
        return L10n.t("game_alive_label")
    }

    private func aliveValue(_ rt: GameRuntime) -> String {
        let settings = rt.lobby.settings
        if settings.isZombie {
            return "\(client.aliveCount { $0.isSurvivor })"
        }
        if settings.isIce {
            return "\(client.activeHiderCount())"
        }
        if settings.isAssassin {
            return "\(client.aliveCount { $0.isAssassin })"
        }
        let total = client.players.filter { $0.isHider }.count
        return "\(client.aliveCount { $0.isHider }) / \(total)"
    }

    private func protectionSeconds(_ me: Player) -> Int? {
        let remaining = client.zombieProtectionRemainingMs(me)
        guard remaining > 0 else { return nil }
        return Int(ceil(Double(remaining) / 1000.0))
    }

    private var pingBannerVisible: Bool {
        let last = client.lastPingAtMs
        return last > 0 && AppTime.nowMs() - last < 4000
    }

    private func canAct(_ rt: GameRuntime) -> Bool {
        guard let me = client.me, me.alive, !me.frozen else { return false }
        if rt.lobby.settings.isAssassin {
            return me.isAssassin && client.myAssassinTarget()?.alive == true
        }
        return client.canCatchNow()
    }

    private func actionTitle(_ rt: GameRuntime) -> String {
        let settings = rt.lobby.settings
        if settings.isAssassin { return L10n.t("game_kill") }
        if settings.isZombie { return L10n.t("game_infect") }
        if settings.isIce { return L10n.t("game_freeze") }
        return L10n.t("game_catch")
    }

    private func actionIcon(_ rt: GameRuntime) -> String {
        rt.lobby.settings.isAssassin ? "scope" : "hand.raised.fill"
    }

    private func objectiveTitle(_ rt: GameRuntime) -> String {
        let settings = rt.lobby.settings
        if settings.isZombie {
            return L10n.t("mode_zombie")
        }
        if settings.isIce {
            return L10n.t("mode_ice")
        }
        if settings.isAssassin {
            return L10n.t("mode_assassin")
        }
        return L10n.t("mode_classic")
    }

    private func objectiveText(_ rt: GameRuntime) -> String {
        let settings = rt.lobby.settings
        guard let me = client.me else { return "" }
        if settings.isZombie {
            return L10n.t(me.isZombie ? "game_zombie_objective" : "game_survivor_objective")
        }
        if settings.isIce {
            return L10n.t(me.isSeeker ? "game_ice_hunter_objective" : "game_ice_objective")
        }
        if settings.isAssassin {
            return L10n.t("game_assassin_objective")
        }
        return L10n.t(me.isSeeker ? "game_intro_text_seeker" : "game_intro_text_hider")
    }

    private func outReasonText(_ reason: String) -> String {
        switch reason {
        case "ZONE": return L10n.t("out_reason_zone")
        case "GEFANGEN":
            let settings = runtime?.lobby.settings
            if settings?.isZombie ?? false { return L10n.t("out_reason_zombie") }
            if settings?.isIce ?? false { return L10n.t("out_reason_ice") }
            return L10n.t("out_reason_caught")
        case "ERFROREN": return L10n.t("out_reason_frozen")
        case "ATTENTAT": return L10n.t("out_reason_assassin")
        case "VERLASSEN": return L10n.t("out_reason_left")
        default: return L10n.t("out_reason_default")
        }
    }

    private func startMeetup() {
        client.startMeetup()
        if client.runtime?.isMeetupActive == true {
            resultsDismissed = true
        }
    }

    // MARK: - Result helpers

    private func iWon(_ rt: GameRuntime) -> Bool {
        let winner = rt.winner
        guard !winner.isEmpty, let me = client.me else { return false }
        switch winner {
        case "SEEKER", "ICE": return me.isSeeker
        case "HIDERS": return me.isHider
        case "ZOMBIES": return me.isZombie
        case "SURVIVORS": return me.isSurvivor
        default:
            if winner.hasPrefix("ASSASSIN:") {
                return me.id == String(winner.dropFirst("ASSASSIN:".count))
            }
            return false
        }
    }

    private func badgeText(_ rt: GameRuntime) -> String {
        if rt.winner.isEmpty { return L10n.t("game_aborted") }
        if iWon(rt) {
            return rt.winner.hasPrefix("ASSASSIN:") ? L10n.t("game_you_win") : L10n.t("game_your_team_wins")
        }
        return L10n.t("game_round_ended")
    }

    private func badgeColor(_ rt: GameRuntime) -> Color {
        return iWon(rt) ? Theme.mint : Theme.textSecondary
    }

    private func endTitle(_ rt: GameRuntime) -> String {
        let winner = rt.winner
        if winner.isEmpty { return L10n.t("game_round_ended") }
        switch winner {
        case "SEEKER":
            let seekers = client.players.filter { $0.isSeeker }.count
            return L10n.t(seekers > 1 ? "game_winners_seekers" : "game_winner_seeker")
        case "HIDERS":
            return L10n.t("game_winners_hiders")
        case "ZOMBIES":
            return L10n.t("game_winners_zombies")
        case "SURVIVORS":
            return L10n.t("game_winner_survivors")
        case "ICE":
            return L10n.t("game_winner_ice_hunter")
        default:
            if winner.hasPrefix("ASSASSIN:") {
                let id = String(winner.dropFirst("ASSASSIN:".count))
                if id == client.playerId { return L10n.t("game_you_are_last") }
                let name = client.players.first { $0.id == id }?.name ?? "?"
                return L10n.t("game_winner_assassin", name)
            }
            return L10n.t("game_round_ended")
        }
    }

    private func endReasonText(_ rt: GameRuntime) -> String {
        let settings = rt.lobby.settings
        switch rt.endReason {
        case "ALLE_RAUS":
            return L10n.t("end_all_out")
        case "ZEIT":
            return L10n.t(rt.winner == "HIDERS" ? "end_time_hiders" : "end_time_seekers")
        case "SUCHER_RAUS":
            return L10n.t(settings.isIce ? "end_ice_hunter_out" : "end_seekers_out")
        case "SUCHER_VERLASSEN":
            return L10n.t(settings.isIce ? "end_ice_hunter_left" : "end_seekers_left")
        case "HOST_BEENDET":
            return L10n.t("end_host_ended")
        case "ALLE_INFIZIERT":
            return L10n.t("end_all_infected")
        case "ZOMBIES_RAUS":
            return L10n.t("end_zombie_out")
        case "ALLE_EINGEFROREN":
            return L10n.t("end_all_frozen")
        case "LETZTER_ATTENTAETER":
            return L10n.t("end_last_assassin")
        case "ZEIT_ZOMBIE":
            return L10n.t(rt.winner == "ZOMBIES" ? "end_time_zombies" : "end_time_survivors")
        case "ZEIT_EIS":
            return L10n.t(rt.winner == "ICE" ? "end_time_ice" : "end_time_hiders_ice")
        case "ZEIT_ATTENTAETER":
            return L10n.t("end_time_assassin")
        default:
            return L10n.t("end_default")
        }
    }

    private func resultDuration(_ rt: GameRuntime) -> String {
        let duration: Int64
        if rt.endReason == "HOST_BEENDET" {
            duration = rt.elapsedMs
        } else {
            duration = min(rt.huntingElapsedMs, rt.durationMs)
        }
        return Geo.formatClock(duration)
    }

    private func mainStatLabel(_ rt: GameRuntime) -> String {
        let settings = rt.lobby.settings
        if settings.isZombie { return L10n.t("game_survivors_left") }
        if settings.isIce { return L10n.t("game_active_hiders_left") }
        if settings.isAssassin { return L10n.t("game_alive_label") }
        return L10n.t("game_hiders_left")
    }

    private func mainStatValue(_ rt: GameRuntime) -> String {
        let settings = rt.lobby.settings
        let players = client.players
        if settings.isZombie {
            let total = players.filter { $0.isSurvivor }.count
            let alive = players.filter { $0.isSurvivor && $0.alive }.count
            return "\(alive) / \(total)"
        }
        if settings.isIce {
            let total = players.filter { $0.isHider }.count
            let active = players.filter { $0.isHider && $0.alive && !$0.frozen }.count
            return "\(active) / \(total)"
        }
        if settings.isAssassin {
            let total = players.filter { $0.isAssassin }.count
            let alive = players.filter { $0.isAssassin && $0.alive }.count
            return "\(alive) / \(total)"
        }
        let total = players.filter { $0.isHider }.count
        let alive = players.filter { $0.isHider && $0.alive }.count
        return "\(alive) / \(total)"
    }

    private func thirdStatLabel(_ rt: GameRuntime) -> String {
        let settings = rt.lobby.settings
        if settings.isZombie { return L10n.t("game_infected_stat") }
        if settings.isIce { return L10n.t("game_frozen_stat") }
        if settings.isAssassin { return L10n.t("game_kills") }
        return L10n.t("game_catches")
    }

    private func thirdStatValue(_ rt: GameRuntime) -> String {
        let settings = rt.lobby.settings
        let players = client.players
        if settings.isZombie {
            return "\(players.filter { $0.infected }.count)"
        }
        if settings.isIce {
            let frozenNow = players.filter { $0.frozen }.count
            let frozenGone = players.filter { $0.eliminatedReason == "ERFROREN" }.count
            return "\(frozenNow + frozenGone)"
        }
        if settings.isAssassin {
            return "\(client.me?.kills ?? 0)"
        }
        return "\(players.filter { $0.eliminatedReason == "GEFANGEN" }.count)"
    }
}

// MARK: - Small components

struct GameStatCard: View {
    let label: String
    let value: String
    var tint: Color = Theme.mint

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label.uppercased())
                .font(.system(size: 8, weight: .black, design: .rounded))
                .tracking(1.0)
                .foregroundColor(Theme.textSecondary)
                .lineLimit(1)
            Text(value)
                .font(.system(size: 17, weight: .black, design: .rounded))
                .foregroundColor(tint)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Theme.background.opacity(0.88))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Theme.border, lineWidth: 1)
        )
    }
}

struct ResultStat: View {
    let label: String
    let value: String

    var body: some View {
        VStack(spacing: 4) {
            Text(value)
                .font(.system(size: 20, weight: .black, design: .rounded))
                .foregroundColor(Theme.mint)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(label.uppercased())
                .font(.system(size: 8, weight: .black, design: .rounded))
                .tracking(0.8)
                .foregroundColor(Theme.textSecondary)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Theme.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Theme.border, lineWidth: 1)
        )
    }
}

struct GameHelpView: View {
    @ObservedObject var client: GameClient
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ZStack {
                AppBackground()
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 16) {
                        Text(helpText)
                            .font(.system(size: 13, weight: .medium, design: .rounded))
                            .foregroundColor(.white)
                            .lineSpacing(4)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(20)
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundColor(.white)
                    }
                }
                ToolbarItem(placement: .principal) {
                    Text(L10n.t("game_help_rules"))
                        .font(.system(size: 14, weight: .bold, design: .rounded))
                        .foregroundColor(.white)
                }
            }
        }
    }

    private var helpText: String {
        var text = L10n.t("game_help_body", client.runtime?.lobby.settings.hideSeconds ?? 25)
        guard let settings = client.runtime?.lobby.settings else { return text }
        if settings.isZombie {
            text += "\n" + L10n.t("game_help_mode_zombie")
        } else if settings.isAssassin {
            text += "\n" + L10n.t("game_help_mode_assassin")
        } else if settings.isIce {
            text += "\n" + L10n.t("game_help_mode_ice")
        }
        return text
    }
}