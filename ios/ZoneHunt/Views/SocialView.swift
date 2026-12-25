import SwiftUI
import Combine
import CoreLocation
import MapKit
import UIKit

private enum SocialTab: CaseIterable {
    case friends
    case groups
    case events

    var titleKey: String {
        switch self {
        case .friends: return "social_tab_friends"
        case .groups: return "social_tab_groups"
        case .events: return "social_tab_events"
        }
    }
}

struct SocialView: View {
    @ObservedObject var social: SocialClient
    @Environment(\.dismiss) private var dismiss

    @State private var tab: SocialTab = .friends
    @State private var toastText: String?
    @State private var toastToken = UUID()
    @State private var alert: AppAlert?

    @State private var lookupCode = ""
    @State private var groupName = ""
    @State private var selectedFriendUids = Set<String>()

    @State private var chatTarget: SocialChatTarget?
    @State private var showEventEditor = false
    @State private var eventEditorGroupId: String?
    @State private var defaultEventGroupId: String?
    @State private var memberPickerGroup: SocialGroup?

    @State private var clockTick = 0
    private let timer = Timer.publish(every: 1.0, on: .main, in: .common).autoconnect()

    var body: some View {
        ZStack {
            AppBackground()

            VStack(spacing: 0) {
                topBar
                tabPicker
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 16) {
                        switch tab {
                        case .friends:
                            friendsPage
                        case .groups:
                            groupsPage
                        case .events:
                            eventsPage
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 14)
                    .padding(.bottom, 30)
                }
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
        }
        .sheet(item: $chatTarget) { target in
            SocialChatView(social: social, target: target)
        }
        .sheet(isPresented: $showEventEditor) {
            EventEditView(social: social,
                          initialGroupId: eventEditorGroupId,
                          onCreated: { showToast(L10n.t("social_event_created")) })
        }
        .sheet(item: $memberPickerGroup) { group in
            MemberPickerSheet(social: social, group: group)
        }
        .appAlert($alert)
        .onReceive(timer) { _ in
            clockTick &+= 1
        }
    }

    // MARK: - Chrome

