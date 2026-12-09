# Notifications

The client tells you about new messages in three ways: **unread dots** on servers and channels, a
**desktop notification** for each new message while the app runs, and a **push notification** on a
phone whose app is closed. **Mute** and **Mark as read** are in the menus. All of it follows your
account, so a channel read or muted on one device is read or muted on all of them.

A notification says who wrote and where (`Ada` / `#general · My server`), and **never what**. Messages
are end-to-end encrypted, so the server cannot read them, and a notification passes outside the app's
lock and, on a phone, through Apple or Google. A notification the app shows while it is locked says only
"New message".

The state is kept by each server, per account, because servers are independent and the server needs
mutes to skip pushes. See the server's [Notifications doc](../../RaindropServer/docs/notifications.md)
and RaindropProto's [notifications doc](../../RaindropProto/docs/notifications.md).

## The pieces

```
core/network/notifications_api.dart             NotificationsApi: the six calls; ChannelNotificationState, Mute
core/notifications/notification_host.dart       NotificationHost: the platform's notifications
features/notifications/controllers/
  notification_state.dart                       notificationStateProvider(serverId): markers and mutes
  message_notifier.dart                         MessageNotifier: shows and takes down notifications
  notifications_binding.dart                    notificationsBindingProvider: permission, taps, push registration
features/notifications/widgets/
  notification_menu.dart                        the mute menu, the "Unmute" label, UnreadDot
```

Each server's owner decides whether it keeps notifications at all: off by default, turned on in the
server's setup. A server that does not advertise `notifications.v1` has none of this: no dots, no menu
entries, no pushes. The app follows each server anyway, but it does nothing for it.

## `NotificationsApi`

[`notifications_api.dart`](../lib/core/network/notifications_api.dart) wraps `NotificationService`:
`state`, `markChannelRead`, `markServerRead`, `setMute`, `registerPushTarget` and `unregisterPushTarget`.
It also defines the two capabilities, `notificationsCapability` (`notifications.v1`) and
`historyAroundCapability` (`history.around.v1`), and `MessagePosition`, which orders `(sent_at,
message_id)` exactly as the server does. Positions are always compared, never parsed.

## `notificationStateProvider`

One per server, `NotificationStateController`, kept for **every server the app follows**, since the
rail's dots need it whether or not the server is open. Its `ServerNotifications` holds, for each text
channel, the newest message from somebody else (`latest`), the marker (`readUpTo`) and the channel's
mute, plus the server's own mute.

- A channel is **unread** when `latest` is after `readUpTo` and neither the channel nor the server is
  muted (`channelUnread`). A server is unread when any of its channels is (`hasUnread`).
- It follows the [event stream](live-updates.md) through `LiveSync`, reading the state again on every
  `ready` and, while the stream is down, every 30 seconds:
  - `message.created` from somebody else moves `latest` and tells `MessageNotifier`; from this
    account it moves the marker instead, since writing reads the channel;
  - `message.deleted` of the latest message, and any `channel.*` or role event, read it again;
  - `notifications.read_markers` and `notifications.mute` apply what another device did.
- A mute that has an end is evaluated again when it ends, with a timer, since nothing arrives to say so.
- What the person does shows at once and is then sent: `markChannelRead`, `markServerRead`, `mute` and
  `unmute`. A refused mute is put back and the error is shown.

## Marking read

