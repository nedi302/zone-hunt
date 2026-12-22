import SwiftUI

struct ChatView: View {
    @ObservedObject var client: GameClient
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var teamOnly = false
    @FocusState private var inputFocused: Bool

    var body: some View {
        NavigationStack {
            ZStack {
                AppBackground()
                VStack(spacing: 0) {
                    scopePicker
                    Divider().overlay(Theme.border)
                    messages
                    inputBar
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
                    Text(L10n.t("chat_title"))
                        .font(.system(size: 13, weight: .black, design: .rounded))
                        .tracking(2)
                        .foregroundColor(.white)
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Circle()
                        .fill(client.connected ? Theme.mint : Theme.orange)
                        .frame(width: 8, height: 8)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .onAppear {
            if client.runtime == nil {
                teamOnly = false
            }
        }
    }

    private var scopePicker: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                scopeButton(L10n.t("chat_all"), active: !teamOnly) {
                    teamOnly = false
                }
                scopeButton(L10n.t("chat_team"), active: teamOnly) {
                    teamOnly = true
                }
            }
            Text(teamHint)
                .font(.system(size: 10, weight: .medium, design: .rounded))
                .foregroundColor(Theme.textSecondary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private func scopeButton(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .bold, design: .rounded))
                .tracking(1)
                .foregroundColor(active ? Theme.mint : Theme.textSoft)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(active ? Theme.mint.opacity(0.16) : Theme.card)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(active ? Theme.mint : Theme.border, lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
    }

    private var teamHint: String {
        guard let settings = client.runtime?.lobby.settings else {
            return L10n.t("chat_team_note")
        }
        let me = client.me
        if settings.isZombie {
            return L10n.t(me?.isZombie == true ? "chat_team_hint_zombies" : "chat_team_hint_survivors")
        }
        if settings.isAssassin {
            return L10n.t("chat_team_hint_assassins")
        }
        return L10n.t(me?.isSeeker == true ? "chat_team_hint_seekers" : "chat_team_hint_hiders")
    }

    private var messages: some View {
        ScrollViewReader { proxy in
            ScrollView(showsIndicators: false) {
                LazyVStack(spacing: 10) {
                    if filteredMessages.isEmpty {
                        VStack(spacing: 10) {
                            Image(systemName: "bubble.left.and.bubble.right")
                                .font(.system(size: 30, weight: .light))
                                .foregroundColor(Theme.textSecondary)
                            Text(L10n.t("chat_empty"))
                                .font(.system(size: 13, weight: .medium, design: .rounded))
                                .foregroundColor(Theme.textSecondary)
                                .multilineTextAlignment(.center)
                        }
                        .padding(.top, 48)
                    }
                    ForEach(filteredMessages) { message in
                        bubble(message)
                            .id(message.id)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .onChange(of: filteredMessages.count) { _ in
                guard let last = filteredMessages.last else { return }
                withAnimation(.easeOut(duration: 0.2)) {
                    proxy.scrollTo(last.id, anchor: .bottom)
                }
            }
        }
    }

    private var filteredMessages: [ChatMessage] {
        guard let runtime = client.runtime else { return client.chatMessages }
        let scope: String = teamOnly ? ChatMessage.scopeTeam : ChatMessage.scopeAll
        return client.chatMessages.filter { message in
            (scope == ChatMessage.scopeAll) || (message.isTeam && scope == ChatMessage.scopeTeam)
        }
    }

    private func bubble(_ message: ChatMessage) -> some View {
        let mine = message.senderId == client.playerId
        let color = colorForRole(message.role)
        return HStack(alignment: .bottom, spacing: 8) {
            if mine { Spacer(minLength: 40) }
            if !mine {
                Circle()
                    .fill(color.opacity(0.18))
                    .frame(width: 30, height: 30)
                    .overlay(
                        Text(initials(message.senderName))
                            .font(.system(size: 10, weight: .black, design: .rounded))
                            .foregroundColor(color)
                    )
            }
            VStack(alignment: mine ? .trailing : .leading, spacing: 4) {
                HStack(spacing: 6) {
                    if message.isTeam {
                        Pill(text: L10n.t("game_team_scope"), color: color)
                    }
                    Text(mine ? L10n.t("you") : message.senderName)
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                        .foregroundColor(mine ? Theme.mint : color)
                        .lineLimit(1)
                }
                Text(message.text)
                    .font(.system(size: 14, weight: .medium, design: .rounded))
                    .foregroundColor(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(mine ? Theme.mint.opacity(0.16) : Theme.cardStrong)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(mine ? Theme.mint.opacity(0.3) : Theme.border, lineWidth: 1)
                    )
                Text(clock(message.timestamp))
                    .font(.system(size: 9, weight: .medium, design: .rounded))
                    .foregroundColor(Theme.textSecondary)
            }
            if !mine { Spacer(minLength: 40) }
        }
        .frame(maxWidth: .infinity, alignment: mine ? .trailing : .leading)
    }

    private var inputBar: some View {
        VStack(spacing: 0) {
            Divider().overlay(Theme.border)
            HStack(spacing: 10) {
                TextField(L10n.t("chat_hint"), text: $text, axis: .vertical)
                    .lineLimit(1...4)
                    .focused($inputFocused)
                    .font(.system(size: 14, weight: .medium, design: .rounded))
                    .foregroundColor(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(Theme.cardStrong)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(Theme.border, lineWidth: 1)
                    )
                Button {
                    send()
                } label: {
                    Image(systemName: "paperplane.fill")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundColor(Color.black)
                        .frame(width: 42, height: 42)
                        .background(Circle().fill(Theme.mint))
                }
                .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .opacity(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.4 : 1)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .background(Theme.background.opacity(0.85))
    }

    private func send() {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        if client.sendChat(clean, scope: teamOnly ? ChatMessage.scopeTeam : ChatMessage.scopeAll) {
            text = ""
            inputFocused = true
        } else {
            // Do not mutate client.errorMessage - let the client handle it
            // Short toast will be shown by the UI tick handler
        }
    }

    private func clock(_ millis: Int64) -> String {
        guard millis > 0 else { return "" }
        let date = Date(timeIntervalSince1970: Double(millis) / 1000.0)
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }

    private func initials(_ name: String) -> String {
        let parts = name.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: " ")
        if parts.isEmpty { return "?" }
        if parts.count == 1 { return String(parts[0].prefix(2)).uppercased() }
        return (String(parts[0].prefix(1)) + String(parts[parts.count - 1].prefix(1))).uppercased()
    }

    private func colorForRole(_ role: String) -> Color {
        switch role {
        case "SEEKER": return Theme.mint
        case "ZOMBIE": return Theme.purple
        case "ASSASSIN": return Theme.red
        default: return Theme.mint
        }
    }
}