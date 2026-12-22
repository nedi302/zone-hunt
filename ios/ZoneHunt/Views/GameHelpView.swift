import SwiftUI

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