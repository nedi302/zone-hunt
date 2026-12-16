import SwiftUI
import UIKit

struct LobbyView: View {
    @ObservedObject var client: GameClient
    @State private var showSettings = false
    @State private var showLeave = false
    @State private var copied = false

    var body: some View {
        ZStack {
            AppBackground()
            if let lobby = client.lobby {
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 18) {
                        header
                        codeCard(lobby)
                        playersCard(lobby)
                        if client.isHost {
                            hostControls(lobby)
                        } else {
                            guestStatus(lobby)
                        }
                        settingsCard(lobby)
                        footer
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 14)
                    .padding(.bottom, 28)
                }
            } else {
                ProgressView().tint(Theme.mint)
            }
        }
        .sheet(isPresented: $showSettings) {
            if let lobby = client.lobby {
                CreateGameView(client: client, existing: lobby.settings)
            }
        }
        .confirmationDialog(L10n.t("lobby_leave_title"), isPresented: $showLeave,
                            titleVisibility: .visible) {
            Button(L10n.t("leave"), role: .destructive) {
                client.leaveSession()
            }
            Button(L10n.t("cancel"), role: .cancel) {}
        } message: {
            Text(L10n.t("lobby_leave_message"))
        }
        .alert(L10n.t("app_name"), isPresented: Binding(
            get: { client.errorMessage != nil },
            set: { if !$0 { client.errorMessage = nil } }
        )) {
            Button(L10n.t("ok"), role: .cancel) { client.errorMessage = nil }
        } message: {
            Text(client.errorMessage ?? "")
        }
    }

    private var header: some View {
        HStack {
            Button {
                showLeave = true
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(.white)
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(Theme.cardStrong))
            }
            Spacer()
            VStack(spacing: 2) {
                Text(L10n.t("lobby_title"))
                    .font(.system(size: 13, weight: .black, design: .rounded))
                    .tracking(2)
                    .foregroundColor(.white)
                Text(client.isHost ? L10n.t("host") : L10n.t("lobby_guest_badge"))
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .foregroundColor(client.isHost ? Theme.mint : Theme.orange)
            }
            Spacer()
            connectionDot
        }
    }

    private var connectionDot: some View {
        Circle()
            .fill(client.connected ? Theme.mint : Theme.orange)
            .frame(width: 9, height: 9)
            .frame(width: 36, height: 36)
            .background(Circle().fill(Theme.cardStrong))
    }

    private func codeCard(_ lobby: LobbySnapshot) -> some View {
        VStack(spacing: 12) {
            Text(L10n.t("lobby_share_code"))
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .foregroundColor(Theme.textSecondary)
            HStack(spacing: 10) {
                ForEach(Array(lobby.code).indices, id: \.self) { index in
                    Text(String(Array(lobby.code)[index]))
                        .font(.system(size: 34, weight: .black, design: .monospaced))
                        .foregroundColor(Theme.mint)
                        .frame(width: 56, height: 64)
                        .background(RoundedRectangle(cornerRadius: 14).fill(Theme.cardStrong))
                        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.mint.opacity(0.25), lineWidth: 1))
                }
            }
            Button {
                UIPasteboard.general.string = lobby.code
                copied = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) { copied = false }
            } label: {
                Label(copied ? L10n.t("code_copied") : L10n.t("copy_code"),
                      systemImage: copied ? "checkmark" : "doc.on.doc")
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .foregroundColor(copied ? Theme.mint : Theme.textSecondary)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 18)
        .cardStyle()
    }

    private func playersCard(_ lobby: LobbySnapshot) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                SectionTitle(text: L10n.t("section_players"))
                Spacer()
                Text("\(lobby.players.count)/\(GameSettings.maxPlayers)")
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .foregroundColor(Theme.textSecondary)
            }
            if client.isHost && !lobby.settings.isAssassin {
                Text(L10n.t("lobby_select_seeker"))
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundColor(Theme.orange)
            }
            VStack(spacing: 8) {
                ForEach(lobby.players) { player in
                    playerRow(player, lobby: lobby)
                }
            }
            if lobby.players.count < 2 {
                Text(L10n.t("lobby_need_two"))
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundColor(Theme.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .cardStyle()
    }

    private func playerRow(_ player: Player, lobby: LobbySnapshot) -> some View {
        let selected = lobby.isSeekerSelected(player.id) && !lobby.settings.isAssassin
        return Button {
            guard client.isHost, !lobby.settings.isAssassin else { return }
            client.toggleSeeker(player.id)
        } label: {
            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(selected ? Theme.orange.opacity(0.18) : Theme.cardStrong)
                        .frame(width: 40, height: 40)
                    Text(player.initials)
                        .font(.system(size: 13, weight: .black, design: .rounded))
                        .foregroundColor(selected ? Theme.orange : .white)
                }
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(player.name + (player.id == client.playerId ? L10n.t("lobby_you_suffix") : ""))
                            .font(.system(size: 14, weight: .semibold, design: .rounded))
                            .foregroundColor(.white)
                            .lineLimit(1)
                        if player.id == lobby.hostId {
                            Image(systemName: "crown.fill")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundColor(Theme.mint)
                        }
                    }
                    Text(selected ? L10n.t("seeker") : L10n.t("hider"))
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .foregroundColor(selected ? Theme.orange : Theme.textSecondary)
                }
                Spacer()
                if lobby.settings.isAssassin {
                    Pill(text: L10n.t("game_role_assassin"), color: Theme.red)
                } else if selected {
                    Image(systemName: "scope")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundColor(Theme.orange)
                }
            }
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: 14)
                    .fill(selected ? Theme.orange.opacity(0.08) : Color.clear)
            )
        }
        .buttonStyle(.plain)
        .disabled(!client.isHost || lobby.settings.isAssassin)
    }

    private func hostControls(_ lobby: LobbySnapshot) -> some View {
        VStack(spacing: 12) {
            Button {
                client.startGame()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "play.fill")
                    Text(L10n.t("lobby_start"))
                }
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(lobby.players.count < 2)

            Text(L10n.t(client.lastLocation == nil ? "lobby_gps_searching" : "lobby_start_hint"))
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .foregroundColor(client.lastLocation == nil ? Theme.orange : Theme.textSecondary)

            Button {
                showSettings = true
            } label: {
                Label(L10n.t("lobby_edit_settings"), systemImage: "slider.horizontal.3")
            }
            .buttonStyle(SecondaryButtonStyle())
        }
    }

    private func guestStatus(_ lobby: LobbySnapshot) -> some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                ProgressView().tint(Theme.mint)
                Text(L10n.t("lobby_status_wait_host"))
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundColor(.white)
            }
            Text(L10n.t("lobby_guest_hint"))
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .foregroundColor(Theme.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .padding(16)
        .cardStyle()
    }

    private func settingsCard(_ lobby: LobbySnapshot) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                SectionTitle(text: L10n.t("game_help_rules"))
                Spacer()
                Pill(text: L10n.t(modeKey(lobby.settings.mode)), color: modeColor(lobby.settings.mode))
            }
            FlowLayout(spacing: 8) {
                Pill(text: L10n.t("lobby_zone_prefix") + "\(lobby.settings.initialRadiusMeters) m")
                Pill(text: "\(lobby.settings.roundMinutes) min")
                Pill(text: L10n.t("lobby_ping_every") + "\(lobby.settings.pingIntervalSeconds) s")
                Pill(text: "\(lobby.settings.hideSeconds)" + L10n.t("lobby_hide_suffix"))
                Pill(text: "\(lobby.settings.graceSeconds)" + L10n.t("lobby_grace_suffix"))
                if lobby.settings.teamLive {
                    Pill(text: L10n.t("lobby_team_live"), color: Theme.cyan)
                }
                if lobby.settings.isZombie {
                    Pill(text: L10n.t("lobby_zombie_conversion_chip", lobby.settings.zombieConversionSeconds))
                    Pill(text: L10n.t("lobby_zombie_sense_chip", lobby.settings.zombieSenseIntervalSeconds))
                }
                if lobby.settings.isAssassin {
                    Pill(text: L10n.t("lobby_assassin_radius_chip", lobby.settings.assassinKillRadiusMeters))
                }
                if lobby.settings.isIce {
                    Pill(text: L10n.t("lobby_ice_thaw_chip", lobby.settings.iceThawRadiusMeters))
                    Pill(text: L10n.t("lobby_ice_melt_chip", lobby.settings.iceMeltSeconds))
                }
            }
            Text(L10n.t(modeInfoKey(lobby.settings.mode)))
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .cardStyle()
    }

    private var footer: some View {
        Text(L10n.t("lobby_info"))
            .font(.system(size: 11, weight: .medium, design: .rounded))
            .foregroundColor(Theme.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func modeKey(_ mode: String) -> String {
        switch mode {
        case GameSettings.modeZombie: return "mode_zombie"
        case GameSettings.modeAssassin: return "mode_assassin"
        case GameSettings.modeIce: return "mode_ice"
        default: return "mode_classic"
        }
    }

    private func modeInfoKey(_ mode: String) -> String {
        switch mode {
        case GameSettings.modeZombie: return "lobby_mode_info_zombie"
        case GameSettings.modeAssassin: return "lobby_mode_info_assassin"
        case GameSettings.modeIce: return "lobby_mode_info_ice"
        default: return "lobby_mode_info_classic"
        }
    }

    private func modeColor(_ mode: String) -> Color {
        switch mode {
        case GameSettings.modeZombie: return Theme.purple
        case GameSettings.modeAssassin: return Theme.red
        case GameSettings.modeIce: return Theme.cyan
        default: return Theme.mint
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
