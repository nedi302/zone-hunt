import SwiftUI
import UIKit

private struct ReplaySelection: Identifiable {
    let id: String
}

struct ReplayListView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var replays: [GameReplay] = []
    @State private var selected: ReplaySelection?
    @State private var alert: AppAlert?
    @State private var toastText: String?
    @State private var toastToken = UUID()

    var body: some View {
        NavigationStack {
            ZStack {
                AppBackground()
                VStack(spacing: 0) {
                    header
                    ScrollView(showsIndicators: false) {
                        VStack(spacing: 10) {
                            if replays.isEmpty {
                                emptyState
                            } else {
                                ForEach(replays, id: \.id) { replay in
                                    replayRow(replay)
                                }
                            }
                            Text(L10n.t("replays_note"))
                                .font(.system(size: 10, weight: .medium, design: .rounded))
                                .foregroundColor(Theme.textSecondary)
                                .multilineTextAlignment(.center)
                                .padding(.top, 10)
                        }
                        .padding(.horizontal, 20)
                        .padding(.top, 6)
                        .padding(.bottom, 28)
                    }
                }
                if let toast = toastText {
                    VStack {
                        Spacer()
                        ToastPill(text: toast)
                            .padding(.bottom, 26)
                    }
                    .transition(.opacity)
                    .allowsHitTesting(false)
                }
            }
            .navigationBarHidden(true)
        }
        .onAppear {
            loadReplays()
        }
        .sheet(item: $selected, onDismiss: { loadReplays() }) { item in
            ReplayPlayerView(replayId: item.id)
        }
        .appAlert($alert)
    }

    private var header: some View {
        HStack(spacing: 12) {
            Button {
                dismiss()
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

            VStack(alignment: .leading, spacing: 1) {
                KickerText(text: L10n.t("replays_title"))
                Text(L10n.t("replays_sub"))
                    .font(.system(size: 23, weight: .heavy, design: .rounded))
                    .foregroundColor(.white)
            }
            Spacer(minLength: 0)
            Text("\(replays.count)")
                .font(.system(size: 10, weight: .bold, design: .rounded))
                .foregroundColor(Theme.textSecondary)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Capsule().fill(Theme.cardStrong))
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 10)
    }

    private var emptyState: some View {
        VStack(spacing: 0) {
            Image(systemName: "play.rectangle.fill")
                .font(.system(size: 38, weight: .regular))
                .foregroundColor(Theme.mint)
            Text(L10n.t("replays_empty_title"))
                .font(.system(size: 20, weight: .heavy, design: .rounded))
                .foregroundColor(.white)
                .padding(.top, 14)
            Text(L10n.t("replays_empty_text"))
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .foregroundColor(Theme.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 6)
        }
        .padding(30)
        .frame(maxWidth: .infinity)
        .cardStyle()
    }

    private func replayRow(_ replay: GameReplay) -> some View {
        HStack(alignment: .center, spacing: 8) {
            Button {
                selected = ReplaySelection(id: replay.id)
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Text(rowDate(replay))
                        .font(.system(size: 15, weight: .bold, design: .rounded))
                        .foregroundColor(.white)
                    Text(rowDetails(replay))
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .foregroundColor(Theme.textSecondary)
                        .lineLimit(2)
                    Text(rowResult(replay))
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .foregroundColor(Theme.textSecondary)
                        .lineLimit(2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                confirmDelete(replay)
            } label: {
                Image(systemName: "trash.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(Theme.red)
                    .frame(width: 40, height: 40)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Theme.cardStrong)
                    )
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L10n.t("replay_delete_desc"))

            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .bold))
                .foregroundColor(Theme.textSecondary)
        }
        .padding(.leading, 16)
        .padding(.trailing, 10)
        .padding(.vertical, 14)
        .cardStyle()
    }

    private func rowDate(_ replay: GameReplay) -> String {
        let timestamp = replay.startedAt > 0 ? replay.startedAt : replay.endedAt
        if timestamp <= 0 { return L10n.t("replay_date_unknown") }
        return DateText.replayTimestamp(timestamp)
    }

    private func rowDetails(_ replay: GameReplay) -> String {
        let players = L10n.plural("players_count", replay.players.count)
        return L10n.t("replay_details", replay.code, Geo.formatClock(replay.durationMs), players)
            + " · " + ReplayTexts.modeLabel(replay.mode)
    }

    private func rowResult(_ replay: GameReplay) -> String {
        let outcome = ReplayTexts.outcome(replay)
        let classic = GameSettings.normalizeMode(replay.mode) == GameSettings.modeClassic
        if classic && (replay.winner == "SEEKER" || replay.winner == "HIDERS") {
            let seekerName = replay.seeker()?.name ?? "—"
            return L10n.t("replay_result_prefix", seekerName) + " · " + outcome
        }
        return outcome
    }

    private func loadReplays() {
        replays = ReplayStore.list()
    }

    private func confirmDelete(_ replay: GameReplay) {
        let date = replay.startedAt <= 0
            ? L10n.t("replay_date_unknown")
            : DateText.mediumDate(replay.startedAt)
        alert = AppAlert(title: L10n.t("replay_delete_title"),
                         message: L10n.t("replay_delete_message", date),
                         primaryTitle: L10n.t("delete"),
                         primaryDestructive: true,
                         primaryAction: {
                             if ReplayStore.delete(replay.id) {
                                 loadReplays()
                                 showToast(L10n.t("replay_deleted"))
                             } else {
                                 showToast(L10n.t("replay_delete_failed"))
                             }
                         },
                         secondaryTitle: L10n.t("cancel"))
    }

    private func showToast(_ text: String) {
        let token = UUID()
        toastToken = token
        toastText = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.4) {
            if toastToken == token {
                withAnimation(.easeOut(duration: 0.2)) {
                    toastText = nil
                }
            }
        }
    }
}
