import SwiftUI

struct JoinGameView: View {
    @ObservedObject var client: GameClient
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var code = ""

    init(client: GameClient) {
        self.client = client
        _name = State(initialValue: UserDefaults.standard.string(forKey: "playerName") ?? "")
    }

    var body: some View {
        NavigationStack {
            ZStack {
                AppBackground()
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 18) {
                        KickerText(text: L10n.t("join_kicker"))
                        Text(L10n.t("join_title"))
                            .font(.system(size: 32, weight: .black, design: .rounded))
                            .foregroundColor(.white)
                        Text(L10n.t("join_sub"))
                            .font(.system(size: 13, weight: .medium, design: .rounded))
                            .foregroundColor(Theme.textSecondary)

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

                        VStack(alignment: .leading, spacing: 10) {
                            SectionTitle(text: L10n.t("join_code_label"))
                            TextField("0000", text: $code)
                                .keyboardType(.numberPad)
                                .multilineTextAlignment(.center)
                                .font(.system(size: 42, weight: .black, design: .monospaced))
                                .tracking(10)
                                .foregroundColor(Theme.mint)
                                .padding(.vertical, 18)
                                .frame(maxWidth: .infinity)
                                .background(RoundedRectangle(cornerRadius: 18).fill(Theme.cardStrong))
                                .overlay(RoundedRectangle(cornerRadius: 18).stroke(Theme.border, lineWidth: 1))
                                .onChange(of: code) { value in
                                    let digits = value.filter { $0.isNumber }
                                    code = String(digits.prefix(4))
                                }
                        }

                        Button {
                            UserDefaults.standard.set(name, forKey: "playerName")
                            client.joinGame(playerName: name, code: code)
                        } label: {
                            HStack(spacing: 10) {
                                if client.busy {
                                    ProgressView().tint(Color.black)
                                }
                                Text(L10n.t("join_button"))
                            }
                        }
                        .buttonStyle(PrimaryButtonStyle())
                        .disabled(client.busy || code.count != 4
                                  || name.trimmingCharacters(in: .whitespaces).isEmpty)

                        if client.busy {
                            HStack(spacing: 8) {
                                ProgressView().tint(Theme.mint)
                                Text(L10n.t("join_searching", code))
                                    .font(.system(size: 12, weight: .medium, design: .rounded))
                                    .foregroundColor(Theme.textSecondary)
                            }
                            .frame(maxWidth: .infinity)
                        }

                        Text(L10n.t("join_footnote"))
                            .font(.system(size: 11, weight: .medium, design: .rounded))
                            .foregroundColor(Theme.textSecondary)
                            .frame(maxWidth: .infinity)
                            .multilineTextAlignment(.center)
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
        .onChange(of: client.phase) { phase in
            if phase == .lobby { dismiss() }
        }
    }
}
