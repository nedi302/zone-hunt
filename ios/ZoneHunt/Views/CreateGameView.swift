import SwiftUI
import UIKit
import CoreLocation

struct CreateGameView: View {
    @ObservedObject var client: GameClient
    @ObservedObject var location: LocationService
    let isEdit: Bool
    let onToast: ((String) -> Void)?
    @Environment(\.dismiss) private var dismiss

    @State private var settings: GameSettings
    @State private var connecting = false
    @State private var launchedLobby = false
    @State private var pendingPermission = false
    @State private var overlayStatus = ""
    @State private var timeoutToken = UUID()
    @State private var alert: AppAlert?

    init(client: GameClient,
         location: LocationService,
         existing: GameSettings? = nil,
         onToast: ((String) -> Void)? = nil) {
        self.client = client
        self.location = location
        self.isEdit = existing != nil
        self.onToast = onToast
        var initial = existing ?? GameSettings()
        initial.mode = GameSettings.normalizeMode(initial.mode)
        initial.initialRadiusMeters = GameSettings.clamp(initial.initialRadiusMeters, 100, 1500)
        initial.shrinkMetersPerMinute = GameSettings.clamp(initial.shrinkMetersPerMinute, 0, 50)
        initial.roundMinutes = GameSettings.clamp(initial.roundMinutes, 5, 120)
        initial.pingIntervalSeconds = GameSettings.clamp(initial.pingIntervalSeconds, 15, 300)
        initial.graceSeconds = GameSettings.clamp(initial.graceSeconds, 10, 120)
        initial.hideSeconds = GameSettings.clamp(initial.hideSeconds, 5, 120)
        initial.zombieConversionSeconds = GameSettings.clamp(initial.zombieConversionSeconds, 5, 60)
        initial.zombieSenseIntervalSeconds = GameSettings.clamp(initial.zombieSenseIntervalSeconds, 15, 120)
        initial.assassinKillRadiusMeters = GameSettings.clamp(initial.assassinKillRadiusMeters, 10, 60)
        initial.iceThawRadiusMeters = GameSettings.clamp(initial.iceThawRadiusMeters, 5, 40)
        initial.iceThawHoldSeconds = GameSettings.clamp(initial.iceThawHoldSeconds, 3, 15)
        initial.iceMeltSeconds = GameSettings.clamp(initial.iceMeltSeconds, 20, 120)
        if initial.autoShrink {
            initial.shrinkMetersPerMinute = GameSettings.calculateAutoShrink(
                radius: initial.initialRadiusMeters, roundMinutes: initial.roundMinutes)
        }
        _settings = State(initialValue: initial)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                AppBackground()
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 16) {
                        header
                        titleBlock
                        modeSection
                        if settings.mode != GameSettings.modeClassic {
                            modeOptionsSection
                        }
                        zoneSection
                        paceSection
                        teamShopSection
                        graceSection
                        submitButton
                        Text(L10n.t(isEdit ? "create_edit_footnote" : "create_footnote"))
                            .font(.system(size: 11, weight: .medium, design: .rounded))
                            .foregroundColor(Theme.textSecondary)
                            .frame(maxWidth: .infinity)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 2)
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 12)
                    .padding(.bottom, 28)
                }

                if connecting {
                    connectingOverlay
                }
            }
            .navigationBarHidden(true)
        }
        .interactiveDismissDisabled(connecting)
        .appAlert($alert)
        .onChange(of: settings.initialRadiusMeters) { _ in applyAutoSettings() }
        .onChange(of: settings.roundMinutes) { _ in applyAutoSettings() }
        .onChange(of: settings.autoShrink) { _ in applyAutoSettings() }
        .onChange(of: location.status) { status in
            guard pendingPermission else { return }
            if status == .authorizedWhenInUse || status == .authorizedAlways {
                pendingPermission = false
                location.request()
                startCreateFlow()
            } else if status == .denied || status == .restricted {
                pendingPermission = false
                showPermissionDialog()
            }
        }
        .onChange(of: client.connected) { connected in
            guard connecting else { return }
            overlayStatus = connected ? L10n.t("create_preparing") : L10n.t("game_reconnecting")
        }
        .onChange(of: client.phase) { _ in
            checkAdmission()
        }
        .onChange(of: client.lobbyRevision) { _ in
            checkAdmission()
        }
        .onChange(of: client.errorMessage) { message in
            guard !isEdit, let message = message else { return }
            client.errorMessage = nil
            guard !launchedLobby else { return }
            connecting = false
            timeoutToken = UUID()
            showConnectionError(message)
        }
    }

    // MARK: - Header & titles

    private var header: some View {
        HStack {
            Button {
                confirmClose()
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

    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: 6) {
            KickerText(text: L10n.t(isEdit ? "create_edit_title" : "create_kicker"))
            Text(L10n.t(isEdit ? "create_edit_headline" : "create_title"))
                .font(.system(size: 32, weight: .black, design: .rounded))
                .foregroundColor(.white)
                .fixedSize(horizontal: false, vertical: true)
            Text(L10n.t(isEdit ? "create_edit_sub" : "create_sub"))
                .font(.system(size: 13, weight: .medium, design: .rounded))
                .foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Mode

    private var modeSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(text: L10n.t("create_mode_section"))
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)],
                      spacing: 10) {
                ForEach(modes, id: \.id) { mode in
                    modeCard(mode)
                }
            }
            Text(L10n.t(modeDescriptionKey(settings.mode)))
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .cardStyle()
    }

    private func modeCard(_ mode: ModeOption) -> some View {
        let selected = settings.mode == mode.id
        return Button {
            settings.mode = mode.id
        } label: {
            HStack(spacing: 8) {
                Image(systemName: mode.icon)
                    .font(.system(size: 15, weight: .bold))
                Text(L10n.t(mode.key))
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Spacer(minLength: 0)
            }
            .foregroundColor(selected ? Theme.mint : .white)
            .padding(.horizontal, 12)
            .padding(.vertical, 12)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(selected ? Theme.mint.opacity(0.12) : Theme.card)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(selected ? Theme.mint.opacity(0.65) : Theme.border, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    private var modes: [ModeOption] {
        return [
            ModeOption(id: GameSettings.modeClassic, icon: "figure.run", key: "mode_classic"),
            ModeOption(id: GameSettings.modeZombie, icon: "bolt.heart.fill", key: "mode_zombie"),
            ModeOption(id: GameSettings.modeAssassin, icon: "scope", key: "mode_assassin"),
            ModeOption(id: GameSettings.modeIce, icon: "snowflake", key: "mode_ice")
        ]
    }

    private func modeDescriptionKey(_ mode: String) -> String {
        switch mode {
        case GameSettings.modeZombie: return "mode_zombie_desc"
        case GameSettings.modeAssassin: return "mode_assassin_desc"
        case GameSettings.modeIce: return "mode_ice_desc"
        default: return "mode_classic_desc"
        }
    }

    // MARK: - Mode options

    private var modeOptionsSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            SectionTitle(text: L10n.t(modeLabelKey(settings.mode)))
            if settings.mode == GameSettings.modeZombie {
                sliderBlock(title: L10n.t("create_zombie_conversion"),
                            valueText: "\(settings.zombieConversionSeconds) s",
                            binding: intBinding(\.zombieConversionSeconds),
                            range: 5...60, step: 5,
                            hint: L10n.t("create_zombie_conversion_hint"))
                sliderBlock(title: L10n.t("create_zombie_sense"),
                            valueText: "\(settings.zombieSenseIntervalSeconds) s",
                            binding: intBinding(\.zombieSenseIntervalSeconds),
                            range: 15...120, step: 15,
                            hint: L10n.t("create_zombie_sense_hint"))
            } else if settings.mode == GameSettings.modeAssassin {
                sliderBlock(title: L10n.t("create_assassin_radius"),
                            valueText: "\(settings.assassinKillRadiusMeters) m",
                            binding: intBinding(\.assassinKillRadiusMeters),
                            range: 10...60, step: 5,
                            hint: L10n.t("create_assassin_radius_hint"))
                VStack(alignment: .leading, spacing: 6) {
                    Toggle(isOn: $settings.assassinTargetPingOnly) {
                        Text(L10n.t("create_assassin_ping_only"))
                            .font(.system(size: 14, weight: .semibold, design: .rounded))
                            .foregroundColor(.white)
                    }
                    .tint(Theme.mint)
                    hintText(L10n.t("create_assassin_ping_only_hint"))
                }
            } else if settings.mode == GameSettings.modeIce {
                sliderBlock(title: L10n.t("create_ice_thaw_radius"),
                            valueText: "\(settings.iceThawRadiusMeters) m",
                            binding: intBinding(\.iceThawRadiusMeters),
                            range: 5...40, step: 5,
                            hint: L10n.t("create_ice_thaw_hint"))
                sliderBlock(title: L10n.t("create_ice_thaw_hold"),
                            valueText: "\(settings.iceThawHoldSeconds) s",
                            binding: intBinding(\.iceThawHoldSeconds),
                            range: 3...15, step: 1,
                            hint: L10n.t("create_ice_thaw_hold_hint"))
                sliderBlock(title: L10n.t("create_ice_melt"),
                            valueText: "\(settings.iceMeltSeconds) s",
                            binding: intBinding(\.iceMeltSeconds),
                            range: 20...120, step: 10,
                            hint: L10n.t("create_ice_melt_hint"))
            }
        }
        .padding(16)
        .cardStyle()
    }

    private func modeLabelKey(_ mode: String) -> String {
        switch mode {
        case GameSettings.modeZombie: return "mode_zombie"
        case GameSettings.modeAssassin: return "mode_assassin"
        case GameSettings.modeIce: return "mode_ice"
        default: return "mode_classic"
        }
    }

    // MARK: - Zone

    private var zoneSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            SectionTitle(text: L10n.t("section_game_zone"))
            sliderBlock(title: L10n.t("create_start_size"),
                        valueText: "\(settings.initialRadiusMeters) m",
                        binding: intBinding(\.initialRadiusMeters),
                        range: 100...1500, step: 50,
                        hint: L10n.t("create_radius_hint"))
            VStack(alignment: .leading, spacing: 6) {
                Toggle(isOn: $settings.autoShrink) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L10n.t("create_auto_shrink"))
                            .font(.system(size: 14, weight: .semibold, design: .rounded))
                            .foregroundColor(.white)
                        Text(L10n.t("create_auto_shrink_desc"))
                            .font(.system(size: 11, weight: .medium, design: .rounded))
                            .foregroundColor(Theme.textSecondary)
                    }
                }
                .tint(Theme.mint)
                hintText(L10n.t("create_auto_shrink_hint"))
            }
            ValueSlider(title: L10n.t("create_shrink_speed"),
                        valueText: shrinkValueText(settings.shrinkMetersPerMinute),
                        value: intBinding(\.shrinkMetersPerMinute),
                        range: 0...50, step: 1,
                        disabled: settings.autoShrink)
                .opacity(settings.autoShrink ? 0.45 : 1)
            hintText(L10n.t("create_shrink_hint"))
            if settings.autoShrink {
                Text(L10n.t("create_auto_shrink_preview",
                            settings.shrinkMetersPerMinute,
                            settings.roundMinutes,
                            settings.initialRadiusMeters,
                            GameSettings.autoEndRadius(radius: settings.initialRadiusMeters,
                                                       roundMinutes: settings.roundMinutes,
                                                       shrink: settings.shrinkMetersPerMinute)))
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundColor(Theme.mint)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .cardStyle()
    }

    private func shrinkValueText(_ value: Int) -> String {
        return value == 0 ? L10n.t("game_static") : "\(value) m/min"
    }

    // MARK: - Pace

    private var paceSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            SectionTitle(text: L10n.t("section_pace_signals"))
            sliderBlock(title: L10n.t("create_round_duration"),
                        valueText: "\(settings.roundMinutes) min",
                        binding: intBinding(\.roundMinutes),
                        range: 5...120, step: 5,
                        hint: L10n.t("create_round_hint"))
            sliderBlock(title: L10n.t("create_ping_interval"),
                        valueText: "\(settings.pingIntervalSeconds) s",
                        binding: intBinding(\.pingIntervalSeconds),
                        range: 15...300, step: 15,
                        hint: L10n.t("create_ping_hint"))
        }
        .padding(16)
        .cardStyle()
    }

    // MARK: - Hide, team & shop

    private var teamShopSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            SectionTitle(text: L10n.t("section_hide_team_shop"))
            sliderBlock(title: L10n.t("create_hide_duration"),
                        valueText: "\(settings.hideSeconds) s",
                        binding: intBinding(\.hideSeconds),
                        range: 5...120, step: 5,
                        hint: L10n.t("create_hide_hint"))
            VStack(alignment: .leading, spacing: 6) {
                Toggle(isOn: $settings.teamLive) {
                    Text(L10n.t("create_team_live"))
                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                        .foregroundColor(.white)
                }
                .tint(Theme.mint)
                hintText(L10n.t("create_team_live_hint"))
            }
            VStack(alignment: .leading, spacing: 6) {
                Toggle(isOn: $settings.shopEnabled) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L10n.t("create_shop_enable"))
                            .font(.system(size: 14, weight: .semibold, design: .rounded))
                            .foregroundColor(.white)
                        Text(L10n.t("create_shop_desc"))
                            .font(.system(size: 11, weight: .medium, design: .rounded))
                            .foregroundColor(Theme.textSecondary)
                    }
                }
                .tint(Theme.mint)
                hintText(L10n.t("create_shop_hint"))
            }
            VStack(alignment: .leading, spacing: 6) {
                Toggle(isOn: $settings.roleReveal) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L10n.t("create_role_reveal"))
                            .font(.system(size: 14, weight: .semibold, design: .rounded))
                            .foregroundColor(.white)
                        Text(L10n.t("create_role_reveal_desc"))
                            .font(.system(size: 11, weight: .medium, design: .rounded))
                            .foregroundColor(Theme.textSecondary)
                    }
                }
                .tint(Theme.mint)
                hintText(L10n.t("create_role_reveal_hint"))
            }
        }
        .padding(16)
        .cardStyle()
    }

    // MARK: - Grace

    private var graceSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            SectionTitle(text: L10n.t("section_zone_rule"))
            sliderBlock(title: L10n.t("create_grace"),
                        valueText: "\(settings.graceSeconds) s",
                        binding: intBinding(\.graceSeconds),
                        range: 10...120, step: 5,
                        hint: L10n.t("create_grace_hint"))
            hintText(L10n.t("create_start_note"))
        }
        .padding(16)
        .cardStyle()
    }

    private func sliderBlock(title: String,
                             valueText: String,
                             binding: Binding<Double>,
                             range: ClosedRange<Double>,
                             step: Double,
                             hint: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ValueSlider(title: title, valueText: valueText, value: binding,
                        range: range, step: step)
            hintText(hint)
        }
    }

    private func hintText(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .medium, design: .rounded))
            .foregroundColor(Theme.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: - Submit & overlay

    private var submitButton: some View {
        Button {
            if isEdit {
                saveLobbySettings()
            } else {
                startCreateFlow()
            }
        } label: {
            HStack(spacing: 10) {
                if connecting {
                    ProgressView().tint(Color.black)
                }
                Text(L10n.t(isEdit ? "create_save_settings" : "create_lobby_button"))
            }
        }
        .buttonStyle(PrimaryButtonStyle())
        .disabled(connecting)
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
                Button {
                    confirmClose()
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

    // MARK: - Bindings

    private func intBinding(_ keyPath: WritableKeyPath<GameSettings, Int>) -> Binding<Double> {
        return Binding(
            get: { Double(settings[keyPath: keyPath]) },
            set: { newValue in
                let rounded = Int(newValue.rounded())
                if settings[keyPath: keyPath] != rounded {
                    settings[keyPath: keyPath] = rounded
                }
            }
        )
    }

    private func applyAutoSettings() {
        guard settings.autoShrink else { return }
        let computed = GameSettings.calculateAutoShrink(
            radius: settings.initialRadiusMeters, roundMinutes: settings.roundMinutes)
        if settings.shrinkMetersPerMinute != computed {
            settings.shrinkMetersPerMinute = computed
        }
    }

    // MARK: - Actions

    private func startCreateFlow() {
        guard !isEdit, !connecting else { return }
        guard CLLocationManager.locationServicesEnabled() else {
            showLocationOffDialog()
            return
        }
        switch location.status {
        case .authorizedWhenInUse, .authorizedAlways:
            pendingPermission = false
            performCreate()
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

    private func performCreate() {
        guard !connecting else { return }
        connecting = true
        launchedLobby = false
        overlayStatus = L10n.t("connecting")
        client.createGame(playerName: AppPrefs.playerName, settings: settings)

        let token = UUID()
        timeoutToken = token
        DispatchQueue.main.asyncAfter(deadline: .now() + 22.0) {
            guard timeoutToken == token, connecting, !launchedLobby else { return }
            connecting = false
            client.shutdown()
            showConnectionError(L10n.t("create_connect_timeout"))
        }
    }

    private func checkAdmission() {
        guard !isEdit, connecting, !launchedLobby, let lobby = client.lobby else { return }
        guard client.phase == .lobby, lobby.hasPlayer(client.playerId) else { return }
        launchedLobby = true
        connecting = false
        timeoutToken = UUID()
        overlayStatus = L10n.t("create_lobby_ready")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            dismiss()
        }
    }

    private func saveLobbySettings() {
        guard client.isHost, client.lobby != nil else {
            onToast?(L10n.t("create_lobby_inactive"))
            dismiss()
            return
        }
        client.updateLobbySettings(settings)
        onToast?(L10n.t("create_settings_updated"))
        dismiss()
    }

    private func confirmClose() {
        if isEdit {
            dismiss()
            return
        }
        if connecting {
            alert = AppAlert(title: L10n.t("create_cancel_connection_title"),
                             message: L10n.t("create_cancel_connection_message"),
                             primaryTitle: L10n.t("leave"),
                             primaryDestructive: true,
                             primaryAction: {
                                 timeoutToken = UUID()
                                 connecting = false
                                 client.shutdown()
                                 dismiss()
                             },
                             secondaryTitle: L10n.t("cancel"))
        } else {
            dismiss()
        }
    }

    private func showConnectionError(_ message: String) {
        alert = AppAlert(title: L10n.t("create_connection_failed_title"),
                         message: message,
                         primaryTitle: L10n.t("retry"),
                         primaryAction: {
                             connecting = false
                             startCreateFlow()
                         },
                         secondaryTitle: L10n.t("cancel"),
                         secondaryAction: {
                             timeoutToken = UUID()
                             connecting = false
                             client.shutdown()
                             dismiss()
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
}

struct ValueSlider: View {
    let title: String
    let valueText: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    var disabled = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundColor(.white)
                Spacer()
                Text(valueText)
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .foregroundColor(Theme.mint)
                    .monospacedDigit()
            }
            Slider(value: $value, in: range, step: step)
                .tint(Theme.mint)
                .disabled(disabled)
        }
    }
}

struct StepperRow: View {
    let title: String
    let value: String
    @Binding var valueBinding: Int
    let range: ClosedRange<Int>
    let step: Int

    var body: some View {
        HStack {
            Text(title)
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .foregroundColor(.white)
            Spacer()
            Text(value)
                .font(.system(size: 13, weight: .bold, design: .rounded))
                .foregroundColor(Theme.mint)
                .monospacedDigit()
            Stepper("", value: $valueBinding, in: range, step: step)
                .labelsHidden()
                .tint(Theme.mint)
        }
    }
}

struct ModeOption: Identifiable {
    let id: String
    let icon: String
    let key: String
}
