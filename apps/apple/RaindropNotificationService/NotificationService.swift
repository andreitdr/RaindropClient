import UserNotifications

/// A push arrives saying "New message" and nothing else. This says who wrote and where, without the app being started. One
/// that it cannot open, from a server this phone was taken off, is shown as it came.
final class NotificationService: UNNotificationServiceExtension {
    override func didReceive(
        _ request: UNNotificationRequest, withContentHandler show: @escaping (UNNotificationContent) -> Void
    ) {
        guard let content = request.content.mutableCopy() as? UNMutableNotificationContent,
              let sealed = content.userInfo["rd"] as? String,
              let (push, serverName) = PushKeys.open(sealed), let said = push.message
        else { return show(request.content) }
        // What a direct channel is called means nothing to a person.
        let place = said.direct == true ? "Direct message" : "#\(said.channelName ?? "channel")"
        content.title = said.authorName ?? "Raindrop"
        content.body = "\(place) · \(serverName)"
        content.leads(to: NotificationPlace(server: push.tag, channel: said.channelId, message: said.messageId))
        show(content)
    }
}
