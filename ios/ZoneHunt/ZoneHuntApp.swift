import SwiftUI

@main
struct ZoneHuntApp: App {
    @StateObject private var client = GameClient()
    @StateObject private var location = LocationService()

    var body: some Scene {
        WindowGroup {
            RootView(client: client, location: location)
                .preferredColorScheme(.dark)
        }
    }
}

struct RootView: View {
    @ObservedObject var client: GameClient
    @ObservedObject var location: LocationService
    @State private var wired = false

    var body: some View {
        Group {
            switch client.phase {
            case .home:
                HomeView(client: client, location: location)
            case .lobby:
                LobbyView(client: client, location: location)
            case .game:
                GameView(client: client, location: location)
            }
        }
        .onAppear {
            guard !wired else { return }
            wired = true
            location.onUpdate = { latest in
                client.updateLocation(lat: latest.coordinate.latitude,
                                      lng: latest.coordinate.longitude,
                                      accuracy: latest.horizontalAccuracy)
            }
            client.onLocationStop = {
                location.stop()
            }
            location.request()
        }
        .onChange(of: client.phase) { _ in
            location.request()
        }
    }
}
