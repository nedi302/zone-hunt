import SwiftUI
import UIKit
import CoreLocation

private enum HomeTab: Int {
    case home
    case profile
    case settings
}

private enum HomeDestination {
    case create
    case join
}

struct HomeView: View {
    @ObservedObject var client: GameClient
    @ObservedObject var location: LocationService

    @State private var tab: HomeTab = .home
    @State private var languageTick = 0
    @State private var languageTag = AppLanguage.currentTag

    @State private var name = AppPrefs.playerName
    @State private var nameErrorKey: String?

    @State private var totalDistance = PlayerStats.totalDistanceMeters
    @State private var totalCalories = PlayerStats.totalCalories
    @State private var replayCount = ReplayStore.count()

    @State private var showCreate = false
    @State private var showJoin = false
    @State private var showReplays = false
    @State private var pendingDestination: HomeDestination?
    @State private var alert: AppAlert?

    @State private var storedTransferCode = ""
    @State private var storedTransferExpires: Int64 = 0
    @State private var transferInput = ""
    @State private var transferCodeError: String?
    @State private var transferBusy = false
    @State private var transferStatus = ""
    @State private var toastText: String?
    @State private var toastToken = UUID()

    private let donationURL = URL(string: "https://revolut.me/michae50eq")!

    var body: some View {
        ZStack {
            AppBackground()

            VStack(spacing: 0) {
                Group {
                    switch tab {
                    case .home:
                        homePage
                    case .profile:
                        profilePage
                    case .settings:
                        settingsPage
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                bottomNavigation
            }

            if let toast = toastText {
                VStack {
                    Spacer()
                    ToastPill(text: toast)
                        .padding(.bottom, 92)
                }
                .transition(.opacity.combined(with: .move(edge: .bottom)))
                .allowsHitTesting(false)
            }
        }
        .onAppear {
            refreshStats()
            if location.authorized {
                location.request()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .appLanguageChanged)) { _ in
            languageTick += 1
            languageTag = AppLanguage.currentTag
            refreshStats()
            loadStoredTransferCode()
        }
        .onChange(of: location.status) { newStatus in
            if newStatus == .authorizedWhenInUse || newStatus == .authorizedAlways {
                location.request()
                if let destination = pendingDestination {
                    pendingDestination = nil
                    open(destination)
                }
            } else if newStatus == .denied || newStatus == .restricted {
                if let _ = pendingDestination {
                    pendingDestination = nil
                    showPermissionDialog()
                }
            }
        }
        .sheet(isPresented: $showCreate, onDismiss: { refreshStats() }) {
            CreateGameView(client: client, location: location)
        }
        .sheet(isPresented: $showJoin, onDismiss: { refreshStats() }) {
            JoinGameView(client: client, location: location)
        }
        .sheet(isPresented: $showReplays, onDismiss: { refreshStats() }) {
            ReplayListView()
        }
        .appAlert($alert)
    }

    // MARK: - Home page

    private var homePage: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                brandHeader
                donationSection
                heroCard
                    .padding(.top, 18)
                nameCard
                    .padding(.top, 14)
                homeStatsCard
                    .padding(.top, 12)
                featureTiles
                    .padding(.top, 12)
                stepsSection
                    .padding(.top, 24)
                Text(L10n.t("main_footer"))
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .foregroundColor(Theme.textSecondary)
                    .frame(maxWidth: .infinity)
                    .multilineTextAlignment(.center)
                    .padding(.top, 20)
            }
            .padding(.horizontal, 20)
            .padding(.top, 22)
            .padding(.bottom, 28)
        }
    }

    private var brandHeader: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Theme.mint)
                    .frame(width: 46, height: 46)
                Image(systemName: "scope")
                    .font(.system(size: 22, weight: .black))
                    .foregroundColor(Color(red: 0.02, green: 0.10, blue: 0.07))
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(L10n.t("brand"))
                    .font(.system(size: 18, weight: .heavy, design: .rounded))
                    .tracking(1.2)
                    .foregroundColor(.white)
                Text(L10n.t("brand_kicker"))
                    .font(.system(size: 9, weight: .heavy, design: .rounded))
                    .tracking(1.5)
                    .foregroundColor(Theme.textSecondary)
            }
            Spacer()
            HStack(spacing: 7) {
                Circle()
                    .fill(Color.white.opacity(0.75))
                    .frame(width: 6, height: 6)
                Text(L10n.t("main_kicker"))
                    .font(.system(size: 9, weight: .heavy, design: .rounded))
                    .tracking(1.3)
                    .foregroundColor(Theme.textSecondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(Capsule().fill(Theme.cardStrong))
        }
    }

    private var donationSection: some View {
        VStack(spacing: 5) {
            Button {
                openDonation()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "heart.fill")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(Theme.orange)
                    Text(L10n.t("main_donate"))
                        .font(.system(size: 14, weight: .bold, design: .rounded))
                        .foregroundColor(.white)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 13)
                .background(
                    RoundedRectangle(cornerRadius: 15, style: .continuous)
                        .fill(Theme.card)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 15, style: .continuous)
                        .stroke(Theme.border, lineWidth: 1)
                )
            }
            .buttonStyle(.plain)
            Text(L10n.t("main_donate_desc"))
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .foregroundColor(Theme.textSecondary)
                .frame(maxWidth: .infinity)
                .multilineTextAlignment(.center)
        }
        .padding(.top, 14)
    }

    private func openDonation() {
        UIApplication.shared.open(donationURL, options: [:]) { success in
            if !success {
                DispatchQueue.main.async {
                    alert = AppAlert(title: L10n.t("app_name"),
                                     message: L10n.t("main_donate_failed"))
                }
            }
        }
    }

    private var heroCard: some View {
        ZStack(alignment: .topLeading) {
            LinearGradient(colors: [Color(red: 0.05, green: 0.18, blue: 0.14),
                                    Color(red: 0.04, green: 0.09, blue: 0.08)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            RadarGraphic()
                .frame(width: 190, height: 190)
                .scaleEffect(1.35)
                .offset(x: 170, y: 38)
                .opacity(0.85)
            LinearGradient(colors: [Color.black.opacity(0.52), Color.black.opacity(0.05)],
                           startPoint: .leading, endPoint: .trailing)
            VStack(alignment: .leading, spacing: 8) {
                Text(L10n.t("main_hero_kicker"))
                    .font(.system(size: 9, weight: .heavy, design: .rounded))
                    .tracking(1.8)
                    .foregroundColor(Theme.textSecondary)
                Text(L10n.t("main_hero_title"))
                    .font(.system(size: 34, weight: .black, design: .rounded))
                    .foregroundColor(.white)
                    .lineLimit(2)
                    .minimumScaleFactor(0.75)
                    .fixedSize(horizontal: false, vertical: true)
                Text(L10n.t("main_tagline"))
                    .font(.system(size: 12.5, weight: .medium, design: .rounded))
                    .foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 22)
            .padding(.top, 22)
            .padding(.trailing, 100)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 258)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(Theme.border, lineWidth: 1)
        )
    }

    private var nameCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionTitle(text: L10n.t("your_name"))

            TextField(L10n.t("player_name_hint"), text: nameBinding)
                .textInputAutocapitalization(.words)
                .autocorrectionDisabled()
                .submitLabel(.done)
                .font(.system(size: 16, weight: .medium, design: .rounded))
                .foregroundColor(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 13)
                .background(
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .fill(Color.black.opacity(0.22))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .stroke(nameErrorKey == nil ? Theme.border : Theme.red, lineWidth: 1)
                )
                .padding(.top, 10)

            if let key = nameErrorKey {
                Text(L10n.t(key))
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundColor(Theme.red)
                    .padding(.top, 6)
            }

            Button {
                beginWithPermissions(.create)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "plus.circle.fill")
                    Text(L10n.t("main_create"))
                }
            }
            .buttonStyle(PrimaryButtonStyle())
            .padding(.top, 14)

            Button {
                beginWithPermissions(.join)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.right.circle.fill")
                    Text(L10n.t("main_join"))
                }
            }
            .buttonStyle(SecondaryButtonStyle())
            .padding(.top, 10)

            Text(L10n.t("main_footnote"))
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .foregroundColor(Theme.textSecondary)
                .frame(maxWidth: .infinity)
                .multilineTextAlignment(.center)
                .padding(.top, 12)
        }
        .padding(18)
        .cardStyle()
    }

    private var nameBinding: Binding<String> {
        return Binding(get: { name }, set: { value in
            if value.count > 20 {
                name = String(value.prefix(20))
                nameErrorKey = "main_name_too_long"
            } else {
                name = value
                nameErrorKey = nil
            }
        })
    }

    private var homeStatsCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionTitle(text: L10n.t("section_stats"))
            HStack(alignment: .center, spacing: 0) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(PlayerStats.formatKilometers(totalDistance) + " km")
                        .font(.system(size: 28, weight: .black, design: .rounded))
                        .foregroundColor(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.65)
                    Text(L10n.t("main_total_distance"))
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .foregroundColor(Theme.textSecondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Rectangle()
                    .fill(Theme.border)
                    .frame(width: 1, height: 46)
                VStack(alignment: .leading, spacing: 1) {
                    Text("\(totalCalories) kcal")
                        .font(.system(size: 28, weight: .black, design: .rounded))
                        .foregroundColor(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.65)
                    Text(L10n.t("main_calories_burned"))
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .foregroundColor(Theme.textSecondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 16)
            }
            .padding(.top, 12)

            Text(L10n.t("main_stats_note"))
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .foregroundColor(Theme.textSecondary)
                .padding(.top, 10)

            Rectangle()
                .fill(Theme.border)
                .frame(height: 1)
                .padding(.top, 14)

            Button {
                showReplays = true
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "play.rectangle.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(Theme.mint)
                    Text(replayCount == 0
                         ? L10n.t("main_replays")
                         : L10n.t("main_replays_count", replayCount))
                        .font(.system(size: 13, weight: .bold, design: .rounded))
                        .foregroundColor(.white)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(Theme.textSecondary)
                }
                .padding(.horizontal, 12)
                .frame(height: 50)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.white.opacity(0.035))
                )
            }
            .buttonStyle(.plain)
            .padding(.top, 12)
        }
        .padding(18)
        .cardStyle()
    }

    private var featureTiles: some View {
        HStack(spacing: 8) {
            featureTile(icon: "location.fill", title: L10n.t("main_gps"),
                        subtitle: L10n.t("main_realtime_map"))
            featureTile(icon: "dot.radiowaves.left.and.right", title: L10n.t("main_live"),
                        subtitle: L10n.t("main_pings_zone"))
            featureTile(icon: "person.3.fill", title: "2–20",
                        subtitle: L10n.t("main_players"))
        }
    }

    private func featureTile(icon: String, title: String, subtitle: String) -> some View {
        VStack(spacing: 2) {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .semibold))
                .foregroundColor(Theme.textSecondary)
                .padding(.bottom, 7)
            Text(title)
                .font(.system(size: 18, weight: .black, design: .rounded))
                .foregroundColor(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(subtitle)
                .font(.system(size: 10, weight: .medium, design: .rounded))
                .foregroundColor(Theme.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 15)
        .frame(maxWidth: .infinity)
        .cardStyle()
    }

    private var stepsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(text: L10n.t("section_how_it_works"))
            stepRow("1", L10n.t("main_step1_title"), L10n.t("main_step1_text"))
            stepRow("2", L10n.t("main_step2_title"), L10n.t("main_step2_text"))
            stepRow("3", L10n.t("main_step3_title"), L10n.t("main_step3_text"))
        }
    }

    private func stepRow(_ number: String, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(number)
                .font(.system(size: 12, weight: .heavy, design: .rounded))
                .foregroundColor(Theme.mint)
                .frame(width: 24, height: 24)
                .background(Circle().fill(Theme.mint.opacity(0.12)))
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .foregroundColor(.white)
                Text(text)
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle()
    }

    // MARK: - Profile page

    private var profileName: String {
        let clean = AppPrefs.cleanName(name)
        return clean.isEmpty ? AppPrefs.playerName : clean
    }

    private var profilePage: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                KickerText(text: L10n.t("profile_kicker"))
                Text(L10n.t("profile_title"))
                    .font(.system(size: 36, weight: .black, design: .rounded))
                    .foregroundColor(.white)
                    .padding(.top, 6)
                Text(L10n.t("profile_subtitle"))
                    .font(.system(size: 14, weight: .medium, design: .rounded))
                    .foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 8)

                profileIdentityCard
                    .padding(.top, 20)
                profileStatsCard
                    .padding(.top, 12)
                transferCard
                    .padding(.top, 12)
            }
            .padding(.horizontal, 20)
            .padding(.top, 26)
            .padding(.bottom, 28)
        }
    }

    private var profileIdentityCard: some View {
        HStack(spacing: 16) {
            ZStack {
                Circle()
                    .fill(Theme.mint.opacity(0.14))
                    .frame(width: 64, height: 64)
                Text(profileInitial)
                    .font(.system(size: 26, weight: .black, design: .rounded))
                    .foregroundColor(Theme.mint)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(profileName.isEmpty ? L10n.t("profile_no_name") : profileName)
                    .font(.system(size: 20, weight: .bold, design: .rounded))
                    .foregroundColor(.white)
                    .lineLimit(1)
                Text(L10n.t("profile_change_name"))
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundColor(Theme.textSecondary)
            }
            Spacer(minLength: 0)
        }
        .padding(18)
        .cardStyle()
    }

    private var profileInitial: String {
        let clean = profileName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = clean.first else { return "?" }
        return String(first).uppercased(with: Locale.current)
    }

    private var profileStatsCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionTitle(text: L10n.t("section_stats"))
            HStack(alignment: .center, spacing: 0) {
                profileStat(PlayerStats.formatKilometers(totalDistance), L10n.t("profile_distance"))
                Rectangle().fill(Theme.border).frame(width: 1, height: 40)
                profileStat("\(totalCalories)", L10n.t("profile_calories"))
                    .padding(.leading, 12)
                Rectangle().fill(Theme.border).frame(width: 1, height: 40)
                profileStat("\(replayCount)", L10n.t("profile_replays"))
                    .padding(.leading, 12)
            }
            .padding(.top, 12)
            Text(L10n.t("profile_stats_note"))
                .font(.system(size: 10, weight: .medium, design: .rounded))
                .foregroundColor(Theme.textSecondary)
                .padding(.top, 10)
        }
        .padding(18)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(Theme.mint.opacity(0.07))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(Theme.mint.opacity(0.2), lineWidth: 1)
        )
    }

    private func profileStat(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.system(size: 23, weight: .bold, design: .rounded))
                .foregroundColor(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.65)
            Text(label)
                .font(.system(size: 10, weight: .medium, design: .rounded))
                .foregroundColor(Theme.textSecondary)
                .lineLimit(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var transferCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionTitle(text: L10n.t("profile_transfer_title"))
            Text(L10n.t("profile_transfer_desc"))
                .font(.system(size: 13, weight: .medium, design: .rounded))
                .foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)

            Button {
                createTransferCode()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.left.arrow.right")
                    Text(L10n.t("profile_transfer_create"))
                }
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(transferBusy)
            .opacity(transferBusy ? 0.55 : 1)
            .padding(.top, 14)

            if !storedTransferCode.isEmpty {
                transferCodeBox
                    .padding(.top, 12)
            }

            Rectangle()
                .fill(Theme.border)
                .frame(height: 1)
                .padding(.top, 18)

            SectionTitle(text: L10n.t("profile_transfer_receive"))
                .padding(.top, 16)

            TextField(L10n.t("profile_transfer_code_hint"), text: $transferInput)
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()
                .font(.system(size: 16, weight: .semibold, design: .monospaced))
                .tracking(1.2)
                .foregroundColor(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 13)
                .background(
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .fill(Color.black.opacity(0.22))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .stroke(transferCodeError == nil ? Theme.border : Theme.red, lineWidth: 1)
                )
                .padding(.top, 10)
                .onChange(of: transferInput) { value in
                    let allowed = value.uppercased().filter { ch in
                        ch.isLetter || ch.isNumber || ch == "-"
                    }
                    let limited = String(allowed.prefix(24))
                    if limited != value {
                        transferInput = limited
                    }
                    transferCodeError = nil
                }

            if let error = transferCodeError {
                Text(error)
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundColor(Theme.red)
                    .padding(.top, 6)
            }

            Button {
                fetchProfile()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.down.circle.fill")
                    Text(L10n.t("profile_transfer_fetch"))
                }
            }
            .buttonStyle(SecondaryButtonStyle())
            .disabled(transferBusy)
            .opacity(transferBusy ? 0.55 : 1)
            .padding(.top, 10)

            if transferBusy {
                HStack(spacing: 10) {
                    ProgressView()
                        .tint(Theme.mint)
                        .scaleEffect(0.8)
                    Text(transferStatus.isEmpty ? L10n.t("profile_transfer_waiting") : transferStatus)
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                        .foregroundColor(Theme.textSecondary)
                    Spacer(minLength: 0)
                }
                .padding(.top, 12)
            }

            Text(L10n.t("profile_transfer_note"))
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 12)
        }
        .padding(18)
        .cardStyle()
    }

    private var transferCodeBox: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(L10n.t("profile_transfer_code_label").uppercased())
                .font(.system(size: 10, weight: .heavy, design: .rounded))
                .tracking(1.5)
                .foregroundColor(Theme.textSecondary)
            Text(storedTransferCode)
                .font(.system(size: 23, weight: .bold, design: .monospaced))
                .tracking(1.6)
                .foregroundColor(Theme.mint)
                .padding(.top, 8)
                .textSelection(.enabled)
            Text(L10n.t("profile_transfer_expiry", DateText.mediumDateTime(storedTransferExpires)))
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .foregroundColor(Theme.textSecondary)
                .padding(.top, 4)
            Button {
                UIPasteboard.general.string = storedTransferCode
                showToast(L10n.t("profile_transfer_copied"))
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "doc.on.doc")
                    Text(L10n.t("profile_transfer_copy"))
                }
                .font(.system(size: 13, weight: .bold, design: .rounded))
                .foregroundColor(Theme.mint)
            }
            .buttonStyle(.plain)
            .disabled(transferBusy)
            .padding(.top, 8)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.black.opacity(0.24))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Theme.mint.opacity(0.28), lineWidth: 1)
        )
    }

    // MARK: - Settings page

    private var settingsPage: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                KickerText(text: L10n.t("settings_kicker"))
                Text(L10n.t("settings_title"))
                    .font(.system(size: 36, weight: .black, design: .rounded))
                    .foregroundColor(.white)
                    .padding(.top, 6)
                Text(L10n.t("settings_subtitle"))
                    .font(.system(size: 14, weight: .medium, design: .rounded))
                    .foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 8)

                languageCard
                    .padding(.top, 20)
                appearanceCard
                    .padding(.top, 12)
                aboutCard
                    .padding(.top, 12)
            }
            .padding(.horizontal, 20)
            .padding(.top, 26)
            .padding(.bottom, 28)
        }
    }

    private var languageCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionTitle(text: L10n.t("settings_language"))
            Text(L10n.t("settings_language_desc"))
                .font(.system(size: 13, weight: .medium, design: .rounded))
                .foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)

            VStack(spacing: 0) {
                ForEach(Array(AppLanguage.tags.enumerated()), id: \.offset) { index, tag in
                    Button {
                        languageTag = tag
                        AppLanguage.select(tag)
                    } label: {
                        HStack(spacing: 12) {
                            ZStack {
                                Circle()
                                    .stroke(languageTag == tag ? Theme.mint : Theme.textSecondary,
                                            lineWidth: 2)
                                    .frame(width: 20, height: 20)
                                if languageTag == tag {
                                    Circle()
                                        .fill(Theme.mint)
                                        .frame(width: 10, height: 10)
                                }
                            }
                            Text(L10n.t(AppLanguage.labels[index]))
                                .font(.system(size: 16, weight: .medium, design: .rounded))
                                .foregroundColor(.white)
                            Spacer()
                        }
                        .frame(minHeight: 50)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if index < AppLanguage.tags.count - 1 {
                        Rectangle()
                            .fill(Theme.border)
                            .frame(height: 1)
                    }
                }
            }
            .padding(.top, 10)

            Text(L10n.t("settings_language_note"))
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .foregroundColor(Theme.textSecondary)
                .padding(.top, 10)
        }
        .padding(18)
        .cardStyle()
    }

    private var appearanceCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionTitle(text: L10n.t("settings_appearance"))
            HStack(spacing: 14) {
                ZStack {
                    Circle()
                        .fill(Theme.mint.opacity(0.14))
                        .frame(width: 44, height: 44)
                    Image(systemName: "gearshape.fill")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundColor(Theme.mint)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.t("settings_design_active"))
                        .font(.system(size: 15, weight: .bold, design: .rounded))
                        .foregroundColor(.white)
                    Text(L10n.t("settings_design_active_desc"))
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                        .foregroundColor(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(.top, 12)
            Text(L10n.t("settings_appearance_desc"))
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 12)
        }
        .padding(18)
        .cardStyle()
    }

    private var aboutCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionTitle(text: L10n.t("settings_about"))
            Text(L10n.t("settings_version", appVersion))
                .font(.system(size: 15, weight: .bold, design: .rounded))
                .foregroundColor(.white)
                .padding(.top, 8)
            Text(L10n.t("settings_about_desc"))
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 4)
        }
        .padding(18)
        .cardStyle()
    }

    private var appVersion: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.7.5"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "22"
        return "\(version) (\(build))"
    }

    // MARK: - Bottom navigation

    @ViewBuilder
    private var bottomNavigation: some View {
        if #available(iOS 26.0, *) {
            liquidGlassBottomNavigation
        } else {
            classicBottomNavigation
        }
    }

    @available(iOS 26.0, *)
    private var liquidGlassBottomNavigation: some View {
        GlassEffectContainer(spacing: 18) {
            HStack(spacing: 4) {
                navTab(.home, icon: "house.fill", label: L10n.t("nav_home"))
                navTab(.profile, icon: "person.fill", label: L10n.t("nav_profile"))
                navTab(.settings, icon: "gearshape.fill", label: L10n.t("nav_settings"))
            }
            .padding(6)
            .glassEffect(.regular.interactive(), in: Capsule())
        }
        .padding(.horizontal, 18)
        .padding(.top, 8)
        .padding(.bottom, 8)
    }

    /// Standard dark iOS-style tab bar for systems without Liquid Glass.
    private var classicBottomNavigation: some View {
        HStack(spacing: 4) {
            navTab(.home, icon: "house.fill", label: L10n.t("nav_home"))
            navTab(.profile, icon: "person.fill", label: L10n.t("nav_profile"))
            navTab(.settings, icon: "gearshape.fill", label: L10n.t("nav_settings"))
        }
        .padding(6)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(Color(red: 0.035, green: 0.06, blue: 0.055).opacity(0.96))
                .shadow(color: Color.black.opacity(0.45), radius: 16, y: 6)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(Theme.border, lineWidth: 1)
        )
        .padding(.horizontal, 18)
        .padding(.top, 8)
        .padding(.bottom, 8)
        .background(
            LinearGradient(colors: [Theme.background.opacity(0), Theme.background.opacity(0.92)],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea(edges: .bottom)
        )
    }

    private func navTab(_ target: HomeTab, icon: String, label: String) -> some View {
        let selected = tab == target
        return Button {
            selectTab(target)
        } label: {
            VStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .bold))
                Text(label)
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundColor(selected ? Theme.mint : Theme.textSecondary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(selected ? Theme.mint.opacity(0.12) : Color.clear)
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Actions

    private func selectTab(_ target: HomeTab) {
        tab = target
        refreshStats()
        if target == .profile || target == .home {
            loadStoredTransferCode()
        }
        if target == .home {
            refreshStats()
        }
    }

    private func refreshStats() {
        totalDistance = PlayerStats.totalDistanceMeters
        totalCalories = PlayerStats.totalCalories
        replayCount = ReplayStore.count()
    }

    @discardableResult
    private func validateName() -> Bool {
        let clean = AppPrefs.cleanName(name)
        if clean.count < 2 {
            nameErrorKey = "main_name_too_short"
            return false
        }
        if clean.count > 20 {
            nameErrorKey = "main_name_too_long"
            return false
        }
        name = clean
        nameErrorKey = nil
        return true
    }

    private func persistName() {
        let clean = AppPrefs.cleanName(name)
        name = clean
        AppPrefs.setPlayerName(clean)
    }

    private func beginWithPermissions(_ destination: HomeDestination) {
        guard validateName() else { return }
        persistName()
        if !CLLocationManager.locationServicesEnabled() {
            pendingDestination = nil
            alert = AppAlert(title: L10n.t("location_off_title"),
                             message: L10n.t("location_off_message"))
            return
        }
        switch location.status {
        case .authorizedWhenInUse, .authorizedAlways:
            pendingDestination = nil
            open(destination)
        case .denied, .restricted:
            pendingDestination = nil
            showPermissionDialog()
        case .notDetermined:
            pendingDestination = destination
            location.request()
        @unknown default:
            pendingDestination = nil
            showPermissionDialog()
        }
    }

    private func showPermissionDialog() {
        alert = AppAlert(title: L10n.t("permission_title"),
                         message: L10n.t("permission_message"),
                         primaryTitle: L10n.t("permission_settings"),
                         primaryAction: {
                             location.openSettings()
                         },
                         secondaryTitle: L10n.t("cancel"),
                         secondaryAction: {
                             pendingDestination = nil
                         })
    }

    private func open(_ destination: HomeDestination) {
        location.request()
        switch destination {
        case .create:
            showCreate = true
        case .join:
            showJoin = true
        }
    }

    private func loadStoredTransferCode() {
        let code = AppPrefs.transferCode
        let expires = AppPrefs.transferExpiresAt
        if code.isEmpty || expires <= AppTime.wallMs() {
            if !code.isEmpty {
                ProfileTransfer.consume(code)
                AppPrefs.clearTransferCode()
            }
            storedTransferCode = ""
            storedTransferExpires = 0
            return
        }
        storedTransferCode = code
        storedTransferExpires = expires
    }

    private func createTransferCode() {
        guard !transferBusy else { return }
        guard validateName() else {
            tab = .home
            return
        }
        persistName()
        let cleanName = AppPrefs.cleanName(name)
        let previousCode = AppPrefs.transferCode
        transferBusy = true
        transferStatus = L10n.t("profile_transfer_waiting")

        ProfileTransfer.create(name: cleanName,
                               distanceMeters: PlayerStats.totalDistanceMeters,
                               onCreated: { code, expiresAt in
            DispatchQueue.main.async {
                transferBusy = false
                if !previousCode.isEmpty && previousCode != code {
                    ProfileTransfer.consume(previousCode)
                }
                AppPrefs.storeTransferCode(code, expiresAt: expiresAt)
                storedTransferCode = code
                storedTransferExpires = expiresAt
                refreshStats()
                showToast(L10n.t("profile_transfer_created"))
            }
        }, onError: { error in
            DispatchQueue.main.async {
                transferBusy = false
                showTransferError(error)
            }
        })
    }

    private func fetchProfile() {
        guard !transferBusy else { return }
        let code = ProfileTransfer.normalizeCode(transferInput)
        if code.count != 12 {
            transferCodeError = L10n.t("profile_transfer_error_code")
            return
        }
        transferCodeError = nil
        transferInput = code
        transferBusy = true
        transferStatus = L10n.t("profile_transfer_waiting")

        ProfileTransfer.fetch(rawCode: code, onFetched: { profile in
            DispatchQueue.main.async {
                transferBusy = false
                confirmTransfer(code: code, profile: profile)
            }
        }, onError: { error in
            DispatchQueue.main.async {
                transferBusy = false
                showTransferError(error)
            }
        })
    }

    private func confirmTransfer(code: String, profile: ProfileTransfer.Profile) {
        let current = PlayerStats.formatKilometers(PlayerStats.totalDistanceMeters)
        let incoming = PlayerStats.formatKilometers(profile.distanceMeters)
        alert = AppAlert(title: L10n.t("profile_transfer_overwrite_title"),
                         message: L10n.t("profile_transfer_overwrite_message",
                                         profile.name, incoming, current),
                         primaryTitle: L10n.t("profile_transfer_overwrite_confirm"),
                         primaryDestructive: true,
                         primaryAction: {
                             applyProfile(code: code, profile: profile)
                         },
                         secondaryTitle: L10n.t("cancel"))
    }

    private func applyProfile(code: String, profile: ProfileTransfer.Profile) {
        PlayerStats.setTotalDistanceMeters(profile.distanceMeters)
        AppPrefs.setPlayerName(profile.name)
        name = profile.name
        nameErrorKey = nil

        let oldLocal = AppPrefs.transferCode
        if !oldLocal.isEmpty && oldLocal != code {
            ProfileTransfer.consume(oldLocal)
        }
        ProfileTransfer.consume(code)
        AppPrefs.clearTransferCode()
        storedTransferCode = ""
        storedTransferExpires = 0
        transferInput = ""
        transferCodeError = nil

        refreshStats()
        let incoming = PlayerStats.formatKilometers(profile.distanceMeters)
        alert = AppAlert(title: L10n.t("profile_transfer_success_title"),
                         message: L10n.t("profile_transfer_success_message",
                                         profile.name, incoming))
    }

    private func showTransferError(_ error: Int) {
        let messageKey: String
        switch error {
        case ProfileTransfer.errorCode:
            messageKey = "profile_transfer_error_code"
        case ProfileTransfer.errorNotFound:
            messageKey = "profile_transfer_error_not_found"
        case ProfileTransfer.errorExpired:
            messageKey = "profile_transfer_error_expired"
        case ProfileTransfer.errorInvalid:
            messageKey = "profile_transfer_error_invalid"
        case ProfileTransfer.errorNetwork:
            messageKey = "profile_transfer_error_network"
        default:
            messageKey = "profile_transfer_error_network"
        }
        alert = AppAlert(title: L10n.t("profile_transfer_error_title"),
                         message: L10n.t(messageKey))
    }

    private func showToast(_ text: String) {
        let token = UUID()
        toastToken = token
        toastText = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 4.0) {
            if toastToken == token {
                withAnimation(.easeOut(duration: 0.2)) {
                    toastText = nil
                }
            }
        }
    }
}

