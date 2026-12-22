import SwiftUI

struct GameActionView: View {
    @ObservedObject var client: GameClient
    @Environment(\.dismiss) private var dismiss
    @State private var selectedId = ""
    @State private var code = ""
    @State private var errorText: String?

    private var isAssassin: Bool {
        return client.runtime?.lobby.settings.isAssassin ?? false
    }

    var body: some View {
        NavigationStack {
            ZStack {
                AppBackground()
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 16) {
                        if isAssassin {
                            assassinContent
                        } else {
                            catchContent
                        }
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
                    Text(L10n.t(isAssassin ? "game_kill_title" : "game_found_someone"))
                        .font(.system(size: 13, weight: .black, design: .rounded))
                        .tracking(1.4)
                        .foregroundColor(.white)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .onAppear {
            if selectedId.isEmpty, let first = client.catchTargets().first {
                selectedId = first.id
            }
        }
    }

    private var catchContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L10n.t("game_enter_catch"))
                .font(.system(size: 13, weight: .medium, design: .rounded))
                .foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            if client.catchTargets().isEmpty {
                Text(L10n.t("game_no_hiders_left"))
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                    .foregroundColor(Theme.orange)
            } else {
                ForEach(client.catchTargets()) { target in
                    targetRow(target)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                SectionTitle(text: L10n.t("game_enter_catch_code"))
                TextField("0000", text: $code)
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.center)
                    .font(.system(size: 36, weight: .black, design: .monospaced))
                    .tracking(8)
                    .foregroundColor(Theme.mint)
                    .padding(.vertical, 14)
                    .background(RoundedRectangle(cornerRadius: 16).fill(Theme.cardStrong))
                    .overlay(RoundedRectangle(cornerRadius: 16).stroke(Theme.border, lineWidth: 1))
                    .onChange(of: code) { value in
                        code = String(value.filter { $0.isNumber }.prefix(4))
                    }
            }

            if let errorText = errorText {
                Text(errorText)
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundColor(Theme.red)
            }

            Button {
                submitCatch()
            } label: {
                Text(L10n.t("game_catch"))
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(selectedId.isEmpty || code.count != 4)

            if let target = client.catchTargets().first(where: { $0.id == selectedId }) {
                Text(L10n.t("game_shows_code", target.name))
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundColor(Theme.textSecondary)
            }
        }
    }

    private func targetRow(_ target: Player) -> some View {
        let selected = selectedId == target.id
        return Button {
            selectedId = target.id
        } label: {
            HStack(spacing: 12) {
                Circle()
                    .fill(Theme.color(for: target).opacity(0.18))
                    .frame(width: 38, height: 38)
                    .overlay(
                        Text(target.initials)
                            .font(.system(size: 13, weight: .black, design: .rounded))
                            .foregroundColor(Theme.color(for: target))
                    )
                VStack(alignment: .leading, spacing: 2) {
                    Text(target.name)
                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                        .foregroundColor(.white)
                    if target.frozen {
                        Text(L10n.t("game_role_frozen"))
                            .font(.system(size: 10, weight: .bold, design: .rounded))
                            .foregroundColor(Theme.cyan)
                    }
                }
                Spacer()
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .foregroundColor(selected ? Theme.mint : Theme.textSecondary)
            }
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: 14)
                    .fill(selected ? Theme.mint.opacity(0.10) : Theme.card)
            )
        }
        .buttonStyle(.plain)
    }

    private var assassinContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionTitle(text: L10n.t("game_your_target"))
            if let target = client.myAssassinTarget(), target.alive {
                HStack(spacing: 14) {
                    Circle()
                        .fill(Theme.red.opacity(0.18))
                        .frame(width: 54, height: 54)
                        .overlay(
                            Text(target.initials)
                                .font(.system(size: 18, weight: .black, design: .rounded))
                                .foregroundColor(Theme.red)
                        )
                    VStack(alignment: .leading, spacing: 3) {
                        Text(target.name)
                            .font(.system(size: 20, weight: .bold, design: .rounded))
                            .foregroundColor(.white)
                        if let distance = client.assassinTargetDistance() {
                            Text(L10n.t("game_target_distance", target.name,
                                        Geo.formatDistance(Int(distance.rounded()))))
                                .font(.system(size: 12, weight: .medium, design: .rounded))
                                .foregroundColor(Theme.textSecondary)
                        } else {
                            Text(L10n.t("game_target_waiting"))
                                .font(.system(size: 12, weight: .medium, design: .rounded))
                                .foregroundColor(Theme.textSecondary)
                        }
                    }
                }
                .padding(14)
                .cardStyle()
            } else {
                Text(L10n.t("game_target_none"))
                    .font(.system(size: 16, weight: .bold, design: .rounded))
                    .foregroundColor(Theme.orange)
            }

            if let errorText = errorText {
                Text(errorText)
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundColor(Theme.red)
            }

            Button {
                let result = client.submitAssassinKill()
                if result.success {
                    dismiss()
                } else {
                    errorText = result.message
                }
            } label: {
                Text(L10n.t("game_kill"))
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(client.myAssassinTarget() == nil)

            Text(L10n.t("game_assassin_objective"))
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .foregroundColor(Theme.textSecondary)
        }
    }

    private func submitCatch() {
        guard let target = client.catchTargets().first(where: { $0.id == selectedId }) else { return }
        let result = client.submitCatch(targetId: target.id, enteredCode: code)
        if result.success {
            dismiss()
        } else {
            errorText = result.message
        }
    }
}
