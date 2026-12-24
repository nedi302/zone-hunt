import SwiftUI

enum SocialChatTarget: Identifiable {
    case direct(uid: String, name: String)
    case group(gid: String, name: String)

    var id: String {
        switch self {
        case .direct(let uid, _): return "dm_" + uid
        case .group(let gid, _): return "group_" + gid
        }
    }

    var title: String {
        switch self {
        case .direct(_, let name): return name
        case .group(_, let name): return name
        }
    }
}

struct SocialChatView: View {
    @ObservedObject var social: SocialClient
    let target: SocialChatTarget

    @Environment(\.dismiss) private var dismiss
    @State private var draft = ""
    @State private var toastText: String?
    @State private var toastToken = UUID()
    @FocusState private var inputFocused: Bool

    private struct ChatRow: Identifiable {
        let id: String
        let mine: Bool
        let text: String
        let meta: String
    }

    private var isMuted: Bool {
        switch target {
        case .direct(let uid, _):
            return social.isDMMuted(threadId: social.threadId(for: uid))
        case .group(let gid, _):
            return social.isGroupMuted(gid)
        }
    }

    private var rows: [ChatRow] {
        switch target {
        case .direct(let uid, _):
            let thread = social.threadId(for: uid)
            return social.directMessages(threadId: thread).map { message in
                ChatRow(id: message.id,
                        mine: message.fromUid == social.myUid,
                        text: message.text,
                        meta: DateText.shortTime(message.ts))
            }
        case .group(let gid, _):
            return social.messages(forGroup: gid).map { message in
                let mine = message.fromUid == social.myUid
                let name = mine ? L10n.t("you") : message.fromName
                return ChatRow(id: message.id,
                               mine: mine,
                               text: message.text,
                               meta: name + " \u{00B7} " + DateText.shortTime(message.ts))
            }
        }
    }

    var body: some View {
        ZStack {
            AppBackground()

            VStack(spacing: 0) {
                header
                muteBar
                Divider().overlay(Theme.border)
                messageList
                inputBar
            }

            if let toast = toastText {
                VStack {
                    Spacer()
                    ToastPill(text: toast)
                        .padding(.bottom, 86)
                }
                .transition(.opacity)
                .allowsHitTesting(false)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .appLanguageChanged)) { _ in }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Button {
                dismiss()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(.white)
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(Theme.cardStrong))
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 2) {
                Text(target.title)
                    .font(.system(size: 17, weight: .heavy, design: .rounded))
                    .foregroundColor(.white)
                    .lineLimit(1)
                HStack(spacing: 5) {
                    Circle()
                        .fill(social.connected ? Theme.mint : Theme.orange)
                        .frame(width: 6, height: 6)
                    Text(L10n.t(social.connected ? "social_connected" : "social_connecting"))
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .foregroundColor(Theme.textSecondary)
                }
            }
            Spacer()
        }
        .padding(.horizontal, 14)
        .padding(.top, 10)
        .padding(.bottom, 10)
    }

    private var muteBar: some View {
        HStack(spacing: 10) {
            Image(systemName: isMuted ? "bell.slash.fill" : "bell.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(isMuted ? Theme.orange : Theme.textSecondary)
            Text(L10n.t("social_mute"))
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .foregroundColor(.white)
            Spacer()
            Toggle("", isOn: Binding(
                get: { isMuted },
                set: { newValue in setMuted(newValue) }
            ))
            .labelsHidden()
            .tint(Theme.mint)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(Theme.card)
    }

    private var messageList: some View {
        ScrollViewReader { proxy in
            ScrollView(showsIndicators: false) {
                LazyVStack(spacing: 10) {
                    if rows.isEmpty {
                        Text(L10n.t("chat_empty"))
                            .font(.system(size: 13, weight: .medium, design: .rounded))
                            .foregroundColor(Theme.textSecondary)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: .infinity)
                            .padding(.top, 40)
                    } else {
                        ForEach(rows) { row in
                            bubble(row)
                        }
                    }
                    Color.clear
                        .frame(height: 1)
                        .id("chat-bottom")
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
            }
            .onAppear {
                proxy.scrollTo("chat-bottom", anchor: .bottom)
            }
            .onChange(of: rows.count) { _ in
                withAnimation(.easeOut(duration: 0.2)) {
                    proxy.scrollTo("chat-bottom", anchor: .bottom)
                }
            }
        }
    }

    private func bubble(_ row: ChatRow) -> some View {
        HStack(alignment: .bottom, spacing: 6) {
            if row.mine {
                Spacer(minLength: 46)
            }
            VStack(alignment: row.mine ? .trailing : .leading, spacing: 4) {
                Text(row.text)
                    .font(.system(size: 14, weight: .medium, design: .rounded))
                    .foregroundColor(.white)
                    .multilineTextAlignment(.leading)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 9)
                    .background(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(row.mine ? Theme.limeSoft : Theme.surface2)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .stroke(row.mine ? Theme.mint.opacity(0.22) : Theme.border, lineWidth: 1)
                    )
                Text(row.meta)
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .foregroundColor(Theme.textSecondary)
            }
            if !row.mine {
                Spacer(minLength: 46)
            }
        }
    }

    private var inputBar: some View {
        HStack(spacing: 8) {
            TextField(L10n.t("chat_hint"), text: $draft)
                .focused($inputFocused)
                .font(.system(size: 14, weight: .medium, design: .rounded))
                .foregroundColor(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .fill(Theme.surface2)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .stroke(Theme.border, lineWidth: 1)
                )
                .submitLabel(.send)
                .onSubmit { send() }

            Button {
                send()
            } label: {
                Image(systemName: "arrow.up")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundColor(Color(red: 0.02, green: 0.10, blue: 0.07))
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(Theme.mint))
            }
            .buttonStyle(.plain)
            .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .opacity(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.45 : 1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Theme.surface)
    }

    private func setMuted(_ muted: Bool) {
        switch target {
        case .direct(let uid, _):
            social.setDMMuted(threadId: social.threadId(for: uid), muted: muted)
        case .group(let gid, _):
            social.setGroupMuted(gid: gid, muted: muted)
        }
        showToast(L10n.t(muted ? "social_mute_on" : "social_mute_off"))
    }

    private func send() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        guard social.connected else {
            showToast(L10n.t("social_offline"))
            return
        }
        let ok: Bool
        switch target {
        case .direct(let uid, _):
            ok = social.sendDM(to: uid, rawText: text)
        case .group(let gid, _):
            ok = social.sendGroupMessage(gid: gid, rawText: text)
        }
        if ok {
            draft = ""
        } else {
            showToast(L10n.t("social_offline"))
        }
    }

    private func showToast(_ text: String) {
        let token = UUID()
        toastToken = token
        toastText = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) {
            if toastToken == token {
                withAnimation(.easeOut(duration: 0.2)) {
                    toastText = nil
                }
            }
        }
    }
}
