import SwiftUI
import UIKit
import CoreLocation

struct LobbyView: View {
    @ObservedObject var client: GameClient
    @ObservedObject var location: LocationService

    @State private var showSettings = false
    @State private var alert: AppAlert?
    @State private var toastText: String?
    @State private var toastToken = UUID()

    @State private var closedHandled = false
    @State private var startPressed = false
    @State private var permissionRequested = false

    @State private var showSeekerPicker = false
    @State private var pickerSelection: [String] = []

    @State private var showAssassinDialog = false
    @State private var assassinRoster: [Player] = []
    @State private var assassinSelection: [String: String] = [:]

    var body: some View {
        ZStack {
            AppBackground()

            if let lobby = client.lobby {
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 16) {
                        header
                        codeCard(lobby)
                        playersCard(lobby)
                        if client.isHost {
                            hostControls(lobby)
                        } else {
                            guestCard(lobby)
                        }
                        settingsCard(lobby)
                        footer(lobby)
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 12)
                    .padding(.bottom, 28)
                }
            } else {
                ProgressView().tint(Theme.mint)
            }

            if let toast = toastText {
                VStack {
                    Spacer()
                    ToastPill(text: toast)
                        .padding(.bottom, 28)
                }
                .transition(.opacity)
                .allowsHitTesting(false)
            }

            if showSeekerPicker, let lobby = client.lobby {
                modalBackdrop
                seekerPickerDialog(lobby)
            }