    private var topBar: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.t("social_title"))
                    .font(.system(size: 22, weight: .black, design: .rounded))
                    .foregroundColor(.white)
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
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(.white)
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(Theme.cardStrong))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 8)
    }

    private var tabPicker: some View {
        HStack(spacing: 4) {
            tabButton(.friends)
            tabButton(.groups)
            tabButton(.events)
        }
        .padding(4)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Theme.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(Theme.border, lineWidth: 1)
        )
        .padding(.horizontal, 16)
        .padding(.bottom, 4)
    }

    private func tabButton(_ item: SocialTab) -> some View {
        Button {
            tab = item
        } label: {
            Text(L10n.t(item.titleKey))
                .font(.system(size: 12, weight: .bold, design: .rounded))
                .foregroundColor(tab == item ? Color(red: 0.02, green: 0.10, blue: 0.07) : Theme.textSecondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 9)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(tab == item ? Theme.mint : Color.clear)
                )
        }
        .buttonStyle(.plain)
    }

    private func sectionCard<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12, content: content)
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardStyle()
    }

    private func actionButton(_ title: String, icon: String? = nil, tint: Color = Theme.mint,
                              filled: Bool = false, expand: Bool = false,
                              action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let icon = icon {
                    Image(systemName: icon)
                        .font(.system(size: 11, weight: .bold))
                }
                Text(title)
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .foregroundColor(filled ? Color(red: 0.02, green: 0.10, blue: 0.07) : tint)
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .frame(maxWidth: expand ? CGFloat.infinity : nil)
            .background(
                Capsule(style: .continuous)
                    .fill(filled ? tint : tint.opacity(0.14))
            )
            .overlay(
                Capsule(style: .continuous)
                    .stroke(tint.opacity(filled ? 0.0 : 0.28), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    private func subCard<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8, content: content)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Theme.surface2)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(Theme.border, lineWidth: 1)
            )
    }

    private func avatar(_ name: String, color: Color = Theme.mint) -> some View {
        Text(socialInitials(name))
            .font(.system(size: 12, weight: .heavy, design: .rounded))
            .foregroundColor(color)
            .frame(width: 34, height: 34)
            .background(Circle().fill(color.opacity(0.14)))
            .overlay(Circle().stroke(color.opacity(0.28), lineWidth: 1))
    }

    private func textFieldBackground() -> some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(Theme.surface2)
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Theme.border, lineWidth: 1)
            )
    }

    // MARK: - Friends page

    @ViewBuilder
    private var friendsPage: some View {
        myCodeSection
        addFriendSection
        requestsSection
        friendsSection
    }

    private var myCodeSection: some View {
        let code = social.friendCode
        let expires = social.friendCodeExpiresAt
        let buttonKey = social.codeExpired || !code.isEmpty ? "social_code_regenerate" : "social_code_create"
        return sectionCard {
            SectionTitle(text: L10n.t("social_my_code"))
            if !code.isEmpty {
                Text(code)
                    .font(.system(size: 30, weight: .black, design: .monospaced))
                    .tracking(3)
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(Theme.surface2)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .stroke(Theme.mint.opacity(0.3), lineWidth: 1)
                    )
                Text(L10n.t("social_code_expires_in", codeCountdown(expires)))
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundColor(Theme.mint)
                    .frame(maxWidth: .infinity)
            } else {
                Text(L10n.t(social.codeExpired ? "social_code_expired" : "social_code_expired_or_none"))
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundColor(social.codeExpired ? Theme.orange : Theme.textSecondary)
            }
            actionButton(L10n.t(buttonKey), icon: "arrow.clockwise", filled: true, expand: true) {
                _ = social.createFriendCode(force: true)
                showToast(L10n.t("social_code_created"))
            }
            Text(L10n.t("social_code_note"))
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var addFriendSection: some View {
        sectionCard {
            SectionTitle(text: L10n.t("social_add_friend"))
            TextField(L10n.t("social_code_hint"), text: $lookupCode)
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()
                .font(.system(size: 16, weight: .semibold, design: .monospaced))
                .foregroundColor(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 11)
                .background(textFieldBackground())
                .onChange(of: lookupCode) { value in
                    let normalized = String(SocialClient.normalizeCode(value).prefix(8))
                    if normalized != value {
                        lookupCode = normalized
                    }
                }
            actionButton(L10n.t("social_add_friend_action"), icon: "person.badge.plus", filled: true, expand: true) {
                sendFriendRequest()
            }
        }
    }

    private var requestsSection: some View {
        sectionCard {
            SectionTitle(text: L10n.t("social_requests"))
            if social.requests.isEmpty {
                Text(L10n.t("social_no_requests"))
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundColor(Theme.textSecondary)
            } else {
                ForEach(social.requests) { request in
                    subCard {
                        HStack(spacing: 10) {
                            avatar(request.name, color: Theme.orange)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(request.name)
                                    .font(.system(size: 14, weight: .bold, design: .rounded))
                                    .foregroundColor(.white)
                                Text(DateText.mediumDateTime(request.ts))
                                    .font(.system(size: 10, weight: .medium, design: .rounded))
                                    .foregroundColor(Theme.textSecondary)
                            }
                            Spacer(minLength: 0)
                        }
                        HStack(spacing: 8) {
                            actionButton(L10n.t("social_accept"), icon: "checkmark", filled: true, expand: true) {
                                social.acceptRequest(request)
                            }
                            actionButton(L10n.t("social_decline"), icon: "xmark", tint: Theme.textSecondary, expand: true) {
                                social.declineRequest(request)
                            }
                        }
                    }
                }
            }
        }
    }

    private var friendsSection: some View {
        sectionCard {
            SectionTitle(text: L10n.t("social_friends"))
            if social.friends.isEmpty {
                Text(L10n.t("social_no_friends"))
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(social.friends) { friend in
                    subCard {
                        HStack(spacing: 10) {
                            avatar(friend.name)
                            Text(friend.name)
                                .font(.system(size: 14, weight: .bold, design: .rounded))
                                .foregroundColor(.white)
                                .lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        HStack(spacing: 8) {
                            actionButton(L10n.t("chat_title"), icon: "bubble.left.fill", expand: true) {
                                chatTarget = .direct(uid: friend.uid, name: friend.name)
                            }
                            actionButton(L10n.t("social_remove"), icon: "person.fill.xmark", tint: Theme.red, expand: true) {
                                confirmRemoveFriend(friend)
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Groups page

    @ViewBuilder
    private var groupsPage: some View {
        createGroupSection
        myGroupsSection
    }

    private var createGroupSection: some View {
        sectionCard {
            SectionTitle(text: L10n.t("social_create_group"))
            TextField(L10n.t("social_group_name_hint"), text: $groupName)
                .textInputAutocapitalization(.sentences)
                .autocorrectionDisabled()
                .font(.system(size: 15, weight: .medium, design: .rounded))
                .foregroundColor(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 11)
                .background(textFieldBackground())
                .onChange(of: groupName) { value in
                    if value.count > 40 {
                        groupName = String(value.prefix(40))
                    }
                }
            if social.friends.isEmpty {
                Text(L10n.t("social_no_friends_hint"))
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(L10n.t("social_pick_friends"))
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundColor(Theme.textSecondary)
                ForEach(social.friends) { friend in
                    Button {
                        toggleFriendSelection(friend.uid)
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: selectedFriendUids.contains(friend.uid)
                                  ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundColor(selectedFriendUids.contains(friend.uid)
                                                 ? Theme.mint : Theme.textSecondary)
                            Text(friend.name)
                                .font(.system(size: 14, weight: .semibold, design: .rounded))
                                .foregroundColor(.white)
                                .lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 9)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(Theme.surface2)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .stroke(selectedFriendUids.contains(friend.uid)
                                        ? Theme.mint.opacity(0.45) : Theme.border,
                                        lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            actionButton(L10n.t("social_create_group_action"), icon: "person.3.fill", filled: true, expand: true) {
                createGroup()
            }
        }
    }

    private var myGroupsSection: some View {
        sectionCard {
            SectionTitle(text: L10n.t("social_my_groups"))
            if social.groups.isEmpty {
                Text(L10n.t("social_no_groups"))
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundColor(Theme.textSecondary)
            } else {
                ForEach(social.groups) { group in
                    groupCard(group)
                }
            }
        }
    }

    private func groupCard(_ group: SocialGroup) -> some View {
        let isOwner = group.ownerUid == social.myUid
        return subCard {
            Text(group.name)
                .font(.system(size: 16, weight: .heavy, design: .rounded))
                .foregroundColor(.white)
            Text(L10n.t("social_group_members", group.members.count, memberNames(group)))
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                actionButton(L10n.t("social_group_chat"), icon: "bubble.left.and.bubble.right.fill", expand: true) {
                    chatTarget = .group(gid: group.gid, name: group.name)
                }
                actionButton(L10n.t("social_tab_events"), icon: "calendar", expand: true) {
                    defaultEventGroupId = group.gid
                    tab = .events
                }
            }
            HStack(spacing: 8) {
                actionButton(L10n.t("social_add_member"), icon: "person.badge.plus", expand: true) {
                    addMemberTapped(group)
                }
                actionButton(L10n.t(isOwner ? "social_delete_group" : "social_leave_group"),
                             icon: isOwner ? "trash" : "rectangle.portrait.and.arrow.right",
                             tint: Theme.red, expand: true) {
                    confirmLeaveOrDeleteGroup(group)
                }
            }
        }
    }

    // MARK: - Events page

    @ViewBuilder
    private var eventsPage: some View {
        Text(L10n.t("social_events_note"))
            .font(.system(size: 11, weight: .medium, design: .rounded))
            .foregroundColor(Theme.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
        sectionCard {
            SectionTitle(text: L10n.t("social_events_title"))
            actionButton(L10n.t("social_event_new"), icon: "plus", filled: true, expand: true) {
                openEventEditor()
            }
        }
        if social.events.isEmpty {
            sectionCard {
                Text(L10n.t("social_no_events"))
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundColor(Theme.textSecondary)
            }
        } else {
            ForEach(social.events) { event in
                eventCard(event)
            }
        }
    }

    @ViewBuilder
    private func eventCard(_ event: SocialEvent) -> some View {
        let now = AppTime.wallMs()
        let status = eventStatus(event, now: now)
        let rsvps = social.rsvps(for: event)
        let attendingNames = rsvps.filter { $0.attending }.map { displayName($0.uid, $0.name) }.joined(separator: ", ")
        let declinedNames = rsvps.filter { !$0.attending }.map { displayName($0.uid, $0.name) }.joined(separator: ", ")
        let myAttending = social.myRsvp(for: event)?.attending

        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(event.title)
                        .font(.system(size: 16, weight: .heavy, design: .rounded))
                        .foregroundColor(.white)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(social.groupName(event.gid))
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundColor(Theme.mint)
                }
                Spacer(minLength: 0)
                Text(status.0)
                    .font(.system(size: 9, weight: .bold, design: .rounded))
                    .foregroundColor(status.1)
                    .multilineTextAlignment(.trailing)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(status.1.opacity(0.14)))
            }
            VStack(alignment: .leading, spacing: 5) {
                eventMeta(icon: "calendar", text: DateText.mediumDateTime(event.startsAt))
                eventMeta(icon: "mappin.and.ellipse", text: L10n.t("social_event_coords", coordText(event.lat), coordText(event.lng)))
                eventMeta(icon: "circle.dashed", text: L10n.t("social_event_radius_value", event.radiusMeters))
            }
            Button {
                openEventInMaps(event)
            } label: {
                EventPreviewMapView(coordinate: CLLocationCoordinate2D(latitude: event.lat,
                                                                        longitude: event.lng),
                                    radiusMeters: CLLocationDistance(event.radiusMeters),
                                    title: event.title)
                    .frame(maxWidth: .infinity)
                    .frame(height: 160)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(Theme.border, lineWidth: 1)
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(L10n.t("social_event_map_desc", event.title)))
            Text(L10n.t("social_event_map_hint"))
                .font(.system(size: 10, weight: .medium, design: .rounded))
                .foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Divider().overlay(Theme.border)
            Text(L10n.t("social_event_rsvp"))
                .font(.system(size: 10, weight: .heavy, design: .rounded))
                .tracking(1.2)
                .foregroundColor(Theme.textSecondary)
            HStack(spacing: 8) {
                actionButton(L10n.t("social_rsvp_going"), icon: "checkmark.circle.fill",
                             tint: Theme.mint, filled: myAttending == true, expand: true) {
                    rsvpTapped(event, attending: true)
                }
                actionButton(L10n.t("social_rsvp_declined"), icon: "xmark.circle.fill",
                             tint: Theme.orange, filled: myAttending == false, expand: true) {
                    rsvpTapped(event, attending: false)
                }
            }
            Text(L10n.t("social_event_attending",
                        attendingNames.isEmpty ? L10n.t("social_event_none") : attendingNames))
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .foregroundColor(Theme.mint)
                .fixedSize(horizontal: false, vertical: true)
            Text(L10n.t("social_event_declined",
                        declinedNames.isEmpty ? L10n.t("social_event_none") : declinedNames))
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            if event.createdBy == social.myUid {
                actionButton(L10n.t("social_event_delete"), icon: "trash", tint: Theme.red, expand: true) {
                    confirmDeleteEvent(event)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle()
    }

    private func eventMeta(icon: String, text: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .semibold))
                .foregroundColor(Theme.textSecondary)
                .frame(width: 14)
            Text(text)
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Actions

    private func sendFriendRequest() {
        let normalized = SocialClient.normalizeCode(lookupCode)
        lookupCode = normalized
        if normalized.count != 8 {
            showToast(L10n.t("social_code_invalid"))
            return
        }
        if !social.connected {
            showToast(L10n.t("social_offline"))
            return
        }
        social.lookupAndRequest(rawCode: normalized) { result, name in
            switch result {
            case SocialClient.lookupOK:
                showToast(L10n.t("social_request_sent", name ?? "Player"))
                lookupCode = ""
            case SocialClient.lookupInvalid:
                showToast(L10n.t("social_code_invalid"))
            case SocialClient.lookupExpired:
                showToast(L10n.t("social_code_lookup_expired"))
            case SocialClient.lookupSelf:
                showToast(L10n.t("social_code_self"))
            case SocialClient.lookupNetwork:
                showToast(L10n.t("social_offline"))
            default:
                showToast(L10n.t("social_code_not_found"))
            }
        }
    }

    private func toggleFriendSelection(_ uid: String) {
        if selectedFriendUids.contains(uid) {
            selectedFriendUids.remove(uid)
        } else {
            selectedFriendUids.insert(uid)
        }
    }

    private func createGroup() {
        let clean = groupName.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.isEmpty {
            showToast(L10n.t("social_group_name_required"))
            return
        }
        let selected = social.friends.filter { selectedFriendUids.contains($0.uid) }
        if social.createGroup(name: clean, selectedFriends: selected) != nil {
            groupName = ""
            selectedFriendUids.removeAll()
        } else {
            showToast(L10n.t("social_group_name_required"))
        }
    }

    private func memberNames(_ group: SocialGroup) -> String {
        return group.members.map { member in
            member.uid == social.myUid ? L10n.t("you") : member.name
        }.joined(separator: ", ")
    }

    private func addMemberTapped(_ group: SocialGroup) {
        let hasEligible = social.friends.contains { friend in
            !group.members.contains { $0.uid == friend.uid }
        }
        if !hasEligible {
            showToast(L10n.t("social_no_more_friends"))
            return
        }
        memberPickerGroup = group
    }

    private func confirmLeaveOrDeleteGroup(_ group: SocialGroup) {
        let isOwner = group.ownerUid == social.myUid
        if isOwner {
            alert = AppAlert(title: L10n.t("social_delete_group"),
                             message: L10n.t("social_delete_group_message", group.name),
                             primaryTitle: L10n.t("social_delete_group"),
                             primaryDestructive: true,
                             primaryAction: { social.deleteGroup(group) },
                             secondaryTitle: L10n.t("cancel"))
        } else {
            alert = AppAlert(title: L10n.t("social_leave_group"),
                             message: L10n.t("social_leave_group_message", group.name),
                             primaryTitle: L10n.t("social_leave_group"),
                             primaryDestructive: true,
                             primaryAction: { social.leaveGroup(group) },
                             secondaryTitle: L10n.t("cancel"))
        }
    }

    private func confirmRemoveFriend(_ friend: SocialFriend) {
        alert = AppAlert(title: L10n.t("social_remove_friend_title"),
                         message: L10n.t("social_remove_friend_message", friend.name),
                         primaryTitle: L10n.t("social_remove"),
                         primaryDestructive: true,
                         primaryAction: { social.removeFriend(friend) },
                         secondaryTitle: L10n.t("cancel"))
    }

    private func openEventEditor() {
        guard !social.groups.isEmpty else {
            showToast(L10n.t("social_no_groups"))
            return
        }
        let preferred = defaultEventGroupId.flatMap { social.group(withGid: $0) } ?? social.groups.first
        eventEditorGroupId = preferred?.gid
        showEventEditor = true
    }

    private func rsvpTapped(_ event: SocialEvent, attending: Bool) {
        guard social.connected else {
            showToast(L10n.t("social_offline"))
            return
        }
        social.setRsvp(for: event, attending: attending)
    }

    private func confirmDeleteEvent(_ event: SocialEvent) {
        alert = AppAlert(title: L10n.t("social_event_delete"),
                         message: L10n.t("social_event_delete_message", event.title),
                         primaryTitle: L10n.t("social_event_delete"),
                         primaryDestructive: true,
                         primaryAction: { social.deleteEvent(event) },
                         secondaryTitle: L10n.t("cancel"))
    }

    // MARK: - Text helpers

    private func codeCountdown(_ expiresAt: Int64) -> String {
        let remaining = max(Int64(0), expiresAt - AppTime.wallMs())
        let total = Int(remaining / 1000)
        return String(format: "%02d:%02d", total / 60, total % 60)
    }

    private func displayName(_ uid: String, _ name: String) -> String {
        return uid == social.myUid ? L10n.t("you") : name
    }

    private func coordText(_ value: Double) -> String {
        return String(format: "%.4f", locale: Locale(identifier: "en_US_POSIX"), value)
    }

    private func openEventInMaps(_ event: SocialEvent) {
        var components = URLComponents(string: "https://maps.apple.com/")
        components?.queryItems = [
            URLQueryItem(name: "ll", value: "\(event.lat),\(event.lng)"),
            URLQueryItem(name: "q", value: event.title)
        ]
        if let url = components?.url {
            UIApplication.shared.open(url, options: [:], completionHandler: nil)
        }
    }

    private func eventStatus(_ event: SocialEvent, now: Int64) -> (String, Color) {
        let windowStart = event.startsAt - 30 * 60 * 1000
        let deleteAt = event.startsAt + 15 * 60 * 1000
        if now > deleteAt {
            return (L10n.t("social_event_ended"), Theme.textSecondary)
        }
        if now >= event.startsAt {
            return (L10n.t("social_event_running"), Theme.orange)
        }
        if now >= windowStart {
            return (L10n.t("social_event_window_open"), Theme.mint)
        }
        return (L10n.t("social_event_opens_at", DateText.mediumDateTime(windowStart)), Theme.textSecondary)
    }

    private func showToast(_ text: String) {
        let token = UUID()
        toastToken = token
        toastText = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.5) {
            if toastToken == token {
                withAnimation(.easeOut(duration: 0.2)) {
                    toastText = nil
                }
            }
        }
    }
}

// MARK: - Member picker

private struct MemberPickerSheet: View {
    @ObservedObject var social: SocialClient
    let group: SocialGroup
    @Environment(\.dismiss) private var dismiss

    private var eligible: [SocialFriend] {
        return social.friends.filter { friend in
            !group.members.contains { $0.uid == friend.uid }
        }
    }

    var body: some View {
        ZStack {
            AppBackground()
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text(L10n.t("social_add_member"))
                        .font(.system(size: 20, weight: .heavy, design: .rounded))
                        .foregroundColor(.white)
                    Spacer()
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundColor(.white)
                            .frame(width: 34, height: 34)
                            .background(Circle().fill(Theme.cardStrong))
                    }
                    .buttonStyle(.plain)
                }
                Text(group.name)
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundColor(Theme.mint)
                if eligible.isEmpty {
                    Text(L10n.t("social_no_more_friends"))
                        .font(.system(size: 13, weight: .medium, design: .rounded))
                        .foregroundColor(Theme.textSecondary)
                    Spacer()
                } else {
                    ScrollView(showsIndicators: false) {
                        VStack(spacing: 8) {
                            ForEach(eligible) { friend in
                                Button {
                                    social.addGroupMember(group, friend: friend)
                                    dismiss()
                                } label: {
                                    HStack(spacing: 10) {
                                        Text(socialInitials(friend.name))
                                            .font(.system(size: 12, weight: .heavy, design: .rounded))
                                            .foregroundColor(Theme.mint)
                                            .frame(width: 34, height: 34)
                                            .background(Circle().fill(Theme.mint.opacity(0.14)))
                                        Text(friend.name)
                                            .font(.system(size: 14, weight: .semibold, design: .rounded))
                                            .foregroundColor(.white)
                                        Spacer()
                                        Image(systemName: "plus.circle.fill")
                                            .font(.system(size: 18, weight: .semibold))
                                            .foregroundColor(Theme.mint)
                                    }
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 10)
                                    .background(
                                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                                            .fill(Theme.card)
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                                            .stroke(Theme.border, lineWidth: 1)
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
            .padding(20)
        }
        .presentationDetents([.medium, .large])
    }
}

private func socialInitials(_ name: String) -> String {
    let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
    if clean.isEmpty { return "?" }
    let parts = clean.split(separator: " ")
    if parts.count == 1 {
        return String(parts[0].prefix(2)).uppercased()
    }
    let first = parts[0].prefix(1)
    let last = parts[parts.count - 1].prefix(1)
    return (String(first) + String(last)).uppercased()
}

// MARK: - Event map preview

private struct EventPreviewMapView: UIViewRepresentable {
    let coordinate: CLLocationCoordinate2D
    let radiusMeters: CLLocationDistance
    let title: String

    func makeCoordinator() -> Coordinator {
        return Coordinator()
    }

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView(frame: .zero)
        map.delegate = context.coordinator
        map.isUserInteractionEnabled = false
        map.isAccessibilityElement = false
        map.accessibilityElementsHidden = true
        map.overrideUserInterfaceStyle = .dark
        map.pointOfInterestFilter = .excludingAll
        map.showsCompass = false
        map.showsScale = false
        map.showsTraffic = false
        map.isRotateEnabled = false
        map.isPitchEnabled = false
        context.coordinator.apply(map, coordinate: coordinate,
                                  radiusMeters: radiusMeters, title: title)
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        context.coordinator.apply(map, coordinate: coordinate,
                                  radiusMeters: radiusMeters, title: title)
    }

    final class Coordinator: NSObject, MKMapViewDelegate {
        private var signature: String = ""
        private var circle: MKCircle?
        private var pin: MKPointAnnotation?

        func apply(_ map: MKMapView, coordinate: CLLocationCoordinate2D,
                   radiusMeters: CLLocationDistance, title: String) {
            let radius = max(30.0, radiusMeters)
            let nextSignature = "\(coordinate.latitude),\(coordinate.longitude),\(radius),\(title)"
            if nextSignature == signature { return }
            signature = nextSignature

            if let oldCircle = circle {
                map.removeOverlay(oldCircle)
            }
            if let oldPin = pin {
                map.removeAnnotation(oldPin)
            }
            let overlay = MKCircle(center: coordinate, radius: radius)
            map.addOverlay(overlay, level: .aboveRoads)
            circle = overlay

            let annotation = MKPointAnnotation()
            annotation.coordinate = coordinate
            annotation.title = title
            map.addAnnotation(annotation)
            pin = annotation

            let span = max(220.0, radius * 2.8)
            let region = MKCoordinateRegion(center: coordinate,
                                            latitudinalMeters: span,
                                            longitudinalMeters: span)
            map.setRegion(region, animated: false)
        }

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            guard let circle = overlay as? MKCircle else {
                return MKOverlayRenderer(overlay: overlay)
            }
            let renderer = MKCircleRenderer(circle: circle)
            renderer.fillColor = UIColor(red: 0.463, green: 0.902, blue: 0.765, alpha: 0.16)
            renderer.strokeColor = UIColor(red: 0.463, green: 0.902, blue: 0.765, alpha: 0.9)
            renderer.lineWidth = 1.5
            return renderer
        }

        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            guard annotation is MKPointAnnotation else { return nil }
            let identifier = "eventPreviewPin"
            let view = (mapView.dequeueReusableAnnotationView(withIdentifier: identifier)
                        as? MKMarkerAnnotationView)
                ?? MKMarkerAnnotationView(annotation: annotation, reuseIdentifier: identifier)
            view.annotation = annotation
            view.markerTintColor = UIColor(red: 0.463, green: 0.902, blue: 0.765, alpha: 1.0)
            view.glyphTintColor = UIColor(red: 0.02, green: 0.10, blue: 0.07, alpha: 1.0)
            view.canShowCallout = false
            return view
        }
    }
}
