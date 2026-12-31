# Notifications

New messages show in three ways: unread marks, a system notification while the app runs, and a push to a phone whose app
does not. All of it goes by the account, so what is read or muted on one device is so on all.

**A notification says who wrote and where, never what.** Messages are encrypted, and a notification leaves the app's lock
and, on a phone, passes Apple or Google. While the app is locked it only says "New message".

| Where | What |
|---|---|
| [`core/notifications`](../crates/raindrop_core/src/notifications) | What is unread and muted, and registering for pushes |
| [`app/notifications.rs`](../crates/raindrop_app/src/notifications.rs) | Which messages are told, and in which words |
| `Platform` | The system's part, below |

A server's owner decides whether it keeps any of this (`notifications.v1`). Otherwise there are no marks, no mutes and no
pushes. The server's side is [here](../../RaindropServer/docs/notifications.md).

## Unread and muted

The server keeps, for each account, how far each channel was read, and what is muted. A channel is unread when somebody
else wrote after that and neither it nor the server is muted.

- **Reading a channel** marks it read: the app is in front, nothing covers the conversation, and its newest message has been
  in view for 700 ms. That keeps a quick scroll from sending a call for each message. Writing in it does the same.
- **Mark as read** and **Mute…** are in the menus of channels and servers. A mute lasts 15 minutes, 1, 8 or 24 hours, or
  until it is turned off.
- What the person does shows at once, and goes back if the server refuses.

## While the app runs

Every message from somebody else is told, unless it is muted or the person is reading that channel. That holds for every
server, also those not opened ([live updates](live-updates.md#the-stream)). A channel has one notification, which goes when
the channel is read here or elsewhere.

**A mention** says "Mentioned you in #channel". Only this device can know, as mentions are inside the encryption, so the
message is read first, for two seconds at most.

**Opening one** brings the window back and goes to the message.

| System | Shown by | Pushed to while it does not run |
|---|---|---|
| macOS | [`Notifications.swift`](../apps/apple/Raindrop/Core/Notifications.swift) | No |
| iOS | The same | [`NotificationService`](../apps/apple/RaindropNotificationService/NotificationService.swift), an extension |
| Android | [`Notifications.kt`](../apps/android/app/src/main/kotlin/com/raindrop/client/core/Notifications.kt) | [`PushListener`](../apps/android/app/src/main/kotlin/com/raindrop/client/core/Pushes.kt) |
| Windows, Linux | [`raindrop_system`](../crates/raindrop_system/src/notifications.rs): toasts, and D-Bus | No |

On a computer the app goes on without its window ([outside the window](background-and-live-calls.md)), so nothing is
missed. A Windows toast cannot be opened once the app has quit.

## Pushes to phones

They go through a push gateway, which has what Apple and Google ask for, and is run by whoever publishes the app
([server](../../RaindropServer/docs/push-gateway.md)).

1. **Each server names its gateway.** None is built into the app, and two servers may have two. Only https is taken.
2. The phone gives its token to that gateway, and gets back one that is sealed, so the server cannot read the phone's.
3. The phone makes a key for this server, and gives the server the key and the sealed token.
4. The server seals each push under that key. What opens it runs without the app, so the key and the server's name are kept
   where it finds them: in the keychain, or encrypted under one from Android's Keystore.

A push goes only to a device without an open stream, and never for what is muted. It cannot say that it mentions somebody,
since the server does not know. When a channel is read elsewhere, a quiet push takes its notifications down, as well as the
system lets it.

**Who builds the app** decides whether it receives pushes:

| For | Give |
|---|---|
| iOS | `RAINDROP_IOS_PUSH = YES` in `apps/apple/Config/Push.local.xcconfig`, which Git ignores. It needs a team in the paid Apple Developer Program: Xcode refuses to install the app with a free one |
| Android | The Gradle properties `raindrop.fcm.projectId`, `appId`, `apiKey` and `senderId`, or `RAINDROP_FCM_PROJECTID` and so on in the environment. They tell Google which app this is, not which server |

Without them the app notifies while it runs. Android's Firebase library stays at 25.0, as later ones register a phone by
its installation and not by the token that the gateway sends to.
