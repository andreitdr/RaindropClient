import UserNotifications

/// Turns a Raindrop push into what it says. The push arrives saying only
/// "New message", with the server's sealed payload beside it; this opens the
/// payload with the server's key (see `PushKeys`, shared with the app) and
/// shows who wrote in which channel, threaded by channel, and with what the
/// app needs to open at the message when it is tapped. Never what was written:
/// the server cannot read that, so no push carries it.
///
/// A push it cannot open — a key that is gone, a server this phone was removed
/// from — is shown as it came.
final class NotificationService: UNNotificationServiceExtension {
  override func didReceive(
    _ request: UNNotificationRequest,
    withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void
  ) {
    guard let content = request.content.mutableCopy() as? UNMutableNotificationContent,
      let sealed = request.content.userInfo["rd"] as? String,
      let payload = PushKeys.open(sealed),
      let tag = payload["tag"] as? String,
      let message = payload["message"] as? [String: Any],
      let channelId = message["channelId"] as? String
    else {
      contentHandler(request.content)
      return
    }

    let channelName = message["channelName"] as? String ?? "channel"
    content.title = message["authorName"] as? String ?? "Raindrop"
    // A direct channel's name is reserved and means nothing to a person.
    let place = (message["direct"] as? Bool ?? false) ? "Direct message" : "#\(channelName)"
    content.body = "\(place) · \(PushKeys.serverName(tag))"
    content.threadIdentifier = "\(tag)/\(channelId)"
    content.sound = .default
    content.userInfo = [
      "serverTag": tag,
      "channelId": channelId,
      "messageId": message["messageId"] as? String ?? "",
    ]
    contentHandler(content)
  }
}
