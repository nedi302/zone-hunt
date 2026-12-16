import SwiftUI
import UIKit

struct HomeView: View {
    @ObservedObject var client: GameClient
    @ObservedObject var location: LocationService
    @State private var showCreate = false
    @State private var showJoin = false
    @State private var donationFailed = false

    private let donationURL = URL(string: "https://revolut.me/michae50eq")!

    var body: some View {
        ZStack {
            AppBackground()
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 20) {
                    header
                    donationButton
                    actionButtons
                    steps
                    footer
                }
                .padding(.horizontal, 20)
                .padding(.top, 18)
                .padding(.bottom, 28)
            }
        }
        .sheet(isPresented: $showCreate) {
            CreateGameView(client: client)
        }
        .sheet(isPresented: $showJoin) {
            JoinGameView(client: client)
        }
        .alert(L10n.t("app_name"), isPresented: Binding(
            get: { client.errorMessage != nil },
            set: { if !$0 { client.errorMessage = nil } }
        )) {
            Button(L10n.t("ok"), role: .cancel) { client.errorMessage = nil }
        } message: {
            Text(client.errorMessage ?? "")
        }
        .alert(L10n.t("app_name"), isPresented: $donationFailed) {
            Button(L10n.t("ok"), role: .cancel) { donationFailed = false }
        } message: {
            Text(L10n.t("main_donate_failed"))
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Circle()
                    .fill(Theme.mint)
                    .frame(width: 8, height: 8)
                    .shadow(color: Theme.mint.opacity(0.8), radius: 6)
                KickerText(text: L10n.t("main_hero_kicker"))
                Spacer()
                locationBadge
            }
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(L10n.t("main_hero_title"))
                        .font(.system(size: 40, weight: .black, design: .rounded))
                        .foregroundColor(.white)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(L10n.t("main_tagline"))
                        .font(.system(size: 15, weight: .medium, design: .rounded))
                        .foregroundColor(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                RadarGraphic()
                    .frame(width: 104, height: 104)
                    .padding(.top, 4)
            }
        }
    }

    private var locationBadge: some View {
        Group {
            if location.denied {
                Button {
                    location.openSettings()
                } label: {
                    Label(L10n.t("game_gps_no_access"), systemImage: "location.slash.fill")
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .foregroundColor(Theme.orange)
                }
            } else {
                HStack(spacing: 4) {
                    Image(systemName: location.location == nil ? "location" : "location.fill")
                    Text(location.location == nil ? L10n.t("game_gps_searching") : L10n.t("game_live"))
                }
                .font(.system(size: 10, weight: .bold, design: .rounded))
                .foregroundColor(location.location == nil ? Theme.textSecondary : Theme.mint)
                .lineLimit(1)
            }
        }
    }

    private var donationButton: some View {
        Button {
            UIApplication.shared.open(donationURL, options: [:]) { success in
                if !success { donationFailed = true }
            }
        } label: {
            HStack(spacing: 14) {
                ZStack {
                    Circle()
                        .fill(
                            LinearGradient(colors: [Color(red: 1.0, green: 0.45, blue: 0.55),
                                                    Color(red: 1.0, green: 0.30, blue: 0.42)],
                                           startPoint: .topLeading, endPoint: .bottomTrailing)
                        )
                        .frame(width: 42, height: 42)
                    Image(systemName: "heart.fill")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundColor(.white)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.t("main_donate"))
                        .font(.system(size: 15, weight: .bold, design: .rounded))
                        .foregroundColor(.white)
                    Text(L10n.t("main_donate_desc"))
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                        .foregroundColor(Theme.textSecondary)
                }
                Spacer()
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(Theme.textSecondary)
            }
            .padding(14)
            .cardStyle()
        }
        .buttonStyle(.plain)
    }

    private var actionButtons: some View {
        VStack(spacing: 12) {
            actionCard(icon: "scope",
                       color: Theme.mint,
                       title: L10n.t("main_create"),
                       subtitle: L10n.t("create_footnote")) {
                showCreate = true
            }
            actionCard(icon: "number",
                       color: Theme.orange,
                       title: L10n.t("main_join"),
                       subtitle: L10n.t("join_footnote")) {
                showJoin = true
            }
        }
    }

    private func actionCard(icon: String, color: Color, title: String, subtitle: String,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(color.opacity(0.14))
                        .frame(width: 48, height: 48)
                    Image(systemName: icon)
                        .font(.system(size: 22, weight: .bold))
                        .foregroundColor(color)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.system(size: 18, weight: .bold, design: .rounded))
                        .foregroundColor(.white)
                    Text(subtitle)
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                        .foregroundColor(Theme.textSecondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(Theme.textSecondary)
            }
            .padding(16)
            .cardStyle(strong: true)
        }
        .buttonStyle(.plain)
    }

    private var steps: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionTitle(text: L10n.t("section_how_it_works"))
            step(number: "1", title: L10n.t("main_step1_title"), text: L10n.t("main_step1_text"))
            step(number: "2", title: L10n.t("main_step2_title"), text: L10n.t("main_step2_text"))
            step(number: "3", title: L10n.t("main_step3_title"), text: L10n.t("main_step3_text"))
        }
        .padding(16)
        .cardStyle()
    }

    private func step(number: String, title: String, text: String) -> some View {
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
    }

    private var footer: some View {
        VStack(spacing: 6) {
            Text(L10n.t("main_footnote"))
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .foregroundColor(Theme.textSecondary)
            Text("Zone Hunt \(versionString)")
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .foregroundColor(Color.white.opacity(0.35))
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 6)
    }

    private var versionString: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.7.5"
        return "v\(version)"
    }
}

struct RadarGraphic: View {
    @State private var pulse = false

    var body: some View {
        ZStack {
            ForEach(0..<3) { index in
                Circle()
                    .stroke(Theme.mint.opacity(0.35 - Double(index) * 0.09), lineWidth: 1)
                    .frame(width: CGFloat(104 - index * 30), height: CGFloat(104 - index * 30))
            }
            Circle()
                .fill(Theme.mint.opacity(0.14))
                .frame(width: 44, height: 44)
            Circle()
                .fill(Theme.mint)
                .frame(width: 9, height: 9)
                .shadow(color: Theme.mint, radius: 8)
            Circle()
                .stroke(Theme.mint.opacity(0.25), lineWidth: 1)
                .frame(width: 60, height: 60)
                .scaleEffect(pulse ? 1.35 : 0.85)
                .opacity(pulse ? 0 : 0.8)
            Circle()
                .fill(Theme.orange)
                .frame(width: 6, height: 6)
                .offset(x: 32, y: -22)
        }
        .onAppear {
            withAnimation(.easeOut(duration: 2.2).repeatForever(autoreverses: false)) {
                pulse = true
            }
        }
    }
}
