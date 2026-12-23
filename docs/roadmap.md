# Roadmap

What RaindropClient does today, and what it does not do yet. This file is the honest inventory for
the **app**; the other two projects keep their own, and a gap here is often a gap there too:

- [RaindropServer roadmap](../../RaindropServer/docs/roadmap.md) — the .NET backend.
- [RaindropCrypto roadmap](../../RaindropCrypto/docs/roadmap.md) — the Rust E2EE core.

**Keep this honest.** When something here ships, move it from *Not implemented yet* into
*Implemented* in the same change that ships it, and update the doc it points at.

## Implemented

| Area | What works | Doc |
|---|---|---|
| Platforms | macOS, Windows, Linux, iOS and Android, with per-platform adaptive chrome (web is not a target) | [Native feel per platform](native-feel-per-platform.md) |
| Servers | Several independent servers in one install, each with its own GUID, pinned certificate and session; add, switch, forget; cold-start session resolution and reauth | [Servers & sessions](servers-and-sessions.md) |
| Connecting | `ConnectServerFlow`: sign in with a device key (registering a new account or returning to a preserved one), trust-on-first-use fingerprint pinning, pinned-key changes surfaced | [Connecting to a server](connecting-to-a-server.md) |
| Channels | The channel list and sidebar, create/rename/delete, each gated on `yourPermissions`; channel order, categories and topics (drag on desktop, a menu everywhere) with `rename_channels` | [Channels](channels.md), [order and categories](channels.md#order-categories-and-topics) |
| Device sync | A newly paired device gets the whole message history straight from the device that paired it, and the person's devices keep messages, pins, profile keys, approved devices, settings (theme, layout, member call settings, typing, keep days) and servers the same: directly on the same network over a Noise channel (no server, relay or third party), and settings and removals also through the vault. A device is let in only by pairing, a compared 20-digit number or an approved device vouching, never by holding the root alone. Removing a server asks *Only this device* or *All my devices*. **Limits:** both apps must be open on the same network (isolating guest or office Wi-Fi blocks it), a transfer resumes but nothing runs in the background on a phone, files are not copied (messages carry each file's key and the server still has the file), and synced history is the other device's word, not proved again by MLS once its keys are gone. **Tried by hand on two iOS simulators only** (pairing with history, finding each other again by Bonjour after a restart, the theme following, removing a server from all devices); **not tried on real hardware:** iOS's local network question (the simulator does not ask), Android, and Windows and Linux discovery. macOS releases are ad-hoc signed and Apple (TN3179) says the local network permission is unreliable then | [Device sync](device-sync.md) |
| Messages | `ChatController`: history paging, optimistic send, deleting your own (or others' with the permission), tombstones, reporting an encrypted message, editing your own, replying, reacting, mentions, typing indicators, pinned messages, disappearing messages | [Messages & chat](messages-chat.md) |
| Encryption | Device setup, first-device identity, pairing by code or QR, recovery key, revocation, session binding; every channel's MLS group driven through the server's delivery service, so messages are **encrypted end to end** today; a sending device rotates its own keys in a channel after 7 days or 500 sent messages (at most daily) | [Crypto](crypto.md), [Messages & chat](messages-chat.md#end-to-end-encryption) |
| Attachments | Picking, dropping, streamed encrypted upload with progress and resume, inline image/video/audio previews, thumbnails, saving, cache on disk | [Attachments](attachments.md) |
| Voice | Joining a call, mute, deafen, per-member volume and local mute, mute for everyone, the LiveKit engine over the server's relay with the same pinning, **media end-to-end encrypted** from the channel's MLS group | [Voice](voice.md) |
| Camera | Showing your camera in a call (grant before track, so a refusal never leaves a camera nobody can see), the camera-and-effects sheet with a live preview, camera and quality pickers, video tiles, and hiding one person's camera locally — which really stops the stream | [Voice](voice.md#camera) |
| Camera effects | Background blur and background replacement, applied to the frames in place on macOS, iOS and Android, with no fork of the media library and no frame ever reaching Dart | [Voice](voice.md#camera-effects) |
| Notifications | Unread dots on servers and channels, "Mark as read" and mute (15 min to until turned back on) for channels and whole servers, a desktop notification per new message (click opens the message and highlights it), encrypted phone pushes through a push gateway (FCM, APNs with a notification service extension), everything synced across the account's devices; notifications say who wrote where, never the text | [Notifications](notifications.md) |
| Direct messages | A **Direct messages** section named after the other member, **Message** and **Block** / **Unblock** in the member sheet, notifications that say "Direct message" (`channels.direct.v1`) | [Channels](channels.md#direct-messages) |
| Members | The roster pane, presence grouping, pushed presence updates | [Members & presence](members-presence.md) |
| Disappearing messages | A text or direct channel can make messages go after 1 day, 1 week or 4 weeks (**Disappearing messages…** in the channel menu, `manage_messages` or either member of a direct channel; a timer badge in the top bar). Each message carries its own time, the chat hides it then and the device erases it (also its search entry); the server removes its copy. The app says people can still copy or screenshot. A setting for all the person's devices, **Keep messages** (Forever, 1 year, 90 days, 30 days), erases older ones. Capability `messages.disappearing.v1` | [Messages & chat](messages-chat.md#disappearing-messages), [Settings](settings.md#chat) |
| Member profiles | A picture and an "about" line per server, sealed on the device under a key derived from the root secret and sent inside messages, so the server cannot read them. Edited from your avatar in the sidebar's user panel, shown on avatars and in the member sheet. Capability `members.profiles.v1`. Known limits: no key rotation, per server only, kept in memory and fetched again each launch | [Members & presence](members-presence.md#profiles) |
| Moderation | Kicking (1 hour, 1 day, 7 days) and banning from the member sheet, the "Removed members and invites" screen (bans with *Let back in*, invites with *Withdraw*, *Make an invite*), an invite code asked for on an invite-only server, and a clear message when you were removed (`banned`, `removed_from_server`) | [Members & presence](members-presence.md#removing-a-member), [Connecting to a server](connecting-to-a-server.md) |
| Roles | The server's permission catalogue, creating, editing, handing out and deleting roles, roles from the member list | [Roles](roles.md) |
| Live updates | `EventStream` over the server's bidirectional gRPC stream with heartbeats and resubscribe on resume, `LiveSync` merging by id, reconnect with backoff and fallback polling | [Live updates](live-updates.md) |
| Layout | A user-arranged main view: pane order, widths, buttons in slots, hiding, saved to a local layout file, edited in a layout editor | [Layout](layout.md) |
| Theming | Two built-in themes, custom themes from asset/JSON definitions, a theme editor | [Theming](theming.md) |
| Settings | Theme, layout, voice & video (including camera and effects), the Background section (the desktops, iOS and Android), encryption (devices, changed keys), connected servers | [Settings](settings.md) |
| Network | gRPC over one pinned connection per server (`RaindropChannel`), code generated from RaindropProto, per-service API wrappers | [Network layer](network-layer.md) |
| Storage | `AppPrefs` for preferences, `SecureStore` for tokens and store keys, the encrypted crypto store per server | [Storage](storage.md) |
| CI | Build on Linux/macOS/Windows and `flutter analyze` + `flutter test` on every push to `main` and `internal`; desktop installers on a release or beta tag | [CI & releases](ci-and-releases.md) |

## Not implemented yet

### Background and live calls (in progress)
The shared foundation, macOS, Windows, Linux, iOS and Android are done: the call session describes the whole call
and carries its controls back, a rejoin keeps the session, a Mac shows the call as a Live Activity (macOS 27.3
and later) or in the notch or the menu bar, Windows in its notification-area icon, Linux in its tray, an iPhone or iPad as a Live Activity and an Android phone as a call notification,
and each desktop stays running with the window closed. Still to do, each on its own platform:

- **macOS, to verify:** none of it has been tried on a real Mac with a real call yet: hover and clicks
  on the island, close-to-hide, App Nap behaviour and external displays.
- **Windows and Linux, to verify:** the runners were only compiled for syntax, never built or run.
  CI is their first real build; hiding, the tray, its menu, Quit, Explorer restarting, GNOME without the
  AppIndicator extension and KDE's timer label are untested.
- **Windows, follow-ups:** Mute and Leave buttons on the taskbar thumbnail (`ITaskbarList3`), and a
  one-off "still running" notice the first time the window is closed.
- **Linux, follow-up:** a resident freedesktop notification with Mute and Leave, for desktops with no
  tray.
- **iOS, to verify:** the Live Activity has been built and its Lock Screen view rendered off-screen, but
  never seen on a device or simulator with a real call: starting, updating and ending it, the iOS 17
  buttons, the Dynamic Island, swiping the app away, and whether updates made while the app is in the
  background are throttled. Known limits: buttons need iOS 17, an activity lasts at most 8 hours, and
  there is no CallKit green pill. Its extension needs its own App ID (and a profile in a release
  pipeline that signs explicitly).
- **Android, to verify:** the call notification (CallStyle, the status bar chip, the Android 16 Live Update),
  its Mute and Leave, and swiping the app away have been built (`flutter build apk --debug` is clean) but
  never seen on a device or emulator with a real call.
- **Android, follow-ups:** Settings does not yet show when the person has turned promotion off for the
  app (`canPostPromotedNotifications()`, `ACTION_MANAGE_APP_PROMOTED_NOTIFICATIONS`). Makers' islands
  (Samsung's Now Bar, Xiaomi's Super Island, OPPO's Fluid Cloud) are reached only through Live Updates:
  no maker SDK exists, and whether a maker shows a given app's is up to the maker. No
  Telecom/ConnectionService (the service stays `microphone`; `phoneCall` would need Telecom).
- **macOS 27.3, to verify:** the Live Activity is built (`MacCallActivity.swift`, the shared
  `apple/RaindropLiveActivity/` sources and a macOS widget extension) and needs
  Xcode 27.3 (the 27.2 SDK marks ActivityKit unavailable on macOS). Unverified on hardware: whether
  `NSSupportsLiveActivities` is needed on a Mac, whether `Button(intent:)` and `Text(timerInterval:)` work in
  it, whether an ad-hoc-signed CI release can load the widget extension (if not, the pill shows), and the whole
  flow with a real call.

See [Background and live calls](background-and-live-calls.md).

### Voice
- **CallKit / ConnectionService.** A call is started from inside the app and never rings, so it does
  not appear in the phone's own call UI. That would need push to be worth much.
  [Android and iOS](mobile.md)
- **Push-to-talk.**
- **Camera effects on Windows and Linux.** They run on macOS, iOS and Android
  ([Voice](voice.md#camera-effects)); those two have no chain between the capturer and the video
  source to put a processor into, so `canUseCameraEffects` is false there and the sheet says so. The
  effects themselves are already built and tested for every target in
  [RaindropCrypto](../../RaindropCrypto/docs/video-effects.md).
- **Sixty frames a second from an iPhone or iPad's screen.** Phones share their screen now
  ([Android and iOS](mobile.md#sharing-the-screen)), but iOS's comes through a broadcast extension —
  a 50 MB process that hands each frame to the app as a JPEG — and that hop tops out around thirty.
- **A hardware codec for screen shares.** 1080p at 60 is software VP8 on most machines. H.264 would be
  cheap, but the codec is pinned for encryption's sake and the frame cryptor would have to be re-read
  for it first. [Voice](voice.md#codecs-and-the-frame-cryptor)
- **A window's sound on macOS and Linux.** macOS has no custom audio source in its WebRTC build short
  of a fork; Linux's capture records everything Raindrop plays too and needs a change in
  flutter_webrtc. [Voice](voice.md#screen-sharing)
- **Microphone volume.** The voice library has no input gain on desktop; automatic gain control stands
  in for it.

### Account and moderation UI
- **Changing your username** is done. (There are no passwords to change — see [Identity](identity.md).)
  [Members](members-presence.md#changing-your-username)
- **Account recovery** is done: typing the words back, the emergency kit, the check and its reminders,
  new backup codes, getting in with only the words after a wait the person's other devices can stop,
  an opt-in copy of the identity in iCloud Keychain / Google Block Store (not checked on real accounts
  yet), and the server owner's claim code for a new identity to take an account back.
  [Identity](identity.md#reclaiming-an-account)
- **Replacing the identity** after a device is stolen unlocked is done: *I lost a device* (every server,
  a new authenticator, a second look for a device that slipped in) and *Replace my identity* (the
  recovery words give a new root on every server, with a journal that survives a crash and offline
  servers finished when reached, other devices paired again, the cloud copy of the old root deleted).
  **Run against a live server on SQLite only; the server's migration and store are untested on
  PostgreSQL and SQL Server, deleting the cloud copy is untested on real iCloud Keychain and Block Store,
  and the screens have not been tried on a real device.** Its limits are in
  [Identity](identity.md#limits).
- **Identity, still to do.** Pinned ("verified") identities reach a device only through
  [device sync](device-sync.md), on a shared network, not through the vault; a prompt on paired devices when a new one starts pairing;
  removing a paired device from the device list; biometric unlock is not yet checked on Android, iOS
  or Windows hardware. [Identity](identity.md#limits)

### Chat features
- **Threads.** They do not exist on the server either; they are joint work.
  [Server roadmap](../../RaindropServer/docs/roadmap.md#chat)
- **Search, what is left.** [Search](messages-chat.md#searching) is built, on the device: it finds the
  messages this device has decrypted. It does not find a message deleted while this device was away until
  that page is seen again, it matches CJK text only from the start of a token, and a saved layout from
  before the button does not get it in the top bar by itself.
- **Notifications, what is left.** [Notifications](notifications.md) are built; these are not:
  - **Opening a Windows toast when the app is not running.** Activation is in-process only, so a toast
    is opened only while the app runs.
  - **Message text in notifications** is deliberately not done: messages are end-to-end encrypted, and a
    push passes through Apple or Google. A notification says who wrote and where.
  - **iOS clear pushes are best effort.** iOS delivers background pushes when it chooses and may skip
    them, so a channel read on another device can leave its notification on an iPhone.
  - **Pushes need the server to name a push gateway** that holds the app's credentials; a server that
    names none is notified about only while the app runs. Android also needs a Firebase project at build
    time, and iPhones a paid Apple Developer team (`ios/Flutter/Push.xcconfig`).

### Protocol and packaging
- **Store builds for phones.** `release.yml` packages Linux (AppImage/deb/rpm), macOS (dmg), Windows (zip)
  and Android (apk), but there is no `.aab` or TestFlight build. The APK carries the runner's throwaway debug
  key until the repository has the `ANDROID_*` signing secrets, so a newer one only installs after the old one
  is uninstalled ([Android and iOS](mobile.md#android-1)). [CI & releases](ci-and-releases.md)
- **Code signing and notarisation.** CI switches macOS to ad-hoc signing, so released desktop builds
  are unsigned.

## Deliberately not planned

- **Web.** Flutter web is not a target: the app compiles a Rust crypto core, pins TLS certificates
  itself and keeps keys in the platform keystore, none of which a browser allows.
- **Talking to anything but a Raindrop server.** No bridges, no federation; each server is its own
  world, as the [server's architecture](../../RaindropServer/docs/architecture-overview.md#the-decentralisation-principle)
  requires.
- **Falling back to unencrypted messages where encryption is available.** When a server offers
  `e2ee.delivery.v1` and this device is set up, messages go through the group; plaintext is only for
  servers that explicitly allow it.

## Related

- [Voice](voice.md), [Wire format](wire-format.md), [Crypto](crypto.md) — the fuller context for the
  gaps above.
