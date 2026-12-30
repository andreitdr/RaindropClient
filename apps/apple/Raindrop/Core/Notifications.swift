import UserNotifications
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// That somebody wrote, which stays until it is opened, put away or read elsewhere.
final class Notifications: NSObject, UNUserNotificationCenterDelegate, Sendable {
    static let shared = Notifications()
    @MainActor private var open: ((NotificationPlace) -> Void)?

    /// Before the app has finished starting, so that it hears of the notification that started it.
    @MainActor func start(open: @escaping (NotificationPlace) -> Void) {
        self.open = open
        UNUserNotificationCenter.current().delegate = self
    }

    func allow() async -> Bool {
        let asked = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
        return asked ?? false
    }

    func show(_ shown: MessageNotification) {
        let place = NotificationPlace(server: shown.server, channel: shown.channel, message: shown.message)
        let content = UNMutableNotificationContent()
        content.title = shown.title
        content.body = shown.text
        content.leads(to: place)
        let request = UNNotificationRequest(
            identifier: "\(place.thread)/\(shown.message)", content: content, trigger: nil
        )
        UNUserNotificationCenter.current().add(request, withCompletionHandler: nil)
    }

    /// Takes down what is shown for a channel, or for a whole server.
    func clear(server: String, channel: String?) {
        UNUserNotificationCenter.current().getDeliveredNotifications { shown in
            let places = shown.map { ($0.request.identifier, $0.request.content.place) }
            let ids = places.filter { $1?.server == server && (channel == nil || $1?.channel == channel) }.map(\.0)
            UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ids)
        }
    }

    // MARK: What the system says of them

    /// In front too: the core says nothing of what the person is looking at. It hears by itself what a push says.
    func userNotificationCenter(
        _: UNUserNotificationCenter, willPresent notification: UNNotification,
        withCompletionHandler answer: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        answer(notification.request.trigger is UNPushNotificationTrigger ? [] : [.banner, .list, .sound])
    }

    /// Not `async`: the system would be answered on another thread than the main one, and iOS ends an app for that.
    func userNotificationCenter(
        _: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
        withCompletionHandler done: @escaping () -> Void
    ) {
        let place = response.notification.request.content.place
        done()
        guard let place else { return }
        Task { @MainActor in
            #if os(macOS)
            NSApp.activate()
            NSApp.windows.first { $0.canBecomeMain }?.makeKeyAndOrderFront(nil)
            #endif
            open?(place)
        }
    }
}

#if os(iOS)
/// What only the application's delegate hears about pushes.
final class PushDelegate: NSObject, UIApplicationDelegate {
    private static var known: String?
    private static var waiting: [CheckedContinuation<String?, Never>] = []
    /// The system gave the app another address.
    static var changed: (() -> Void)?

    /// Where Apple pushes to this app. `nil` in one that was not signed for it.
    static func token() async -> String? {
        if let known { return known }
        return await withCheckedContinuation {
            waiting.append($0)
            UIApplication.shared.registerForRemoteNotifications()
        }
    }

    private static func answer(_ token: String?) {
        let isAnother = known != nil && token != nil && known != token
        known = token ?? known
        waiting.forEach { $0.resume(returning: token) }
        waiting = []
        if isAnother { changed?() }
    }

    func application(_: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken token: Data) {
        Self.answer(token.map { String(format: "%02x", $0) }.joined())
    }

    func application(_: UIApplication, didFailToRegisterForRemoteNotificationsWithError _: any Error) { Self.answer(nil) }

    /// One that shows nothing: a channel was read on another device.
    func application(
        _: UIApplication, didReceiveRemoteNotification push: [AnyHashable: Any]
    ) async -> UIBackgroundFetchResult {
        guard let sealed = push["rd"] as? String, let (push, _) = PushKeys.open(sealed), let read = push.clear else {
            return .noData
        }
        Notifications.shared.clear(server: push.tag, channel: read.channelId)
        return .newData
    }
}
#endif
