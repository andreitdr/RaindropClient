# Notifications

The client tells a person about new messages in three ways: unread dots on servers and channels, a system
notification for each new message while the app runs, and a push on a phone whose app is closed. This page
covers all three, with mutes, **Mark as read** and the push registration. Everything follows the account, so a
channel read or muted on one device is read or muted on all of them.

A notification says who wrote and where (`Ada` / `#general · My server`), and never what. Messages are
end-to-end encrypted, so the server cannot read them, and a notification passes outside the app's lock and,
on a phone, through Apple or Google. One shown while the app is locked says only "New message", under the
title "Raindrop".

The state is kept by each server, per account, because servers are independent and the server needs mutes to
skip pushes. See the server's [Notifications](../../RaindropServer/docs/notifications.md) and RaindropProto's
[Notifications](../../RaindropProto/docs/notifications.md).

## Contents

- [The pieces](#the-pieces)
  - [`NotificationsApi`](#notificationsapi)
- [Unread and muted](#unread-and-muted)
  - [`notificationStateProvider`](#notificationstateprovider)
  - [Marking read](#marking-read)
  - [Showing it](#showing-it)
- [Notifications while the app runs](#notifications-while-the-app-runs)
  - [Opening one](#opening-one)
  - [Mentions](#mentions)
  - [`NotificationHost`](#notificationhost)
- [Phone pushes](#phone-pushes)
  - [Each server names its gateway](#each-server-names-its-gateway)
  - [Registering](#registering)
  - [What a push says, and when it is sent](#what-a-push-says-and-when-it-is-sent)
  - [Building with pushes](#building-with-pushes)
- [Tests](#tests)
- [Related](#related)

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

Each server's owner decides whether it keeps notifications at all. They are off by default and turned on in
the server's setup. A server that does not advertise `notifications.v1` has none of this: no dots, no menu
entries, no pushes. The app still follows it, but does nothing here for it.

`notificationsBindingProvider` is watched once, by the app's root. Besides permission, taps and push
registration, it keeps each server's
[encryption groups](messages-chat.md#groups-run-from-the-start) and
[message janitor](messages-chat.md#disappearing-messages) running. When a server is removed, it takes away
that server's push key and notifications.

### `NotificationsApi`

[`notifications_api.dart`](../lib/core/network/notifications_api.dart) wraps `NotificationService`: `state`,
`markChannelRead`, `markServerRead`, `setMute`, `registerPushTarget` and `unregisterPushTarget`. It also
defines two capabilities, `notificationsCapability` (`notifications.v1`) and `historyAroundCapability`
(`history.around.v1`), and `MessagePosition`, which orders `(sent_at, message_id)` exactly as the server does.
Positions are always compared, never parsed.

## Unread and muted

### `notificationStateProvider`

There is one `NotificationStateController` per server, for every server the app follows, since the rail's
dots need it whether or not the server is open. Its `ServerNotifications` holds, for each text channel, the
newest message from somebody else (`latest`), the read marker (`readUpTo`) and the channel's mute. It also
holds the server's own mute.

A channel is unread when `latest` is after `readUpTo` and neither the channel nor the server is muted
(`channelUnread`). A server is unread when any of its channels is (`hasUnread`).

The controller follows the [event stream](live-updates.md) through `LiveSync`. It reads the state again on
every `ready` and, while the stream is down, every 30 seconds.

| Event | What it does |
|---|---|
| `message.created` from somebody else | Moves `latest` and tells `MessageNotifier` |
| `message.created` from this account | Moves the marker, since writing reads the channel |
| `message.created` in a channel it does not know | Reads the state again |
| `message.deleted` of the latest message | Reads the state again |
| `channel.created`, `channel.deleted`, `member.roles`, `role.updated`, `role.deleted` | Reads the state again |
| `notifications.read_markers`, `notifications.mute` | Applies what another device did |

A mute with an end is evaluated again by a timer when it ends, since nothing arrives to say so.

What the person does shows at once and is then sent: `markChannelRead`, `markServerRead`, `mute` and
`unmute`. A refused mute is put back and the error is shown.

### Marking read

Reading a channel marks it read. `ChatView` counts the person as reading when the channel is on screen, the
app is in front (`isForeground`), the list is scrolled to its newest message, and the timeline is not showing
older history. It then sets `readingChannelProvider` and, 700 ms after the newest message changes, calls
`markChannelRead` with that message. If the channel is already read, nothing is sent.

A message that arrives in the channel being read produces no notification, because `MessageNotifier` checks
`readingChannelProvider`. See [Reading, and jumping](messages-chat.md#reading-and-jumping).

**Mark as read** in the channel menu and the server menu does the same without opening the channel. A
channel's entry is disabled when nothing is unread.

### Showing it

- **The rail.** A server with something unread has a dot at the rail's left edge, unless it is the one open.
  A muted server has a small crossed-out bell, and `(muted)` in its tooltip.
- **The channel list.** An unread channel has a dot and a bold name. A muted one has a dimmed name and a
  crossed-out bell, and never shows as unread.
- **Menus.** Right-click or long-press a server in the rail or a channel, or use a channel's "…" button on a
  desktop. Both menus have **Mark as read** and **Mute…**, which offers 15 minutes, 1 hour, 8 hours, 24 hours
  or "Until I turn it back on". A muted one shows **Unmute**, saying when the mute would have ended.

See [Layout](layout.md#the-server-rail) and [the sidebar](channels.md#channelsidebar).

## Notifications while the app runs

`MessageNotifier` shows a notification for each message from somebody else, unless the channel or server is
muted or the person is reading that channel. It asks the user lookup and the channel list for the names (a
notification with an id in it is still better than none) and hands a `MessageNotification` to the
`NotificationHost`.

A channel's notification is taken down when the channel is read here or on another device (`onChannelRead`),
and a server's when the server is marked read (`onServerRead`).

On the desktops this covers every message, because the app keeps running with its window closed (see
[Background and live calls](background-and-live-calls.md#staying-running-with-the-window-closed)). On a phone
it covers every message until the system suspends the app, and then the server's push takes over.

### Opening one

Opening a notification brings the window forward and calls `NotificationsBinding._open`, which selects the
server and channel, sets `pendingJumpProvider` and goes to `/`. The chat pane scrolls to that message and
lights it up for two seconds (see [Reading, and jumping](messages-chat.md#reading-and-jumping)). A
notification the app was launched from is held until Dart asks for it (`takeLaunchTap`).

### Mentions

A notification for a message that mentions you says "Mentioned you in #channel · Server" instead of
"#channel · Server" (`MessageNotification.mentionsYou`). Only this device can know, because the mention is
inside the encryption and the server is deliberately not told. `mentionsYouProvider` decrypts the arriving
message here. This has two consequences.

A phone's push cannot say it. The server writes the push while the app is suspended and knows of no mention,
so pushes keep the ordinary wording.

It also costs a decryption. That is skipped while the app is locked, when the notification is concealed
anyway, and `MessageNotifier` waits at most 2 s for the answer before showing the ordinary wording. It starts
`ChannelGroups` for a server not opened this run. See [Mentions](messages-chat.md#mentions) in Messages &
chat.

### `NotificationHost`

[`notification_host.dart`](../lib/core/notifications/notification_host.dart) is the platform's side:
`requestPermission`, `show`, `cancelChannel`, `cancelServer`, `taps` and `takeLaunchTap`, and for phones
`receivesPushes`, `pushToken`, `pushTokenChanges`, `setPushKey` and `removePushKey`. Every runner has its own
hand-written implementation behind the one method channel `raindrop/notifications`, like the tray and the
call surfaces. Every method is safe on every platform and never throws. `InactiveNotificationHost` does
nothing, for tests.

One notification is kept per channel, so a channel's messages group and reading the channel takes them all
down. A [direct message](channels.md#direct-messages) says "Direct message · server" where others say
"#channel · server", since its channel name is reserved and means nothing. It says so even when it mentions
you. Each runner is described in [Native feel per platform](native-feel-per-platform.md#notifications).

## Phone pushes

When a phone's app is suspended or closed, the server pushes instead. Pushes go through a push gateway, which
holds the app's Apple and Google credentials and is run by whoever publishes the app (see the server's
[Push gateway](../../RaindropServer/docs/push-gateway.md)).

1. The server names its gateway in `GetServerInfo` (`push_gateway_url`).
2. The phone sends its Apple or Google token to that gateway (`POST /v1/register`) and gets back a **gateway
   token**, sealed so that the server cannot read the token inside.
3. The phone makes a random 32-byte **payload key** for this server. It sends the server the gateway token,
   the key and a tag (the app's own id for the server) with `RegisterPushTarget`.
4. The server pushes each message encrypted under that key. The phone decrypts it in its own handler, shows
   who wrote where, and opens at the message when tapped.

### Each server names its gateway

Nothing about gateways is built into the app. Whether a server pushes, and through which gateway, is its
owner's choice (the server's setup asks). The app registers with whichever gateway each server names, so two
servers can push through two different ones. `pushGatewayOf` takes https addresses only.

The device's push token goes only to the gateway of a server the person chose to join, over TLS, and a
gateway learns nothing else. A server that names none gets no registration, and for it the app only notifies
while it runs.

A gateway can push only to the app whose credentials it holds (the Firebase project, the Apple team and
bundle id), so a server's gateway works for the app builds made with those.

### Registering

`notificationsBindingProvider` asks for permission to notify the first time a server supports notifications.
It registers each such server once per run, and again when the platform rotates the push token. A registration
that fails is dropped and tried again at the next launch.

The key and gateway token are kept per server in `SecureStore` (`pushTarget`, `savePushTarget`,
`deletePushTarget`; see [Storage](storage.md#securestore-everything-that-must-never-leak)) and removed with
the server. Keeping the key means that a push already on its way still decrypts after a re-registration. The
platform's push handler gets the key and the server's name from the host (`setPushKey`).

Each step that keeps a server from registering logs why (`notifications: …` in the debug log): the server
names no gateway, it names one that is not https, or the device has no push token.

### What a push says, and when it is sent

A push for a direct message has `direct: true`, and the phone words it "Direct message · server" (the
notification service extension on iOS, `RaindropMessagingService` on Android). Only the two members are ever
pushed one.

A push is sent only to a device with no open event stream, and never for a channel or server that is muted.
When the account reads a channel elsewhere, the server sends a quiet "clear" push that takes the channel's
notifications down. Clearing is best effort. The platform parts are in
[Android and iOS](mobile.md#notifications).

### Building with pushes

Android needs the Firebase project's four `raindrop.fcm.*` Gradle properties, or the `RAINDROP_FCM_*`
environment variables. They identify the app to Google, not any server.

On iOS, pushes are off unless `ios/Flutter/Push.local.xcconfig` (git-ignored) sets `RAINDROP_IOS_PUSH = YES`.
They need the `aps-environment` entitlement (in `Runner/RunnerPush.entitlements`), which only a team in the
paid Apple Developer Program can sign. With a free team Xcode would refuse to install the app at all; see
`ios/Flutter/Push.xcconfig`. With pushes off, an iPhone still notifies while the app runs.

## Tests

`test/core/network/notifications_api_test.dart` covers `MessagePosition`, when a channel is unread, and when a
mute ends. `test/features/notifications/*` covers the unread and mute rules of `ServerNotifications`, the
notifier, and which address counts as a push gateway.

## Related

- [Live updates](live-updates.md): the hidden streams every server gets, and the two events.
- [Messages & chat](messages-chat.md): reading, jumping to a message, loading newer messages.
- [Android and iOS](mobile.md#notifications): FCM, APNs and the iOS extension.
- [Native feel per platform](native-feel-per-platform.md#notifications): the desktop runners.
- [Roadmap](roadmap.md): what is still missing.