            if showAssassinDialog {
                modalBackdrop
                assassinDialog
            }
        }
        .sheet(isPresented: $showSettings) {
            if let lobby = client.lobby {
                CreateGameView(client: client,
                               location: location,
                               existing: lobby.settings,
                               onToast: { text in showToast(text) })
            }
        }
        .appAlert($alert)
        .onAppear {
            ensureLocation()
            checkClosedLobby()
        }
        .onChange(of: location.status) { status in
            if status == .authorizedWhenInUse || status == .authorizedAlways {
                location.request()
            } else if status == .denied || status == .restricted {
                if permissionRequested {
                    permissionRequested = false
                    showPermissionDialog()
                }
            }
        }
        .onChange(of: client.errorMessage) { message in
            guard let message = message else { return }
            client.errorMessage = nil
            if message == L10n.t("error_lobby_closed") || message == L10n.t("error_host_closed") {
                handleClosedLobby()
                return
            }
            startPressed = false
            showToast(message)
        }
        .onChange(of: client.lobbyRevision) { _ in
            checkClosedLobby()
        }
    }

    // MARK: - Header & code

    private var header: some View {
        HStack(spacing: 12) {
            Button {
                confirmLeave()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(.white)
                    .frame(width: 44, height: 44)
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(Theme.cardStrong)
                    )
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L10n.t("back"))

            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.t("lobby_title"))
                    .font(.system(size: 15, weight: .black, design: .rounded))
                    .tracking(1.6)
                    .foregroundColor(.white)
                Text(L10n.t("lobby_sub"))
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundColor(Theme.textSecondary)
            }

            Spacer(minLength: 0)

            Pill(text: client.isHost ? L10n.t("host") : L10n.t("lobby_guest_badge"),
                 color: client.isHost ? Theme.mint : Theme.orange)
        }
    }

    private func codeCard(_ lobby: LobbySnapshot) -> some View {
        VStack(spacing: 12) {
            HStack {
                SectionTitle(text: L10n.t("join_code_label"))
                Spacer()
                Button {
                    copyCode(lobby)
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "doc.on.doc")
                            .font(.system(size: 11, weight: .bold))
                        Text(L10n.t("copy"))
                            .font(.system(size: 12, weight: .bold, design: .rounded))
                    }
                    .foregroundColor(Theme.mint)
                    .padding(.horizontal, 12)
                    .frame(height: 32)
                    .background(
                        Capsule().fill(Theme.mint.opacity(0.12))
                    )
                }
                .buttonStyle(.plain)
            }

            Text(lobby.code)
                .font(.system(size: 42, weight: .black, design: .monospaced))
                .tracking(12)
                .foregroundColor(Theme.mint)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(Color.black.opacity(0.24))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(Theme.mint.opacity(0.25), lineWidth: 1)
                )

            Text(L10n.t("lobby_share_code"))
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .foregroundColor(Theme.textSecondary)
                .multilineTextAlignment(.center)
        }
        .padding(16)
        .cardStyle()
    }

    // MARK: - Players

    private func playersCard(_ lobby: LobbySnapshot) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                SectionTitle(text: L10n.t("section_players"))
                Spacer()
                Text("\(lobby.players.count) / \(GameSettings.maxPlayers)")
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .foregroundColor(Theme.textSecondary)
            }

            HStack(spacing: 8) {
                if !client.connected {
                    ProgressView()
                        .tint(Theme.orange)
                        .scaleEffect(0.75)
                } else {
                    Circle()
                        .fill(Theme.mint)
                        .frame(width: 7, height: 7)
                }
                Text(statusText(lobby))
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundColor(client.connected ? Theme.textSecondary : Theme.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(spacing: 8) {
                ForEach(lobby.players) { player in
                    playerRow(player, lobby)
                }
            }
        }
        .padding(16)
        .cardStyle()
    }

    private func playerRow(_ player: Player, _ lobby: LobbySnapshot) -> some View {
        let mode = modeOf(lobby)
        let manualSeeker = useManualSeekerUi(mode)
        let isHost = player.id == lobby.hostId
        let isMe = player.id == client.playerId
        let isPicked = manualSeeker && lobby.isSeekerSelected(player.id)

        var meta = isHost
            ? (isMe ? L10n.t("lobby_host_you") : L10n.t("host"))
            : (isMe ? L10n.t("lobby_you_ready") : L10n.t("lobby_ready"))
        if isAssassinMode(mode) && (isMe || (client.isHost && lobby.seekerMode == "PLAYER")) {
            let target = assassinTargetName(lobby, player.id)
            if !target.isEmpty {
                meta += " · " + L10n.t("lobby_assassin_meta_target", target)
            }
        }

        let avatarBg: Color
        let avatarFg: Color
        let avatarStroke: Color
        var badgeKey: String?
        var badgeColor: Color = Theme.mint

        if isPicked {
            avatarBg = Theme.orange.opacity(0.18)
            avatarFg = Theme.orange
            avatarStroke = Theme.orange.opacity(0.45)
            if mode == GameSettings.modeZombie {
                badgeKey = "game_role_zombie"
            } else if mode == GameSettings.modeIce {
                badgeKey = "game_role_ice_hunter"
            } else {
                badgeKey = "game_role_seeker"
            }
            badgeColor = Theme.orange
        } else if isHost {
            avatarBg = Theme.mint.opacity(0.16)
            avatarFg = Theme.mint
            avatarStroke = Theme.mint.opacity(0.4)
            badgeKey = "host"
            badgeColor = Theme.mint
        } else if isMe {
            avatarBg = Theme.cardStrong
            avatarFg = .white
            avatarStroke = Theme.border
            badgeKey = "you"
            badgeColor = Theme.mint
        } else {
            avatarBg = Theme.cardStrong
            avatarFg = .white
            avatarStroke = Theme.border
            badgeKey = nil
        }

        return HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(avatarBg)
                    .frame(width: 40, height: 40)
                Circle()
                    .stroke(avatarStroke, lineWidth: 1)
                    .frame(width: 40, height: 40)
                Text(player.initials)
                    .font(.system(size: 13, weight: .black, design: .rounded))
                    .foregroundColor(avatarFg)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(player.name)
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                    .foregroundColor(.white)
                    .lineLimit(1)
                Text(meta)
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundColor(Theme.textSecondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if let badgeKey = badgeKey {
                Pill(text: L10n.t(badgeKey), color: badgeColor)
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(isPicked ? Theme.orange.opacity(0.07) : Color.clear)
        )
    }

    // MARK: - Host controls

    private func hostControls(_ lobby: LobbySnapshot) -> some View {
        let mode = modeOf(lobby)
        let manualSeeker = useManualSeekerUi(mode)
        return VStack(alignment: .leading, spacing: 14) {
            SectionTitle(text: L10n.t("section_your_call"))

            if manualSeeker {
                Button {
                    chooseSeeker(lobby)
                } label: {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(whoSeeksKey(mode))
                                .font(.system(size: 13, weight: .bold, design: .rounded))
                                .foregroundColor(.white)
                            Text(seekerSummary(lobby))
                                .font(.system(size: 12, weight: .semibold, design: .rounded))
                                .foregroundColor(Theme.orange)
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundColor(Theme.textSecondary)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(Color.black.opacity(0.20))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(Theme.border, lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)

                Text(L10n.t(selectSeekerKey(mode)))
                    .font(.system(size: 10, weight: .heavy, design: .rounded))
                    .tracking(1.2)
                    .foregroundColor(Theme.orange)

                FlowLayout(spacing: 8) {
                    ForEach(lobby.players) { player in
                        seekerChip(player, lobby)
                    }
                }

                Button {
                    randomizeSelection(lobby)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "dice.fill")
                            .font(.system(size: 11, weight: .bold))
                        Text(randomButtonTitle(lobby))
                            .font(.system(size: 12, weight: .bold, design: .rounded))
                    }
                    .foregroundColor(Theme.mint)
                    .padding(.horizontal, 14)
                    .frame(height: 36)
                    .background(
                        Capsule().fill(Theme.mint.opacity(0.12))
                    )
                }
                .buttonStyle(.plain)

                Text(seekerTip(lobby))
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Rectangle()
                .fill(Theme.border)
                .frame(height: 1)

            Button {
                tryStart()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "play.fill")
                        .font(.system(size: 13, weight: .bold))
                    Text(L10n.t(startPressed ? "lobby_starting" : "lobby_start"))
                }
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(!canStart(lobby))
            .opacity(canStart(lobby) ? 1 : 0.55)

            Text(startHint(lobby))
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .foregroundColor(startHintColor(lobby))
                .fixedSize(horizontal: false, vertical: true)

            Button {
                showSettings = true
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "slider.horizontal.3")
                    Text(L10n.t("lobby_edit_settings"))
                }
            }
            .buttonStyle(SecondaryButtonStyle())
        }
        .padding(16)
        .cardStyle()
    }

    private func seekerChip(_ player: Player, _ lobby: LobbySnapshot) -> some View {
        let mode = modeOf(lobby)
        if isAssassinMode(mode) {
            let target = (((lobby.seekerMode == "PLAYER") && client.isHost) || player.id == client.playerId)
                ? assassinTargetName(lobby, player.id) : ""
            let text = target.isEmpty
                ? player.name
                : L10n.t("lobby_assassin_chip", player.name, target)
            let active = !target.isEmpty
            return AnyView(
                Button {
                    chooseAssassinTargets(lobby)
                } label: {
                    Text(text)
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .foregroundColor(active ? Theme.orange : Theme.textSecondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(
                            Capsule().fill(active ? Theme.orange.opacity(0.15) : Theme.cardStrong)
                        )
                        .overlay(
                            Capsule().stroke(active ? Theme.orange.opacity(0.6) : Theme.border,
                                             lineWidth: 1)
                        )
                }
                .buttonStyle(.plain)
                .disabled(!client.isHost)
            )
        }
        let selected = lobby.isSeekerSelected(player.id)
        let label = playerLabel(player)
        return AnyView(
            Button {
                toggleSeekerChip(player.id, lobby)
            } label: {
                HStack(spacing: 4) {
                    if selected {
                        Image(systemName: "checkmark")
                            .font(.system(size: 9, weight: .heavy))
                    }
                    Text(label)
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                }
                .foregroundColor(selected ? Theme.orange : Theme.textSecondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(
                    Capsule().fill(selected ? Theme.orange.opacity(0.15) : Theme.cardStrong)
                )
                .overlay(
                    Capsule().stroke(selected ? Theme.orange.opacity(0.6) : Theme.border,
                                     lineWidth: 1)
                )
            }
            .buttonStyle(.plain)
            .disabled(!client.isHost)
        )
    }

    // MARK: - Guest waiting

    private func guestCard(_ lobby: LobbySnapshot) -> some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                ProgressView().tint(Theme.mint)
                Text(L10n.t("lobby_host_starts_soon"))
                    .font(.system(size: 11, weight: .heavy, design: .rounded))
                    .tracking(1.1)
                    .foregroundColor(.white)
            }
            Text(guestHint(lobby))
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .foregroundColor(Theme.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .padding(16)
        .cardStyle()
    }

    private func guestHint(_ lobby: LobbySnapshot) -> String {
        let mode = modeOf(lobby)
        if mode == GameSettings.modeClassic {
            return L10n.t("lobby_guest_hint_seconds", lobby.settings.hideSeconds)
        }
        return L10n.t(modeInfoKey(mode))
    }

    // MARK: - Settings summary

    private func settingsCard(_ lobby: LobbySnapshot) -> some View {
        let mode = modeOf(lobby)
        let settings = lobby.settings
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                SectionTitle(text: L10n.t("section_realtime_settings"))
                Spacer(minLength: 4)
                Pill(text: L10n.t("lobby_mode_prefix", L10n.t(modeLabelKey(mode))),
                     color: modeColor(mode))
            }

            FlowLayout(spacing: 8) {
                Pill(text: L10n.t("lobby_zone_prefix") + Geo.formatDistance(settings.initialRadiusMeters))
                Pill(text: settings.shrinkMetersPerMinute == 0
                     ? L10n.t("lobby_zone_static")
                     : "−\(settings.shrinkMetersPerMinute) m/min")
                Pill(text: "\(settings.roundMinutes)" + L10n.t("lobby_round_suffix"))
                Pill(text: L10n.t("lobby_ping_every") + "\(settings.pingIntervalSeconds) s")
                Pill(text: "\(settings.graceSeconds)" + L10n.t("lobby_grace_suffix"))
                Pill(text: "\(settings.hideSeconds)" + L10n.t("lobby_hide_suffix"))
                if mode == GameSettings.modeZombie {
                    Pill(text: L10n.t("lobby_zombie_conversion_chip", settings.zombieConversionSeconds))
                    Pill(text: L10n.t("lobby_zombie_sense_chip", settings.zombieSenseIntervalSeconds))
                } else if mode == GameSettings.modeAssassin {
                    Pill(text: L10n.t("lobby_assassin_radius_chip", settings.assassinKillRadiusMeters))
                    Pill(text: L10n.t(settings.assassinTargetPingOnly
                                      ? "lobby_assassin_ping_only" : "lobby_assassin_ping_all"))
                } else if mode == GameSettings.modeIce {
                    Pill(text: L10n.t("lobby_ice_thaw_chip", settings.iceThawRadiusMeters))
                    Pill(text: L10n.t("lobby_ice_melt_chip", settings.iceMeltSeconds))
                }
                if settings.teamLive {
                    Pill(text: L10n.t("lobby_team_live"), color: Theme.cyan)
                }
                if settings.shopEnabled {
                    Pill(text: L10n.t("lobby_shop_active"), color: Theme.orange)
                }
                if settings.roleReveal {
                    Pill(text: L10n.t("lobby_role_reveal"), color: Theme.mint)
                }
            }

            Text(L10n.t(modeInfoKey(mode)))
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .cardStyle()
    }

    private func footer(_ lobby: LobbySnapshot) -> some View {
        Text(L10n.t("lobby_info_seconds", lobby.settings.hideSeconds))
            .font(.system(size: 11, weight: .medium, design: .rounded))
            .foregroundColor(Theme.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: - Seeker picker dialog

    private var modalBackdrop: some View {
        Color.black.opacity(0.64).ignoresSafeArea()
    }

    private func seekerPickerDialog(_ lobby: LobbySnapshot) -> some View {
        let mode = modeOf(lobby)
        return VStack(alignment: .leading, spacing: 12) {
            Text(L10n.t(dialogWhoSeeksKey(mode)))
                .font(.system(size: 18, weight: .heavy, design: .rounded))
                .foregroundColor(.white)
            Text(L10n.t("lobby_dialog_multi"))
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            ScrollView(showsIndicators: false) {
                VStack(spacing: 0) {
                    ForEach(lobby.players) { player in
                        pickerRow(player)
                        Rectangle()
                            .fill(Theme.border)
                            .frame(height: 1)
                    }
                }
            }
            .frame(maxHeight: 280)

            HStack(spacing: 8) {
                dialogButton(L10n.t("cancel")) {
                    showSeekerPicker = false
                }
                Spacer(minLength: 0)
                dialogButton(L10n.t("random")) {
                    showSeekerPicker = false
                    client.rollRandomSeeker()
                }
                dialogButton(L10n.t("lobby_dialog_apply"), prominent: true) {
                    applySeekerPicker()
                }
            }
        }
        .padding(20)
        .frame(maxWidth: 380)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(Color(red: 0.06, green: 0.10, blue: 0.09))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(Theme.border, lineWidth: 1)
        )
        .padding(.horizontal, 22)
    }

    private func pickerRow(_ player: Player) -> some View {
        let selected = pickerSelection.contains(player.id)
        return Button {
            if selected {
                pickerSelection.removeAll { $0 == player.id }
            } else {
                pickerSelection.append(player.id)
            }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundColor(selected ? Theme.orange : Theme.textSecondary)
                Text(playerLabel(player))
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                    .foregroundColor(.white)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.vertical, 11)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Assassin targets dialog

    private var assassinDialog: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L10n.t("lobby_assassin_targets_title"))
                .font(.system(size: 18, weight: .heavy, design: .rounded))
                .foregroundColor(.white)
            Text(L10n.t("lobby_assassin_targets_info"))
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            ScrollView(showsIndicators: false) {
                VStack(spacing: 8) {
                    ForEach(assassinRoster) { player in
                        assassinRow(player)
                    }
                }
            }
            .frame(maxHeight: 300)

            HStack(spacing: 8) {
                dialogButton(L10n.t("cancel")) {
                    showAssassinDialog = false
                }
                Spacer(minLength: 0)
                dialogButton(L10n.t("random")) {
                    showAssassinDialog = false
                    client.rollRandomAssassinTargets()
                }
                dialogButton(L10n.t("lobby_dialog_apply"), prominent: true) {
                    applyAssassinTargets()
                }
            }
        }
        .padding(20)
        .frame(maxWidth: 380)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(Color(red: 0.06, green: 0.10, blue: 0.09))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(Theme.border, lineWidth: 1)
        )
        .padding(.horizontal, 22)
    }

    private func assassinRow(_ player: Player) -> some View {
        HStack(spacing: 10) {
            Text(playerLabel(player))
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .foregroundColor(.white)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)

            Menu {
                ForEach(assassinRoster.filter { $0.id != player.id }) { candidate in
                    Button(playerLabel(candidate)) {
                        assassinSelection[player.id] = candidate.id
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    Text(assassinTargetLabel(player.id))
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .foregroundColor(Theme.mint)
                        .lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundColor(Theme.textSecondary)
                }
                .padding(.horizontal, 10)
                .frame(height: 34)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Theme.cardStrong)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(Theme.border, lineWidth: 1)
                )
            }
        }
        .padding(.vertical, 4)
    }

    private func dialogButton(_ title: String,
                              prominent: Bool = false,
                              action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13, weight: .bold, design: .rounded))
                .foregroundColor(prominent ? Color(red: 0.02, green: 0.10, blue: 0.07) : .white)
                .padding(.horizontal, 14)
                .frame(height: 38)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(prominent ? Theme.mint : Theme.cardStrong)
                )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Start state

    private func statusText(_ lobby: LobbySnapshot) -> String {
        if !client.connected { return L10n.t("game_reconnecting") }
        if lobby.players.count < 2 {
            return L10n.t(client.isHost ? "lobby_waiting_players" : "lobby_status_wait_host")
        }
        return L10n.t(client.isHost ? "lobby_status_ready_start" : "lobby_status_wait_start")
    }

    private func canStart(_ lobby: LobbySnapshot) -> Bool {
        return client.isHost
            && lobby.players.count >= 2
            && client.lastLocation != nil
            && client.connected
            && !startPressed
    }

    private func startHint(_ lobby: LobbySnapshot) -> String {
        if lobby.players.count < 2 { return L10n.t("lobby_need_two") }
        if client.lastLocation == nil { return L10n.t("lobby_gps_searching") }
        if !client.connected { return L10n.t("game_reconnecting") }
        return L10n.t("lobby_ready_hide", lobby.settings.hideSeconds)
    }

    private func startHintColor(_ lobby: LobbySnapshot) -> Color {
        if lobby.players.count < 2 || client.lastLocation == nil || !client.connected {
            return Theme.orange
        }
        return Theme.textSecondary
    }

    // MARK: - Seeker helpers

    private func modeOf(_ snapshot: LobbySnapshot) -> String {
        return GameSettings.normalizeMode(snapshot.settings.mode)
    }

    private func useManualSeekerUi(_ mode: String) -> Bool {
        return mode == GameSettings.modeClassic
            || mode == GameSettings.modeZombie
            || mode == GameSettings.modeIce
            || mode == GameSettings.modeAssassin
    }

    private func isAssassinMode(_ mode: String) -> Bool {
        return mode == GameSettings.modeAssassin
    }

    private func playerLabel(_ player: Player) -> String {
        return player.name + (player.id == client.playerId ? L10n.t("lobby_you_suffix") : "")
    }

    private func whoSeeksKey(_ mode: String) -> String {
        if mode == GameSettings.modeZombie { return "lobby_who_seeks_zombie" }
        if mode == GameSettings.modeIce { return "lobby_who_seeks_ice" }
        if mode == GameSettings.modeAssassin { return "lobby_who_seeks_assassin" }
        return "lobby_who_seeks"
    }

    private func selectSeekerKey(_ mode: String) -> String {
        if mode == GameSettings.modeZombie { return "lobby_select_seeker_zombie" }
        if mode == GameSettings.modeIce { return "lobby_select_seeker_ice" }
        if mode == GameSettings.modeAssassin { return "lobby_select_seeker_assassin" }
        return "lobby_select_seeker"
    }

    private func seekerTipKey(_ mode: String) -> String {
        if mode == GameSettings.modeZombie { return "lobby_seeker_tip_zombie" }
        if mode == GameSettings.modeIce { return "lobby_seeker_tip_ice" }
        if mode == GameSettings.modeAssassin { return "lobby_seeker_tip_assassin" }
        return "lobby_seeker_tip"
    }

    private func dialogWhoSeeksKey(_ mode: String) -> String {
        if mode == GameSettings.modeZombie { return "lobby_dialog_who_seeks_zombie" }
        if mode == GameSettings.modeIce { return "lobby_dialog_who_seeks_ice" }
        if mode == GameSettings.modeAssassin { return "lobby_dialog_who_seeks_assassin" }
        return "lobby_dialog_who_seeks"
    }

    private func modeLabelKey(_ mode: String) -> String {
        if mode == GameSettings.modeZombie { return "mode_zombie" }
        if mode == GameSettings.modeAssassin { return "mode_assassin" }
        if mode == GameSettings.modeIce { return "mode_ice" }
        return "mode_classic"
    }

    private func modeInfoKey(_ mode: String) -> String {
        if mode == GameSettings.modeZombie { return "lobby_mode_info_zombie" }
        if mode == GameSettings.modeAssassin { return "lobby_mode_info_assassin" }
        if mode == GameSettings.modeIce { return "lobby_mode_info_ice" }
        return "lobby_mode_info_classic"
    }

    private func modeColor(_ mode: String) -> Color {
        if mode == GameSettings.modeZombie { return Theme.purple }
        if mode == GameSettings.modeAssassin { return Theme.red }
        if mode == GameSettings.modeIce { return Theme.cyan }
        return Theme.mint
    }

    private func seekerSummary(_ snapshot: LobbySnapshot) -> String {
        let mode = modeOf(snapshot)
        if isAssassinMode(mode) {
            let complete = hasCompleteAssassinTargets(snapshot)
            let manual = snapshot.seekerMode == "PLAYER"
            if complete && manual { return L10n.t("lobby_assassin_targets_set") }
            if complete { return L10n.t("lobby_assassin_targets_random_hidden") }
            return L10n.t("lobby_assassin_targets_random")
        }
        let zombie = mode == GameSettings.modeZombie
        let ice = mode == GameSettings.modeIce
        var names: [String] = []
        for id in snapshot.seekerIds {
            if let p = snapshot.findPlayer(id) {
                names.append(playerLabel(p))
            }
        }
        if names.isEmpty {
            if zombie { return L10n.t("lobby_not_selected_zombie") }
            if ice { return L10n.t("lobby_not_selected_ice") }
            return L10n.t("lobby_not_rolled")
        }
        let joined = names.joined(separator: ", ")
        let random = snapshot.seekerMode == "RANDOM"
        if names.count > 1 {
            if zombie {
                return L10n.t(random ? "lobby_zombie_random_seekers" : "lobby_zombie_seekers_count",
                              names.count, joined)
            }
            if ice {
                return L10n.t(random ? "lobby_ice_random_seekers" : "lobby_ice_seekers_count",
                              names.count, joined)
            }
            return L10n.t(random ? "lobby_random_seekers" : "lobby_seekers_count",
                          names.count, joined)
        }
        if zombie {
            return L10n.t(random ? "lobby_zombie_random_prefix" : "lobby_zombie_prefix") + joined
        }
        if ice {
            return L10n.t(random ? "lobby_ice_random_prefix" : "lobby_ice_prefix") + joined
        }
        return random ? L10n.t("lobby_random_prefix") + joined : joined
    }

    private func randomButtonTitle(_ snapshot: LobbySnapshot) -> String {
        let mode = modeOf(snapshot)
        if isAssassinMode(mode) {
            return L10n.t(hasCompleteAssassinTargets(snapshot) ? "lobby_reroll" : "lobby_roll_random")
        }
        let hasAny = snapshot.seekerIds.contains { snapshot.findPlayer($0) != nil }
        return L10n.t(hasAny ? "lobby_reroll" : "lobby_roll_random")
    }

    private func seekerTip(_ snapshot: LobbySnapshot) -> String {
        let mode = modeOf(snapshot)
        if isAssassinMode(mode) {
            let manual = snapshot.seekerMode == "PLAYER"
            let complete = hasCompleteAssassinTargets(snapshot)
            let randomAssigned = !manual && complete
            if client.isHost {
                return L10n.t(randomAssigned
                              ? "lobby_seeker_tip_assassin_random_host"
                              : "lobby_seeker_tip_assassin")
            }
            return L10n.t(randomAssigned
                          ? "lobby_seeker_tip_assassin_random_guest"
                          : "lobby_seeker_tip_assassin_guest")
        }
        let selected: String
        if snapshot.seekerIds.isEmpty {
            selected = L10n.t("lobby_no_selection")
        } else {
            selected = L10n.t("lobby_selected_prefix") + seekerNames(snapshot) + "."
        }
        return selected + " " + L10n.t("lobby_multi_hint") + " " + L10n.t(seekerTipKey(mode))
    }

    private func seekerNames(_ snapshot: LobbySnapshot) -> String {
        var names: [String] = []
        for id in snapshot.seekerIds {
            if let p = snapshot.findPlayer(id) {
                names.append(p.id == client.playerId ? L10n.t("you") : p.name)
            }
        }
        return names.joined(separator: ", ")
    }

    private func hasCompleteAssassinTargets(_ snapshot: LobbySnapshot) -> Bool {
        guard snapshot.players.count >= 2 else { return false }
        var targets = Set<String>()
        for player in snapshot.players {
            let targetId = player.targetId
            if targetId.isEmpty || targetId == player.id
                || !snapshot.hasPlayer(targetId) || !targets.insert(targetId).inserted {
                return false
            }
        }
        return targets.count == snapshot.players.count
    }

    private func assassinTargetName(_ snapshot: LobbySnapshot, _ playerId: String) -> String {
        guard let player = snapshot.findPlayer(playerId),
              !player.targetId.isEmpty,
              let target = snapshot.findPlayer(player.targetId) else {
            return ""
        }
        return target.name + (target.id == client.playerId ? L10n.t("lobby_you_suffix") : "")
    }

    private func samePlayerIds(_ snapshot: LobbySnapshot, _ players: [Player]) -> Bool {
        guard snapshot.players.count == players.count else { return false }
        let current = Set(snapshot.players.map { $0.id })
        let old = Set(players.map { $0.id })
        return current == old && current.count == players.count
    }

    // MARK: - Actions

    private func ensureLocation() {
        if location.authorized {
            location.request()
            return
        }
        if location.status == .notDetermined && !permissionRequested {
            permissionRequested = true
            location.request()
        }
    }

    private func copyCode(_ lobby: LobbySnapshot) {
        UIPasteboard.general.string = lobby.code
        showToast(L10n.t("lobby_code_copied", lobby.code))
    }

    private func randomizeSelection(_ lobby: LobbySnapshot) {
        if isAssassinMode(modeOf(lobby)) {
            client.rollRandomAssassinTargets()
        } else {
            client.rollRandomSeeker()
        }
    }

    private func chooseSeeker(_ lobby: LobbySnapshot) {
        guard client.isHost, !lobby.players.isEmpty else { return }
        if isAssassinMode(modeOf(lobby)) {
            chooseAssassinTargets(lobby)
            return
        }
        pickerSelection = lobby.seekerIds
        showSeekerPicker = true
    }

    private func applySeekerPicker() {
        guard let snapshot = client.lobby else {
            showSeekerPicker = false
            return
        }
        let ordered = snapshot.players.map { $0.id }.filter { pickerSelection.contains($0) }
        if ordered.isEmpty {
            showToast(L10n.t("lobby_dialog_pick_or_random"))
            return
        }
        let maxSeekers = max(1, snapshot.players.count - 1)
        let selected = Array(ordered.prefix(maxSeekers))
        client.setSeekerChoice(mode: "PLAYER", selectedIds: selected)
        showSeekerPicker = false
    }

    private func toggleSeekerChip(_ id: String, _ snapshot: LobbySnapshot) {
        guard client.isHost, !isAssassinMode(modeOf(snapshot)) else { return }
        var selected = snapshot.seekerIds
        if selected.contains(id) {
            selected.removeAll { $0 == id }
        } else {
            selected.append(id)
        }
        let ordered = snapshot.players.map { $0.id }.filter { selected.contains($0) }
        if ordered.isEmpty {
            showToast(L10n.t("lobby_pick_seeker"))
            return
        }
        if ordered.count >= snapshot.players.count {
            showToast(L10n.t("lobby_keep_hider"))
            return
        }
        client.setSeekerChoice(mode: "PLAYER", selectedIds: ordered)
    }

    private func chooseAssassinTargets(_ snapshot: LobbySnapshot) {
        guard client.isHost else { return }
        guard snapshot.players.count >= 2 else {
            showToast(L10n.t("lobby_assassin_need_players"))
            return
        }
        let complete = snapshot.seekerMode == "PLAYER" && hasCompleteAssassinTargets(snapshot)
        let roster = snapshot.players
        var mapping: [String: String] = [:]
        for (index, player) in roster.enumerated() {
            if complete && snapshot.hasPlayer(player.targetId) && player.targetId != player.id {
                mapping[player.id] = player.targetId
            } else {
                let target = roster[(index + 1) % roster.count]
                mapping[player.id] = target.id
            }
        }
        assassinRoster = roster
        assassinSelection = mapping
        showAssassinDialog = true
    }

    private func assassinTargetLabel(_ playerId: String) -> String {
        guard let targetId = assassinSelection[playerId],
              let target = assassinRoster.first(where: { $0.id == targetId }) else {
            return "—"
        }
        return playerLabel(target)
    }

    private func applyAssassinTargets() {
        guard let live = client.lobby else {
            showAssassinDialog = false
            return
        }
        if !samePlayerIds(live, assassinRoster) {
            showToast(L10n.t("lobby_assassin_roster_changed"))
            showAssassinDialog = false
            return
        }
        var result: [String: String] = [:]
        var used = Set<String>()
        for player in assassinRoster {
            guard let targetId = assassinSelection[player.id],
                  !targetId.isEmpty,
                  targetId != player.id,
                  assassinRoster.contains(where: { $0.id == targetId }) else {
                showToast(L10n.t("lobby_assassin_duplicate_target"))
                return
            }
            if !used.insert(targetId).inserted {
                showToast(L10n.t("lobby_assassin_duplicate_target"))
                return
            }
            result[player.id] = targetId
        }
        client.setAssassinTargets(result)
        showAssassinDialog = false
    }

    private func tryStart() {
        guard client.isHost, client.connected else { return }
        guard CLLocationManager.locationServicesEnabled() else {
            showLocationOffDialog()
            return
        }
        if !location.authorized {
            if location.denied {
                showPermissionDialog()
            } else {
                ensureLocation()
            }
            return
        }
        guard client.lastLocation != nil else {
            showToast(L10n.t("lobby_gps_wait"))
            return
        }
        startPressed = true
        if !client.startGame() {
            startPressed = false
        }
    }

    private func confirmLeave() {
        guard !closedHandled else { return }
        let host = client.isHost
        alert = AppAlert(title: L10n.t(host ? "lobby_close_title" : "lobby_leave_title"),
                         message: L10n.t(host ? "lobby_close_message" : "lobby_leave_message"),
                         primaryTitle: L10n.t("leave"),
                         primaryDestructive: true,
                         primaryAction: {
                             client.leaveCurrentSession()
                         },
                         secondaryTitle: L10n.t("cancel"))
    }

    private func checkClosedLobby() {
        guard let lobby = client.lobby, lobby.state == LobbySnapshot.stateEnded else { return }
        handleClosedLobby()
    }

    private func handleClosedLobby() {
        guard !closedHandled else { return }
        closedHandled = true
        showAssassinDialog = false
        showSeekerPicker = false
        alert = AppAlert(title: L10n.t("lobby_closed_title"),
                         message: L10n.t("lobby_closed_message"),
                         primaryTitle: L10n.t("ok"),
                         primaryAction: {
                             client.shutdown()
                         })
    }

    private func showPermissionDialog() {
        alert = AppAlert(title: L10n.t("permission_title"),
                         message: L10n.t("permission_message"),
                         primaryTitle: L10n.t("permission_settings"),
                         primaryAction: {
                             location.openSettings()
                         },
                         secondaryTitle: L10n.t("cancel"))
    }

    private func showLocationOffDialog() {
        alert = AppAlert(title: L10n.t("location_off_title"),
                         message: L10n.t("location_off_message"),
                         primaryTitle: L10n.t("permission_settings"),
                         primaryAction: {
                             location.openSettings()
                         },
                         secondaryTitle: L10n.t("cancel"))
    }

    private func showToast(_ text: String) {
        let token = UUID()
        toastToken = token
        toastText = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.6) {
            if toastToken == token {
                withAnimation(.easeOut(duration: 0.2)) {
                    toastText = nil
                }
            }
        }
    }
}

struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x + size.width > maxWidth, x > 0 {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: maxWidth.isFinite ? maxWidth : x, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize,
                       subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x + size.width > bounds.maxX, x > bounds.minX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}
