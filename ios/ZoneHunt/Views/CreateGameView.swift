import SwiftUI

struct CreateGameView: View {
    @ObservedObject var client: GameClient
    let isEdit: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var settings: GameSettings
    @State private var name: String

    init(client: GameClient, existing: GameSettings? = nil) {
        self.client = client
        self.isEdit = existing != nil
        var initial = existing ?? GameSettings()
        if initial.autoShrink {
            initial.shrinkMetersPerMinute = GameSettings.calculateAutoShrink(
                radius: initial.initialRadiusMeters, roundMinutes: initial.roundMinutes)
        }
        _settings = State(initialValue: initial)
        _name = State(initialValue: UserDefaults.standard.string(forKey: "playerName") ?? "")
    }

    var body: some View {
        NavigationStack {
            ZStack {
                AppBackground()
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 18) {
                        if isEdit {
                            KickerText(text: L10n.t("create_edit_title"))
                        } else {
                            KickerText(text: L10n.t("create_kicker"))
                        }
                        Text(L10n.t(isEdit ? "create_edit_title" : "create_title"))
                            .font(.system(size: 30, weight: .black, design: .rounded))
                            .foregroundColor(.white)
                        Text(L10n.t(isEdit ? "create_edit_sub" : "create_sub"))
                            .font(.system(size: 13, weight: .medium, design: .rounded))
                            .foregroundColor(Theme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)

                        if !isEdit {
                            nameSection
                        }
                        modeSection
                        zoneSection
                        paceSection
                        teamSection
                        if settings.mode != GameSettings.modeClassic {
                            modeOptionsSection
                        }
                        submitButton
                        Text(L10n.t(isEdit ? "create_edit_footnote" : "create_footnote"))
                            .font(.system(size: 11, weight: .medium, design: .rounded))
                            .foregroundColor(Theme.textSecondary)
                            .frame(maxWidth: .infinity)
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 18)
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
                    Text(L10n.t("app_name"))
                        .font(.system(size: 14, weight: .bold, design: .rounded))
                        .foregroundColor(.white)
                }
            }
        }
        .interactiveDismissDisabled(client.busy)
        .alert(L10n.t("app_name"), isPresented: Binding(
            get: { client.errorMessage != nil },
            set: { if !$0 { client.errorMessage = nil } }
        )) {
            Button(L10n.t("ok"), role: .cancel) { client.errorMessage = nil }
        } message: {
            Text(client.errorMessage ?? "")
        }
        .onChange(of: settings.initialRadiusMeters) { _ in applyAutoSettings() }
        .onChange(of: settings.roundMinutes) { _ in applyAutoSettings() }
        .onChange(of: settings.autoShrink) { _ in applyAutoSettings() }
    }

    private var nameSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(text: L10n.t("your_name"))
            TextField(L10n.t("player_name_hint"), text: $name)
                .textInputAutocapitalization(.words)
                .autocorrectionDisabled()
                .padding(14)
                .background(RoundedRectangle(cornerRadius: 14).fill(Theme.cardStrong))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.border, lineWidth: 1))
                .foregroundColor(.white)
        }
    }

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

    private var zoneSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionTitle(text: L10n.t("section_game_zone"))
            ValueSlider(title: L10n.t("create_start_size"),
                        valueText: "\(settings.initialRadiusMeters) m",
                        value: Binding(
                            get: { Double(settings.initialRadiusMeters) },
                            set: { settings.initialRadiusMeters = Int($0) }
                        ),
                        range: 100...1500, step: 25)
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
            ValueSlider(title: L10n.t("create_shrink_speed"),
                        valueText: "\(settings.shrinkMetersPerMinute) m/min",
                        value: Binding(
                            get: { Double(settings.shrinkMetersPerMinute) },
                            set: { settings.shrinkMetersPerMinute = Int($0) }
                        ),
                        range: 0...50, step: 1,
                        disabled: settings.autoShrink)
                .opacity(settings.autoShrink ? 0.45 : 1)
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
                Text(L10n.t("create_auto_shrink_hint"))
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .cardStyle()
    }

    private var paceSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionTitle(text: L10n.t("section_pace_signals"))
            ValueSlider(title: L10n.t("create_round_duration"),
                        valueText: "\(settings.roundMinutes) min",
                        value: Binding(
                            get: { Double(settings.roundMinutes) },
                            set: { settings.roundMinutes = Int($0) }
                        ),
                        range: 5...120, step: 5)
            ValueSlider(title: L10n.t("create_ping_interval"),
                        valueText: "\(settings.pingIntervalSeconds) s",
                        value: Binding(
                            get: { Double(settings.pingIntervalSeconds) },
                            set: { settings.pingIntervalSeconds = Int($0) }
                        ),
                        range: 10...300, step: 5)
            ValueSlider(title: L10n.t("create_hide_duration"),
                        valueText: "\(settings.hideSeconds) s",
                        value: Binding(
                            get: { Double(settings.hideSeconds) },
                            set: { settings.hideSeconds = Int($0) }
                        ),
                        range: 5...120, step: 5)
            ValueSlider(title: L10n.t("create_grace"),
                        valueText: "\(settings.graceSeconds) s",
                        value: Binding(
                            get: { Double(settings.graceSeconds) },
                            set: { settings.graceSeconds = Int($0) }
                        ),
                        range: 5...120, step: 5)
        }
        .padding(16)
        .cardStyle()
    }

    private var teamSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(text: L10n.t("section_hide_team_shop"))
            Toggle(isOn: $settings.teamLive) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.t("create_team_live"))
                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                        .foregroundColor(.white)
                    Text(L10n.t("create_team_live_desc"))
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .foregroundColor(Theme.textSecondary)
                }
            }
            .tint(Theme.mint)
            Text(L10n.t("create_start_note"))
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .cardStyle()
    }

    private var modeOptionsSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionTitle(text: L10n.t("game_help_rules"))
            if settings.mode == GameSettings.modeZombie {
                StepperRow(title: L10n.t("create_zombie_conversion"),
                           value: "\(settings.zombieConversionSeconds) s",
                           valueBinding: Binding(
                            get: { settings.zombieConversionSeconds },
                            set: { settings.zombieConversionSeconds = $0 }),
                           range: 5...60, step: 5)
                StepperRow(title: L10n.t("create_zombie_sense"),
                           value: "\(settings.zombieSenseIntervalSeconds) s",
                           valueBinding: Binding(
                            get: { settings.zombieSenseIntervalSeconds },
                            set: { settings.zombieSenseIntervalSeconds = $0 }),
                           range: 15...120, step: 15)
            } else if settings.mode == GameSettings.modeAssassin {
                StepperRow(title: L10n.t("create_assassin_radius"),
                           value: "\(settings.assassinKillRadiusMeters) m",
                           valueBinding: Binding(
                            get: { settings.assassinKillRadiusMeters },
                            set: { settings.assassinKillRadiusMeters = $0 }),
                           range: 10...60, step: 5)
                Toggle(L10n.t("create_assassin_ping_only"), isOn: $settings.assassinTargetPingOnly)
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundColor(.white)
                    .tint(Theme.mint)
            } else if settings.mode == GameSettings.modeIce {
                StepperRow(title: L10n.t("create_ice_thaw_radius"),
                           value: "\(settings.iceThawRadiusMeters) m",
                           valueBinding: Binding(
                            get: { settings.iceThawRadiusMeters },
                            set: { settings.iceThawRadiusMeters = $0 }),
                           range: 5...40, step: 5)
                StepperRow(title: L10n.t("create_ice_thaw_hold"),
                           value: "\(settings.iceThawHoldSeconds) s",
                           valueBinding: Binding(
                            get: { settings.iceThawHoldSeconds },
                            set: { settings.iceThawHoldSeconds = $0 }),
                           range: 3...15, step: 1)
                StepperRow(title: L10n.t("create_ice_melt"),
                           value: "\(settings.iceMeltSeconds) s",
                           valueBinding: Binding(
                            get: { settings.iceMeltSeconds },
                            set: { settings.iceMeltSeconds = $0 }),
                           range: 20...120, step: 10)
            }
        }
        .padding(16)
        .cardStyle()
    }

    private var submitButton: some View {
        Button {
            if isEdit {
                client.updateLobbySettings(settings)
                dismiss()
            } else {
                UserDefaults.standard.set(name, forKey: "playerName")
                client.createGame(playerName: name, settings: settings)
            }
        } label: {
            HStack(spacing: 10) {
                if client.busy && !isEdit {
                    ProgressView().tint(Color.black)
                }
                Text(L10n.t(isEdit ? "create_save_settings" : "create_lobby_button"))
            }
        }
        .buttonStyle(PrimaryButtonStyle())
        .disabled((client.busy && !isEdit) || (!isEdit && name.trimmingCharacters(in: .whitespaces).isEmpty))
    }

    private func applyAutoSettings() {
        guard settings.autoShrink else { return }
        settings.shrinkMetersPerMinute = GameSettings.calculateAutoShrink(
            radius: settings.initialRadiusMeters, roundMinutes: settings.roundMinutes)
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