struct RadarGraphic: View {
    @State private var pulse = false

    var body: some View {
        GeometryReader { geo in
            let size = min(geo.size.width, geo.size.height)
            ZStack {
                ForEach(0..<3) { index in
                    Circle()
                        .stroke(Theme.mint.opacity(0.35 - Double(index) * 0.09), lineWidth: 1)
                        .frame(width: size * (1.0 - CGFloat(index) * 0.28),
                               height: size * (1.0 - CGFloat(index) * 0.28))
                }
                Circle()
                    .fill(Theme.mint.opacity(0.14))
                    .frame(width: size * 0.42, height: size * 0.42)
                Circle()
                    .fill(Theme.mint)
                    .frame(width: size * 0.09, height: size * 0.09)
                    .shadow(color: Theme.mint, radius: 8)
                Circle()
                    .stroke(Theme.mint.opacity(0.25), lineWidth: 1)
                    .frame(width: size * 0.58, height: size * 0.58)
                    .scaleEffect(pulse ? 1.35 : 0.85)
                    .opacity(pulse ? 0 : 0.8)
                Circle()
                    .fill(Theme.orange)
                    .frame(width: size * 0.06, height: size * 0.06)
                    .offset(x: size * 0.30, y: -size * 0.21)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .onAppear {
            withAnimation(.easeOut(duration: 2.2).repeatForever(autoreverses: false)) {
                pulse = true
            }
        }
    }
}
