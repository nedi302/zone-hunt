import SwiftUI
import UIKit

@main
struct ZoneHuntApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var client = GameClient()
    @StateObject private var location = LocationService()
    @StateObject private var social = SocialClient()

    var body: some Scene {
        WindowGroup {
            RootView(client: client, location: location, social: social)
                .preferredColorScheme(.dark)
        }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        AppNotifications.shared.configure()
        AppNotifications.shared.registerBackgroundTasks()
        return true
    }
}

struct RootView: View {
    @ObservedObject var client: GameClient
    @ObservedObject var location: LocationService
    @ObservedObject var social: SocialClient
    @Environment(\.scenePhase) private var scenePhase
    @State private var wired = false

    var body: some View {
        Group {
            switch client.phase {
            case .home:
                HomeView(client: client, location: location, social: social)
            case .lobby:
                LobbyView(client: client, location: location)
            case .game:
                GameView(client: client, location: location)
            }
        }
        .onAppear {
            guard !wired else { return }
            wired = true
            AppNotifications.shared.configure()
            AppNotifications.shared.attach(social)
            if scenePhase == .active {
                AppNotifications.shared.cancelBackgroundRefresh()
            }
            social.start()
            location.onUpdate = { latest in
                client.updateLocation(lat: latest.coordinate.latitude,
                                      lng: latest.coordinate.longitude,
                                      accuracy: latest.horizontalAccuracy)
                social.updateLocation(lat: latest.coordinate.latitude,
                                      lng: latest.coordinate.longitude)
            }
            client.onLocationStop = {
                location.stop()
            }
            location.request()
        }
        .onChange(of: client.phase) { _ in
            location.request()
        }
        .onChange(of: scenePhase) { phase in
            switch phase {
            case .active:
                AppNotifications.shared.endBackgroundKeepAlive()
                AppNotifications.shared.cancelBackgroundRefresh()
                social.start()
                social.reloadStoredMessages()
            case .background:
                AppNotifications.shared.beginBackgroundKeepAlive()
                AppNotifications.shared.scheduleAppRefresh()
            default:
                break
            }
        }
    }
}
