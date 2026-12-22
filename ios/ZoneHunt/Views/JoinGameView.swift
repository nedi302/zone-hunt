import SwiftUI
import UIKit
import CoreLocation

struct JoinGameView: View {
    @ObservedObject var client: GameClient
    @ObservedObject var location: LocationService
    @Environment(\.dismiss) private var dismiss

    @State private var name: String
    @State private var code = ""
    @State private var nameErrorKey: String?
    @State private var toastText: String?
    @State private var toastToken = UUID()

    @State private var connecting = false
    @State private var launchedLobby = false
    @State private var pendingPermission = false
    @State private var overlayStatus = ""
    @State private var progressText = ""
    @State private var timeoutToken = UUID()
    @State private var alert: AppAlert?

    init(client: GameClient, location: LocationService) {
        self.client = client
        self.location = location
        _name = State(initialValue: AppPrefs.playerName)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                AppBackground()
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 18) {
                        header
                        kickerAndTitle
                        nameSection
                        codeSection
                        joinButton
                        if connecting {
                            progressRow
                        }
                        Text(L10n.t("join_footnote"))
                            .font(.system(size: 11, weight: .medium, design: .rounded))
                            .foregroundColor(Theme.textSecondary)
                            .frame(maxWidth: .infinity)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 12)
                    .padding(.bottom, 28)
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

