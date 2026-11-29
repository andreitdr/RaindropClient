import Flutter
import UIKit
import UserNotifications

/// Message notifications and pushes on iOS, over `raindrop/notifications`
/// (see `lib/core/notifications/notification_host.dart`).
///
/// From Dart: `requestPermission`, `show` (while the app runs), `cancelChannel`,
/// `cancelServer`, `takeLaunchTap`, `pushToken` (the APNs token, registering
/// for it the first time), `setPushKey` and `removePushKey` (kept by
/// `PushKeys`, where the notification service extension reads them). Back to
/// Dart: `tap`, and `pushToken` when APNs hands over a new token.
///
/// A push arrives saying only "New message"; the extension
/// (`RaindropNotificationService`) opens it and says who wrote where. One
/// thread per channel (`serverTag/channelId`), so reading the channel takes a
/// channel's notifications down, here or — through a quiet push the server
/// sends — on the account's other phones.
final class MessageNotifications: NSObject, UNUserNotificationCenterDelegate {
  static let shared = MessageNotifications()

  private var channel: FlutterMethodChannel?
  private var launchTap: [String: String]?
  private var dartReady = false

  private var token: String?
  private var tokenWaiters: [FlutterResult] = []

  /// Before the app finishes launching, so the notification that launched it
  /// is delivered here too.
  func start() {
    UNUserNotificationCenter.current().delegate = self
  }

  func attach(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "raindrop/notifications", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      self?.handle(call, result: result)
    }
    self.channel = channel
  }

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    dartReady = true
    let arguments = call.arguments as? [String: Any] ?? [:]
    let serverTag = arguments["serverTag"] as? String ?? ""
    let center = UNUserNotificationCenter.current()

    switch call.method {
    case "requestPermission":
      center.requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
        DispatchQueue.main.async { result(granted) }
      }

    case "show":
      guard let channelId = arguments["channelId"] as? String, !serverTag.isEmpty else {
        result(nil)
        return
      }
      let messageId = arguments["messageId"] as? String ?? ""
      let content = UNMutableNotificationContent()
      content.title = arguments["title"] as? String ?? "Raindrop"
      content.body = arguments["body"] as? String ?? ""
      content.sound = .default
      content.threadIdentifier = "\(serverTag)/\(channelId)"
      content.userInfo = ["serverTag": serverTag, "channelId": channelId, "messageId": messageId]
      center.add(
        UNNotificationRequest(
          identifier: "\(serverTag)/\(channelId)/\(messageId)", content: content, trigger: nil)
      ) { _ in }
      result(nil)

    case "cancelChannel":
      Self.remove(thread: "\(serverTag)/\(arguments["channelId"] as? String ?? "")")
      result(nil)

    case "cancelServer":
      Self.remove(serverTag: serverTag)
      result(nil)

    case "takeLaunchTap":
      result(launchTap)
      launchTap = nil

    case "pushToken":
      if let token {
        result(tokenMap(token))
      } else {
        tokenWaiters.append(result)
        UIApplication.shared.registerForRemoteNotifications()
      }

    case "setPushKey":
      if let encoded = arguments["key"] as? String, let key = Data(base64Encoded: encoded),
        key.count == 32
      {
        PushKeys.set(
          serverTag: serverTag, key: key,
          serverName: arguments["serverName"] as? String ?? "Raindrop")
      }
      result(nil)

    case "removePushKey":
      PushKeys.remove(serverTag: serverTag)
      result(nil)

    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func tokenMap(_ token: String) -> [String: String] {
    ["platform": "apns", "token": token, "appId": Bundle.main.bundleIdentifier ?? ""]
  }

  // ── APNs, from the app delegate ──────────────────────────────────────────

  func registered(deviceToken: Data) {
    let token = deviceToken.map { String(format: "%02x", $0) }.joined()
    let changed = self.token != nil && self.token != token
    self.token = token
    for waiter in tokenWaiters { waiter(tokenMap(token)) }
    tokenWaiters.removeAll()
    if changed { channel?.invokeMethod("pushToken", arguments: tokenMap(token)) }
  }

  func registrationFailed() {
    for waiter in tokenWaiters { waiter(nil) }
    tokenWaiters.removeAll()
  }

  /// A quiet push: the channel was read on another device.
  func received(_ userInfo: [AnyHashable: Any]) {
    guard let sealed = userInfo["rd"] as? String, let payload = PushKeys.open(sealed),
      let tag = payload["tag"] as? String,
      let clear = payload["clear"] as? [String: Any],
      let channelId = clear["channelId"] as? String
    else { return }
    Self.remove(thread: "\(tag)/\(channelId)")
  }

  // ── Taking notifications down ────────────────────────────────────────────

  private static func remove(thread: String) {
    remove(where: { $0.request.content.threadIdentifier == thread })
  }

  private static func remove(serverTag: String) {
    remove(where: { $0.request.content.threadIdentifier.hasPrefix("\(serverTag)/") })
  }

  private static func remove(where matches: @escaping @Sendable (UNNotification) -> Bool) {
    UNUserNotificationCenter.current().getDeliveredNotifications { delivered in
      let ids = delivered.filter(matches).map { $0.request.identifier }
      if !ids.isEmpty {
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ids)
      }
    }
  }

  // ── UNUserNotificationCenterDelegate ─────────────────────────────────────

  /// Shown while the app is in front too: Dart only asks for a notification
  /// when the person is not reading that channel. A push for the open app is
  /// not shown — the app hears the message itself.
  func userNotificationCenter(
    _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    let pushed = notification.request.trigger is UNPushNotificationTrigger
    completionHandler(pushed ? [] : [.banner, .list, .sound])
  }

  func userNotificationCenter(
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
    if dartReady, let channel {
      channel.invokeMethod("tap", arguments: tap)
    } else {
      launchTap = tap
    }
  }
}
