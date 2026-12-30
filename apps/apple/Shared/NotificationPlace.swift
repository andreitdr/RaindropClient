import UserNotifications

/// What a notification opens.
struct NotificationPlace {
    let server: String
    let channel: String
    let message: String?

    /// Those of a channel lie together, and go together once it is read.
    var thread: String { "\(server)/\(channel)" }
}

extension UNMutableNotificationContent {
    func leads(to place: NotificationPlace) {
        threadIdentifier = place.thread
        sound = .default
        userInfo = ["server": place.server, "channel": place.channel, "message": place.message ?? ""]
    }
}

extension UNNotificationContent {
    var place: NotificationPlace? {
        guard let server = userInfo["server"] as? String, let channel = userInfo["channel"] as? String else { return nil }
        let message = (userInfo["message"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        return NotificationPlace(server: server, channel: channel, message: message)
    }
}