                if connecting {
                    connectingOverlay
                }
            }
            .navigationBarHidden(true)
        }
        .interactiveDismissDisabled(connecting)
        .appAlert($alert)
        .onChange(of: code) { value in
            let digits = value.filter { $0.isNumber }
            let limited = String(digits.prefix(4))
            if limited != value {
                code = limited
            }
        }
        .onChange(of: name) { _ in
            nameErrorKey = nil
        }
        .onChange(of: location.status) { status in
            guard pendingPermission else { return }
            if status == .authorizedWhenInUse || status == .authorizedAlways {
                pendingPermission = false
                location.request()
                beginJoinFlow()
            } else if status == .denied || status == .restricted {
                pendingPermission = false
                showPermissionDialog()
            }
        }
        .onChange(of: client.connected) { connected in
            guard connecting else { return }
            overlayStatus = connected ? L10n.t("join_searching_lobby") : L10n.t("game_reconnecting")
            progressText = connected ? L10n.t("join_connected_searching") : L10n.t("game_reconnecting")
        }
        .onChange(of: client.phase) { _ in
            checkAdmission()
        }
        .onChange(of: client.lobbyRevision) { _ in
            checkAdmission()
        }
        .onChange(of: client.errorMessage) { message in
            guard let message = message else { return }
            client.errorMessage = nil
            guard !launchedLobby else { return }
            connecting = false
            timeoutToken = UUID()
            showError(message)
        }
    }

    // MARK: - Sections

    private var header: some View {
        HStack {
            Button {
                cancelAndFinish()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundColor(.white)
                    .frame(width: 44, height: 44)
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(Theme.cardStrong)
                    )
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L10n.t("back"))

            Spacer()

            Text(L10n.t("app_name"))
                .font(.system(size: 14, weight: .bold, design: .rounded))
                .foregroundColor(.white)

            Spacer()

            Color.clear.frame(width: 44, height: 44)
        }
    }

    private var kickerAndTitle: some View {
        VStack(alignment: .leading, spacing: 6) {
            KickerText(text: L10n.t("join_kicker"))
            Text(L10n.t("join_title"))
                .font(.system(size: 32, weight: .black, design: .rounded))
                .foregroundColor(.white)
                .fixedSize(horizontal: false, vertical: true)
            Text(L10n.t("join_sub"))
                .font(.system(size: 13, weight: .medium, design: .rounded))
                .foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var nameSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(text: L10n.t("your_name"))
            TextField(L10n.t("player_name_hint"), text: $name)
                .textInputAutocapitalization(.words)
                .autocorrectionDisabled()
                .font(.system(size: 16, weight: .medium, design: .rounded))
                .foregroundColor(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 13)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Theme.cardStrong)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(nameErrorKey == nil ? Theme.border : Theme.red, lineWidth: 1)
                )
            if let key = nameErrorKey {
                Text(L10n.t(key))
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundColor(Theme.red)
            }
        }
        .padding(16)
        .cardStyle()
    }

    private var codeSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(text: L10n.t("join_code_label"))
            TextField("0000", text: $code)
                .keyboardType(.numberPad)
                .multilineTextAlignment(.center)
                .font(.system(size: 42, weight: .black, design: .monospaced))
                .tracking(10)
                .foregroundColor(Theme.mint)
                .padding(.vertical, 18)
                .frame(maxWidth: .infinity)
                .background(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(Theme.cardStrong)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .stroke(Theme.border, lineWidth: 1)
                )
        }
        .padding(16)
        .cardStyle()
    }

    private var joinButton: some View {
        Button {
            beginJoinFlow()
        } label: {
            HStack(spacing: 10) {
                if connecting {
                    ProgressView().tint(Color.black)
                }
                Text(L10n.t("join_button"))
            }
        }
        .buttonStyle(PrimaryButtonStyle())
        .disabled(connecting)
    }

    private var progressRow: some View {
        HStack(spacing: 10) {
            ProgressView()
                .tint(Theme.mint)
                .scaleEffect(0.8)
            Text(progressText.isEmpty ? L10n.t("join_progress") : progressText)
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .foregroundColor(Theme.textSecondary)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Theme.card)
        )
    }

    private var connectingOverlay: some View {
        ZStack {
            Color.black.opacity(0.72).ignoresSafeArea()
            VStack(spacing: 14) {
                ProgressView()
                    .tint(Theme.mint)
                    .scaleEffect(1.25)
                Text(L10n.t("overlay_opening_lobby"))
                    .font(.system(size: 10, weight: .heavy, design: .rounded))
                    .tracking(1.6)
                    .foregroundColor(Theme.textSecondary)
                Text(overlayStatus)
                    .font(.system(size: 18, weight: .bold, design: .rounded))
                    .foregroundColor(.white)
                    .multilineTextAlignment(.center)
                HStack(spacing: 8) {
                    ProgressView()
                        .tint(Theme.mint)
                        .scaleEffect(0.75)
                    Text(progressText)
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                        .foregroundColor(Theme.textSecondary)
                        .multilineTextAlignment(.center)
                }
                Button {
                    cancelAndFinish()
                } label: {
                    Text(L10n.t("cancel"))
                        .font(.system(size: 13, weight: .bold, design: .rounded))
                        .foregroundColor(.white)
                        .padding(.horizontal, 20)
                        .frame(height: 40)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(Theme.cardStrong)
                        )
                }
                .buttonStyle(.plain)
                .padding(.top, 4)
            }
            .padding(24)
            .frame(maxWidth: 320)
            .background(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(Color(red: 0.05, green: 0.09, blue: 0.08).opacity(0.96))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .stroke(Theme.border, lineWidth: 1)
            )
            .padding(.horizontal, 28)
        }
    }

    // MARK: - Actions

    private func beginJoinFlow() {
        guard !connecting else { return }
        let digits = code.filter { $0.isNumber }
        guard digits.count == 4 else {
            showToast(L10n.t("join_need_code"))
            return
        }
        let raw = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard raw.count >= 2 else {
            nameErrorKey = "join_name_too_short"
            return
        }
        let clean = AppPrefs.cleanName(raw)
        name = clean
        nameErrorKey = nil
        AppPrefs.setPlayerName(clean)

        guard CLLocationManager.locationServicesEnabled() else {
            showLocationOffDialog()
            return
        }
        switch location.status {
        case .authorizedWhenInUse, .authorizedAlways:
            pendingPermission = false
            performJoin(name: clean, code: digits)
        case .denied, .restricted:
            pendingPermission = false
            showPermissionDialog()
        case .notDetermined:
            pendingPermission = true
            location.request()
        @unknown default:
            pendingPermission = false
            showPermissionDialog()
        }
    }

    private func performJoin(name: String, code: String) {
        guard !connecting else { return }
        connecting = true
        launchedLobby = false
        overlayStatus = L10n.t("join_searching", code)
        progressText = L10n.t("join_connecting_server")
        client.joinGame(playerName: name, code: code)

        let token = UUID()
        timeoutToken = token
        DispatchQueue.main.asyncAfter(deadline: .now() + 18.0) {
            guard timeoutToken == token, connecting, !launchedLobby else { return }
            connecting = false
            client.shutdown()
            showError(L10n.t("join_code_not_found"))
        }
    }

    private func checkAdmission() {
        guard connecting, !launchedLobby, let lobby = client.lobby else { return }
        guard lobby.state == LobbySnapshot.stateLobby,
              lobby.hasPlayer(client.playerId),
              client.phase == .lobby else { return }
        launchedLobby = true
        connecting = false
        timeoutToken = UUID()
        overlayStatus = L10n.t("join_joined")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            dismiss()
        }
    }

    private func cancelAndFinish() {
        timeoutToken = UUID()
        connecting = false
        pendingPermission = false
        client.shutdown()
        dismiss()
    }

    private func showError(_ message: String) {
        alert = AppAlert(title: L10n.t("join_not_possible_title"),
                         message: message,
                         primaryTitle: L10n.t("retry"),
                         primaryAction: {
                             connecting = false
                             beginJoinFlow()
                         },
                         secondaryTitle: L10n.t("cancel"),
                         secondaryAction: {
                             cancelAndFinish()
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
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
            if toastToken == token {
                withAnimation(.easeOut(duration: 0.2)) {
                    toastText = nil
                }
            }
        }
    }
}
