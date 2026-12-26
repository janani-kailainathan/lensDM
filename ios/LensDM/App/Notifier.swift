import Observation
import UIKit
import UserNotifications

/// What a notification from the server is about (backend/internal/push).
nonisolated struct PushInfo: Equatable, Sendable {
    enum Kind: String, Sendable { case message, interest, match }
    let kind: Kind
    let conversationID: String?

    init?(_ userInfo: [AnyHashable: Any]) {
        guard let kind = (userInfo["type"] as? String).flatMap(Kind.init) else { return nil }
        self.kind = kind
        conversationID = userInfo["conversation_id"] as? String
    }
}

/// Notifications: the permission, this phone's address for them, and what
/// happens when one arrives or is tapped.
@Observable
final class Notifier: NSObject {
    /// Nil until iOS has told us.
    private(set) var permission: UNAuthorizationStatus?

    @ObservationIgnored private let api: APIClient
    @ObservationIgnored private let center = UNUserNotificationCenter.current()
    @ObservationIgnored private var token: String?
    @ObservationIgnored private var isSignedIn = false

    /// Set by AppModel.
    @ObservationIgnored var onTap: (PushInfo) -> Void = { _ in }
    /// Whether to show one while the app is open.
    @ObservationIgnored var shows: (PushInfo) -> Bool = { _ in true }

    init(api: APIClient) {
        self.api = api
        super.init()
        center.delegate = self // before the app has started, or a tap that opened it is lost
        AppDelegate.onToken = { [weak self] data in
            self?.token = data.map { String(format: "%02x", $0) }.joined()
            Task { await self?.register() }
        }
    }

    // MARK: Permission

    /// Asks, if iOS never asked before.
    func ask() async {
        await refresh()
        guard permission == .notDetermined else { return }
        _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
        await refresh()
    }

    /// The person may have changed it in iOS Settings.
    func refresh() async {
        permission = await center.notificationSettings().authorizationStatus
        // At every start, because Apple changes the address.
        if isSignedIn, permission == .authorized { UIApplication.shared.registerForRemoteNotifications() }
    }

    // MARK: This phone

    func signedIn() async {
        isSignedIn = true
        await refresh()
        await register()
    }

    /// The server forgets this phone together with the session.
    func signedOut() {
        isSignedIn = false
        center.removeAllDeliveredNotifications()
        center.setBadgeCount(0)
    }

    private func register() async {
        guard isSignedIn, permission == .authorized, let token else { return }
        #if DEBUG
        let sandbox = true // installed from Xcode
        #else
        let sandbox = false // TestFlight and the App Store
        #endif
        // A failure only means that it is sent at the next start.
        guard let body = try? JSONSerialization.data(withJSONObject: [
            "push_token": token, "app_id": Bundle.main.bundleIdentifier ?? "", "sandbox": sandbox,
        ] as [String: Any]) else { return }
        _ = try? await api.send("PUT", "me/device", json: body)
    }

    // MARK: Tidying up

    func setBadge(_ count: Int) { center.setBadgeCount(count) }

    /// Removes notifications the person has now seen in the app.
    func remove(where seen: @escaping @Sendable (PushInfo) -> Bool) {
        center.getDeliveredNotifications { list in
            let ids = list.filter { PushInfo($0.request.content.userInfo).map(seen) ?? false }.map(\.request.identifier)
            if !ids.isEmpty { UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ids) }
        }
    }
}

// iOS calls these on the main thread. The variants with `async` would answer
// from another one, which UIKit doesn't allow.
extension Notifier: UNUserNotificationCenterDelegate {
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void) {
        let info = PushInfo(notification.request.content.userInfo)
        let show = MainActor.assumeIsolated { info.map(shows) ?? true }
        done(show ? [.banner, .list, .sound] : [])
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler done: @escaping () -> Void) {
        if let info = PushInfo(response.notification.request.content.userInfo) {
            MainActor.assumeIsolated { onTap(info) }
        }
        done()
    }
}

/// Only to receive this phone's address from Apple.
final class AppDelegate: NSObject, UIApplicationDelegate {
    static var onToken: (Data) -> Void = { _ in }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        Self.onToken(deviceToken)
    }
}
