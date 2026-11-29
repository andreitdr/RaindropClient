import Cocoa
import FlutterMacOS
import UserNotifications

/// Message notifications on the Mac, over `raindrop/notifications` (see
/// `lib/core/notifications/notification_host.dart`).
///
/// From Dart: `requestPermission`, `show` (serverTag, channelId, messageId,
/// title, body), `cancelChannel`, `cancelServer` and `takeLaunchTap`. Back to
/// Dart: `tap` with the serverTag, channelId and messageId of the notification
/// the person opened, after bringing the window forward.
///
/// One thread per channel (`serverTag/channelId`), so Notification Center
/// groups a channel's messages and reading the channel takes them all down.
/// The Mac is never pushed to: the app keeps running with its window closed
/// and hears every message itself.
@MainActor
final class MessageNotifications: NSObject, UNUserNotificationCenterDelegate {
  static let shared = MessageNotifications()

  private var channel: FlutterMethodChannel?

  /// A notification opened before Dart was listening — the one that launched
  /// the app — held for `takeLaunchTap`.
  private var launchTap: [String: String]?

  /// Whether Dart has asked for anything yet, which is when it is listening.
  private var dartReady = false

  func attach(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "raindrop/notifications", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      MainActor.assumeIsolated { self?.handle(call, result: result) }
    }
    self.channel = channel

    // Before the app finishes launching, so the notification that launched
    // it is delivered here too.
    UNUserNotificationCenter.current().delegate = self
  }

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    dartReady = true
    let arguments = call.arguments as? [String: Any] ?? [:]
    let center = UNUserNotificationCenter.current()

    switch call.method {
    case "requestPermission":
      center.requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
        DispatchQueue.main.async { result(granted) }
      }

    case "show":
      guard let serverTag = arguments["serverTag"] as? String,
        let channelId = arguments["channelId"] as? String
      else {
        result(nil)
        return
      }
      let messageId = arguments["messageId"] as? String ?? ""
      let content = UNMutableNotificationContent()
      content.title = arguments["title"] as? String ?? "Raindrop"
      content.body = arguments["body"] as? String ?? ""
      content.sound = .default
      content.threadIdentifier = Self.thread(serverTag, channelId)
      content.userInfo = ["serverTag": serverTag, "channelId": channelId, "messageId": messageId]
      let request = UNNotificationRequest(
        identifier: "\(Self.thread(serverTag, channelId))/\(messageId)", content: content,
        trigger: nil)
      center.add(request) { _ in }
      result(nil)

    case "cancelChannel":
      let thread = Self.thread(
        arguments["serverTag"] as? String ?? "", arguments["channelId"] as? String ?? "")
      remove(where: { $0.request.content.threadIdentifier == thread })
      result(nil)

    case "cancelServer":
      let serverTag = arguments["serverTag"] as? String ?? ""
      remove(where: { $0.request.content.userInfo["serverTag"] as? String == serverTag })
      result(nil)

    case "takeLaunchTap":
      result(launchTap)
      launchTap = nil

    case "pushToken", "setPushKey", "removePushKey":
      // Nothing pushes to a Mac.
      result(nil)

    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private static func thread(_ serverTag: String, _ channelId: String) -> String {
    "\(serverTag)/\(channelId)"
  }

  /// Takes down what is shown and matches. The center is fetched again in the
  /// callback rather than carried into it, since it is not `Sendable`.
  private func remove(where matches: @escaping @Sendable (UNNotification) -> Bool) {
    UNUserNotificationCenter.current().getDeliveredNotifications { delivered in
      let ids = delivered.filter(matches).map { $0.request.identifier }
      if !ids.isEmpty {
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ids)
      }
    }
  }

  private func opened(_ tap: [String: String]) {
    RaindropShell.shared.showWindow()
    if dartReady, let channel {
      channel.invokeMethod("tap", arguments: tap)
    } else {
      launchTap = tap
    }
  }

  // ── UNUserNotificationCenterDelegate ─────────────────────────────────────

  /// Shown even while the app is in front: Dart only asks for a notification
  /// when the person is not reading that channel.
  nonisolated func userNotificationCenter(
    _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    completionHandler([.banner, .list, .sound])
  }

  nonisolated func userNotificationCenter(
    _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
    withCompletionHandler completionHandler: @escaping () -> Void
  ) {
    let info = response.notification.request.content.userInfo
    var tap: [String: String] = [:]
    for key in ["serverTag", "channelId", "messageId"] {
      if let value = info[key] as? String { tap[key] = value }
    }
    completionHandler()
    guard tap["serverTag"] != nil, tap["channelId"] != nil else { return }
    DispatchQueue.main.async {
      MainActor.assumeIsolated { MessageNotifications.shared.opened(tap) }
    }
  }
}
