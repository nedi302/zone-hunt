import Foundation
import UserNotifications
import UIKit
import BackgroundTasks

/// Local notification permission and presentation. Messages, events and
/// geofence alerts arrive over the live social MQTT connection. A background
/// refresh task briefly reconnects to fetch retained direct messages so
/// notifications can also appear while the app is in the background.
final class AppNotifications: NSObject, UNUserNotificationCenterDelegate {
    static let shared = AppNotifications()
    static let refreshTaskIdentifier = "com.zonehunt.app.social-refresh"

    private final class RefreshSession {
        let task: BGAppRefreshTask
        let client: SocialClient
        let dedicatedClient: Bool
        private var completed = false

        init(task: BGAppRefreshTask, client: SocialClient, dedicatedClient: Bool) {
            self.task = task
            self.client = client
            self.dedicatedClient = dedicatedClient
        }

        /// Stops the client used for this refresh. When the app returns to the
        /// foreground during a refresh of the shared client, that client stays
        /// connected for the active UI instead of being shut down.
        func finish(success: Bool, keepSharedClientRunning: Bool = false) {
            guard !completed else { return }
            completed = true
            if dedicatedClient || !keepSharedClientRunning {
                client.stop()
            }
            task.setTaskCompleted(success: success)
        }
    }

    private var configured = false
    private weak var socialClient: SocialClient?
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid
    private var refreshSession: RefreshSession?

    func configure() {
        guard !configured else { return }
        configured = true
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    func attach(_ client: SocialClient) {
        socialClient = client
    }

    func registerBackgroundTasks() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.refreshTaskIdentifier,
                                        using: .main) { [weak self] task in
            guard let refresh = task as? BGAppRefreshTask else {
                task.setTaskCompleted(success: false)
                return
            }
            self?.handleAppRefresh(refresh)
        }
    }

    func scheduleAppRefresh() {
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.refreshTaskIdentifier)
        let request = BGAppRefreshTaskRequest(identifier: Self.refreshTaskIdentifier)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            // Background refresh is best effort; iOS decides when it runs.
        }
    }

    /// Called when the app returns to the foreground so a running background
    /// refresh cannot stop the shared social client after the UI is visible.
    func cancelBackgroundRefresh() {
        guard let session = refreshSession else { return }
        refreshSession = nil
        session.finish(success: true, keepSharedClientRunning: true)
    }

    private func handleAppRefresh(_ task: BGAppRefreshTask) {
        if !Thread.isMainThread {
            DispatchQueue.main.async { [weak self] in
                self?.handleAppRefresh(task)
            }
            return
        }
        scheduleAppRefresh()
        let appActive = UIApplication.shared.applicationState == .active
        refreshSession?.finish(success: false, keepSharedClientRunning: appActive)
        refreshSession = nil
        if appActive {
            // The foreground client is already connected and receives retained
            // messages immediately; do not disrupt it with a background refresh.
            task.setTaskCompleted(success: true)
            return
        }
        let shared = socialClient
        let client: SocialClient
        if let shared = shared {
            // The main client may still point at a suspended socket. Restart it
            // for this refresh so retained messages are fetched immediately.
            shared.stop()
            client = shared
        } else {
            client = SocialClient()
        }
        let session = RefreshSession(task: task, client: client, dedicatedClient: shared == nil)
        refreshSession = session
        task.expirationHandler = { [weak self, weak session] in
            DispatchQueue.main.async {
                session?.finish(success: false)
                if let self = self, let session = session, self.refreshSession === session {
                    self.refreshSession = nil
                }
            }
        }
        client.start()
        DispatchQueue.main.asyncAfter(deadline: .now() + 24) { [weak self, weak session] in
            guard let session = session else { return }
            session.finish(success: true)
            if let self = self, self.refreshSession === session {
                self.refreshSession = nil
            }
        }
    }

    func beginBackgroundKeepAlive() {
        endBackgroundKeepAlive()
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "zonehunt-social") { [weak self] in
            DispatchQueue.main.async {
                self?.endBackgroundKeepAlive()
            }
        }
    }

    func endBackgroundKeepAlive() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }

    func post(id: Int, title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 0.1, repeats: false)
        let request = UNNotificationRequest(identifier: "zonehunt-social-\(id)",
                                            content: content,
                                            trigger: trigger)
        UNUserNotificationCenter.current().add(request, withCompletionHandler: nil)
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound, .list])
    }
}