Reading marks a channel read. `ChatView` does it when the person is **reading** the channel: it is on
screen, the app is in front (`isForeground`), the list is scrolled to its newest message, and the
timeline is not showing older history. Then it sets `readingChannelProvider` and, 700 ms after the
newest message changes, calls `markChannelRead` with that message. If the channel is already read,
nothing is sent. A message that arrives in the channel being read produces no notification
(`MessageNotifier` checks `readingChannelProvider`). See [Messages & chat](messages-chat.md#reading-and-jumping).

**Mark as read** in the channel menu and the server menu do the same without opening the channel. A
channel's menu entry is disabled when nothing is unread.

## Showing it

- **The rail.** A server with something unread has a dot at the rail's left edge, unless it is the
  one open. A muted server has a small crossed-out bell instead, and `(muted)` in its tooltip.
- **The channel list.** An unread channel has a dot and a bold name. A muted one has a dimmed name and a
  crossed-out bell and never shows as unread.
- **Menus.** Right-click or long-press a server in the rail, or a channel (or its "…" button on a
  desktop). Both have **Mark as read** and **Mute…**, which offers 15 minutes, 1 hour, 8 hours, 24
  hours or "Until I turn it back on". A muted one shows **Unmute**, saying when the mute would have
  ended. See [Layout](layout.md#the-server-rail) and [Channels](channels.md#channelsidebar).

## Notifications while the app runs

`MessageNotifier` shows one for each message from somebody else, unless the channel or server is muted
or the person is reading that channel. It asks the user lookup and the channel list for the names (a
notification with an id in it is still better than none), and hands a `MessageNotification` to the
`NotificationHost`. A notification for a channel is taken down when that channel is read here or on
another device (`onChannelRead`), and a server's when it is marked read (`onServerRead`).

On the desktops this is every message, because the app keeps running with its window closed
([Background and live calls](background-and-live-calls.md#staying-running-with-the-window-closed)). On a
phone it is every message until the system suspends the app, and then the server's push takes over.

**Opening one** brings the window forward and calls `NotificationsBinding._open`: it selects the server
and channel, sets `pendingJumpProvider` and goes to `/`. The chat pane scrolls to that message and
lights it up for two seconds. A notification the app was launched from is held until Dart asks
(`takeLaunchTap`). See [Messages & chat](messages-chat.md#reading-and-jumping).

### `NotificationHost`

[`notification_host.dart`](../lib/core/notifications/notification_host.dart) is the platform's side:
`requestPermission`, `show`, `cancelChannel`, `cancelServer`, `taps`, `takeLaunchTap`, and on phones the
push token and key calls. It is written by hand in every runner, over the one method channel
`raindrop/notifications`, like the tray and the call surfaces. Every method is safe on every platform
and never throws; `InactiveNotificationHost` does nothing, for tests. One notification per channel is
kept, so a channel's messages group and reading the channel takes them all down. A
[direct message](channels.md#direct-messages) says "Direct message · server" where others say "#channel ·
server", since its channel name is reserved and means nothing. Each runner is in
[Native feel per platform](native-feel-per-platform.md#notifications).

## Phone pushes

A phone's app is suspended or closed, so the server pushes. Everything comes through a **push gateway**,
which holds the app's Apple and Google credentials (it is run by whoever publishes the app, see the
server's [Push gateway](../../RaindropServer/docs/push-gateway.md)). The flow:

1. The server names its gateway in `GetServerInfo` (`push_gateway_url`).
2. **Each server names its own gateway, and nothing about gateways is built into the app.** Whether a
   server pushes, and through which gateway, is its owner's choice (the server's setup asks); the app
   registers with whichever one each server names (`pushGatewayOf` takes https addresses only), so two
   servers can push through two different gateways. The device's push token goes only to the gateway of
   a server the person chose to join, over TLS, and a gateway learns nothing else. A server that names
   none gets no registration, and the app only notifies while it runs.
3. The phone sends its Apple or Google token to the gateway and gets back a **gateway token**, sealed so
   the server cannot read the token.
4. The phone makes a random 32-byte **payload key** for this server and sends the server the gateway
   token, the key and a tag (the app's own id for the server) with `RegisterPushTarget`.
5. The server pushes each message encrypted under that key. The phone decrypts it in its own handler,
   shows who wrote where, and opens at the message when tapped.

`notificationsBindingProvider` (watched once by the app's root) does the registering. It asks for
permission to notify the first time a server supports notifications, registers each such server once
per run, and again when the platform rotates the push token. A registration that fails is dropped and
retried next launch. The key and gateway token are kept per server in `SecureStore`
(`pushTarget`, `savePushTarget`, `deletePushTarget`; see [Storage](storage.md#securestore--everything-that-must-never-leak)),
so that a push already on its way still decrypts after a re-registration, and removed with the server.
The platform's push handler gets the key and the server's name from the host (`setPushKey`).

Each step that keeps a server from registering logs why (`notifications: …` in the debug log): the
server names no gateway, names one that is not https, or the device has no push token.

A gateway can push only to the app whose credentials it holds (the Firebase project, the Apple team and
bundle id), so a server's gateway works for the app builds made with those.

**Building with pushes.** Android needs the Firebase project's four `raindrop.fcm.*` Gradle properties or
`RAINDROP_FCM_*` environment variables: they identify the app to Google, not any server. On
iOS, pushes are off unless `ios/Flutter/Push.local.xcconfig` (git-ignored) sets
`RAINDROP_IOS_PUSH = YES`: the `aps-environment` entitlement (in `Runner/RunnerPush.entitlements`) can
only be signed by a team in the paid Apple Developer Program, and with a free team Xcode would refuse to
install the app at all (`ios/Flutter/Push.xcconfig`). Off, an iPhone still notifies while the app runs.

A push for a direct message has `direct: true`, and the phone words it "Direct message · server" (the
notification service extension on iOS, `RaindropMessagingService` on Android). Only the two members are ever
pushed one.

A push is sent only to a device with no open event stream, and never for a channel or server muted
here. When the account reads a channel elsewhere, the server sends a quiet "clear" push that takes the
channel's notifications down. Clearing is best effort. The platform parts are in
[Android and iOS](mobile.md#notifications).

### Mentions

A notification for a message that mentions you says "Mentioned you in #channel · Server" instead of
"#channel · Server" (`MessageNotification.mentionsYou`). Only this device can know, because the mention is
inside the encryption and the server is deliberately not told: `mentionsYouProvider` decrypts the arriving
message here. Two consequences:

- **A phone's push cannot say it.** The server writes the push while the app is suspended, and knows of no
  mention. Pushes keep the ordinary wording; the mention wording is for a running app.
- **It costs a decryption.** It is not done while the app is locked (the notification is concealed anyway),
  and `MessageNotifier` waits at most 2 s for the answer before showing the ordinary one. It starts
  `ChannelGroups` for a server not opened this run. See [Messages & chat](messages-chat.md#mentions).

## Tests

`test/core/network/notifications_api_test.dart` (the calls, and `MessagePosition`) and
`test/features/notifications/*` (the state controller, the notifier, the binding and the menus).

## Related

- [Live updates](live-updates.md): the hidden streams every server gets, and the two events.
- [Messages & chat](messages-chat.md): reading, jumping to a message, loading newer messages.
- [Android and iOS](mobile.md#notifications): FCM, APNs and the iOS extension.
- [Native feel per platform](native-feel-per-platform.md#notifications): the desktop runners.
- [Roadmap](roadmap.md): what is still missing.
