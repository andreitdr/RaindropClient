# Roadmap

What RaindropClient does today, and what it does not do yet. RaindropServer and RaindropCrypto keep their own lists, and a gap here
is often a gap there too:

- [RaindropServer roadmap](../../RaindropServer/docs/roadmap.md): the .NET backend.
- [RaindropCrypto roadmap](../../RaindropCrypto/docs/roadmap.md): the Rust E2EE core.

When something here ships, move it from *Not implemented yet* to *Implemented* in the same change, and update the doc it
points at.

## Contents

- [Implemented](#implemented)
  - [Accounts and servers](#accounts-and-servers)
  - [Channels and messages](#channels-and-messages)
  - [Calls](#calls)
  - [Members and moderation](#members-and-moderation)
  - [The app itself](#the-app-itself)
  - [Limits of what is built](#limits-of-what-is-built)
- [Built, still to verify](#built-still-to-verify)
  - [Device sync](#device-sync)
  - [Replacing the identity and recovery](#replacing-the-identity-and-recovery)
  - [Calls outside the app](#calls-outside-the-app)
- [Not implemented yet](#not-implemented-yet)
  - [Background and live calls](#background-and-live-calls)
  - [Voice](#voice)
  - [Identity](#identity)
  - [Chat](#chat)
  - [Notifications](#notifications)
  - [Packaging](#packaging)
- [Deliberately not planned](#deliberately-not-planned)
- [Related](#related)

## Implemented

### Accounts and servers

| Area | What works | Doc |
|---|---|---|
| Identity | One identity per person, held by their paired devices. There are no passwords. Unlocking with biometrics, the device's passcode or an app PIN; an optional authenticator with backup codes; pairing by code or QR. | [Identity](identity.md) |
| Account recovery | Recovery words, typing them back, the emergency kit, the check and its reminders, new backup codes, getting in with only the words after a wait the person's other devices can stop, an opt-in copy in iCloud Keychain / Google Block Store, and the server owner's claim code for a new identity to take an account back | [Identity](identity.md#reclaiming-an-account) |
| A stolen device | *I lost a device* (every server, a new authenticator, a second look for a device that slipped in) and *Replace my identity* (the recovery words give a new root on every server; a journal survives a crash; offline servers are finished when reached; other devices are paired again; the cloud copy of the old root is deleted) | [Identity](identity.md#replacing-the-identity) |
| Device sync | A newly paired device gets the whole message history from the device that paired it, and the person's devices keep each other the same, directly on the same network | [Device sync](device-sync.md) |
| Servers | Several independent servers in one install, each with its own GUID, pinned certificate and session; add, switch, forget; sessions restored at a cold start, signing in again with the device key | [Servers & sessions](servers-and-sessions.md) |
| Connecting | `ConnectServerFlow`: signing in with a device key (registering a new account or returning to a preserved one), trust-on-first-use fingerprint pinning, pinned-key changes surfaced, an invite code on an invite-only server | [Connecting to a server](connecting-to-a-server.md) |

### Channels and messages

| Area | What works | Doc |
|---|---|---|
| Channels | The channel list and sidebar; create, rename and delete, each gated on `yourPermissions`; order, categories and topics (drag on desktop, a menu everywhere) with `rename_channels` | [Channels](channels.md), [order and categories](channels.md#order-categories-and-topics) |
| Direct messages | A **Direct messages** section named after the other member, **Message** and **Block** / **Unblock** in the member sheet, notifications that say "Direct message" (`channels.direct.v1`) | [Channels](channels.md#direct-messages) |
| Messages | History paging, optimistic send, deleting your own (or others' with the permission), tombstones, reporting an encrypted message, editing your own, replying, reacting, mentions, typing indicators, pinned messages | [Messages & chat](messages-chat.md) |
| Disappearing messages | A text or direct channel can make messages go after 1 day, 1 week or 4 weeks (`messages.disappearing.v1`) | [Messages & chat](messages-chat.md#disappearing-messages) |
| Keep messages | A setting for all the person's devices (Forever, 1 year, 90 days, 30 days) that erases older ones | [Settings](settings.md#chat) |
| Search | Searching the messages this device has decrypted, on the device | [Messages & chat](messages-chat.md#searching) |
| Encryption | Device setup, revocation, session binding; every channel's MLS group driven through the server's delivery service, so messages are **encrypted end to end**; a sending device rotates its own keys in a channel after 7 days or 500 sent messages (at most daily); messages that could not be reported are hidden | [Crypto](crypto.md), [Messages & chat](messages-chat.md#end-to-end-encryption) |
| Attachments | Picking, dropping, streamed encrypted upload with progress and resume, inline image/video/audio previews, thumbnails, saving, a check that a file is what its extension says, a cache on disk | [Attachments](attachments.md) |
| Notifications | Unread dots on servers and channels, "Mark as read" and mute (15 min to until turned back on) for channels and whole servers, a desktop notification per new message (a click opens the message and highlights it), encrypted phone pushes through a push gateway (FCM, APNs with a notification service extension), everything synced across the account's devices. They say who wrote where, never the text. | [Notifications](notifications.md) |

In more detail, **disappearing messages** are set from **Disappearing messages…** in the channel menu, by a holder of
`manage_messages` or either member of a direct channel, and a badge in the top bar shows the timer. Each message carries
its own time. When it comes, the chat hides the message, the device erases it with its search entry, and the server
removes its copy. The app says people can still copy or screenshot.

### Calls

| Area | What works | Doc |
|---|---|---|
| Voice | Joining a call, mute, deafen, per-member volume and local mute, mute for everyone, the LiveKit engine over the server's relay with the same pinning, **media end-to-end encrypted** from the channel's MLS group | [Voice](voice.md) |
| Camera | Showing your camera (grant before track, so a refusal never leaves a camera nobody can see), the camera-and-effects sheet with a live preview, camera and quality pickers, video tiles, and hiding one person's camera locally, which really stops the stream | [Voice](voice.md#camera) |
| Camera effects | Background blur and replacement, applied to the frames in place on macOS, iOS and Android, with no fork of the media library and no frame ever reaching Dart | [Voice](voice.md#camera-effects) |
| Screen sharing | A screen or a window from the desktops, the whole screen from a phone or tablet, a quality ceiling, and a window's sound on Windows 11 | [Voice](voice.md#screen-sharing) |
| Calls outside the app | A call keeps running off screen and is shown with its controls; each desktop keeps running with the window closed | [Background and live calls](background-and-live-calls.md) |

### Members and moderation

| Area | What works | Doc |
|---|---|---|
| Members | The roster pane, presence grouping, pushed presence updates, changing your username | [Members & presence](members-presence.md), [your username](members-presence.md#changing-your-username) |
| Profiles | A picture and an "about" line per server, edited from your avatar in the sidebar's user panel and shown on avatars and in the member sheet (`members.profiles.v1`). They are sealed on the device under a key derived from the root secret and sent inside messages, so the server cannot read them. | [Members & presence](members-presence.md#profiles) |
| Moderation | Kicking (1 hour, 1 day, 7 days) and banning from the member sheet, the "Removed members and invites" screen (bans with *Let back in*, invites with *Withdraw*, *Make an invite*), and a clear message when you were removed (`banned`, `removed_from_server`) | [Members & presence](members-presence.md#removing-a-member) |
| Reported messages | The administrators' list of reports, open and closed: resolve, dismiss, reopen, jump to the message, delete it, kick or ban its author, and open the files a reporter shared. A count of the open ones. | [Members & presence](members-presence.md#reported-messages) |
| Roles | The server's permission catalogue, creating, editing, handing out and deleting roles, roles from the member list | [Roles](roles.md) |

### The app itself

| Area | What works | Doc |
|---|---|---|
| Platforms | macOS, Windows, Linux, iOS and Android, with adaptive chrome per platform (web is not a target) | [Native feel per platform](native-feel-per-platform.md) |
| Layout | A user-arranged main view: pane order, widths, buttons in slots, hiding, a local layout file and a layout editor | [Layout](layout.md) |
| Theming | Two built-in themes, custom themes as JSON, a theme editor | [Theming](theming.md) |
| Settings | Theme, layout, chat, voice & video (including camera and effects), the Background section (the desktops, iOS and Android), identity and devices, and each server's account, roles, moderation and encryption | [Settings](settings.md) |
| Live updates | `EventStream` over the server's bidirectional gRPC stream with heartbeats and resubscribe on resume, `LiveSync` merging by id, reconnect with backoff and fallback polling | [Live updates](live-updates.md) |
| Network | gRPC over one pinned connection per server (`RaindropChannel`), code generated from RaindropProto, per-service API wrappers | [Network layer](network-layer.md) |
| Storage | `AppPrefs` for preferences, `SecureStore` for tokens and store keys, the encrypted crypto store per server | [Storage](storage.md) |
| CI | Building on Linux, macOS, Windows (x64 and ARM64), Android and iOS, `flutter analyze` and `flutter test` on every push to `main` and `internal`; desktop packages and an Android APK on a release or beta tag | [CI & releases](ci-and-releases.md) |

### Limits of what is built

- **Device sync.** It copies messages, pins, profile keys, approved devices, settings (theme, layout, member call
  settings, typing, keep days) and servers over a Noise channel, with no server, relay or third party. Settings and
  removals also travel through the vault. A device is let in only by pairing, a compared 20-digit number or an approved
  device vouching, never by holding the root alone. Removing a server asks *Only this device* or *All my devices*.
  - Both apps must be open on the same network. Guest or office Wi-Fi that isolates devices blocks it.
  - A transfer resumes, but nothing runs in the background on a phone.
  - Files are not copied. Messages carry each file's key and the server still has the file.
  - Synced history is the other device's word, not proved again by MLS once its keys are gone.
- **Replacing the identity** has limits of its own: [Identity](identity.md#limits).
- **Profiles.** No key rotation, per server only, kept in memory and fetched again each launch.
- **Search** does not find a message deleted while this device was away until that page is seen again. It matches CJK text
  only from the start of a token. A saved layout from before the button does not get it in the top bar by itself.

## Built, still to verify

### Device sync

**Tried by hand on two iOS simulators only**: pairing with history, finding each other again by Bonjour after a restart,
the theme following, and removing a server from all devices.

**Not tried on real hardware**: iOS's local network question (the simulator does not ask), Android, and Windows and Linux
discovery. macOS releases are ad-hoc signed, and Apple (TN3179) says the local network permission is unreliable then.

### Replacing the identity and recovery

- Replacing the identity has been **run against a live server on SQLite only**. The server's migration and store are
  untested on PostgreSQL and SQL Server.
- Deleting the cloud copy is untested on real iCloud Keychain and Block Store, and the cloud copy itself has not been
  checked on real accounts.
- The replacement screens have not been tried on a real device.
- Biometric unlock is not yet checked on Android, iOS or Windows hardware.

### Calls outside the app

The shared foundation, macOS, Windows, Linux, iOS and Android are done. The call session describes the whole call and
carries its controls back, and a rejoin keeps the session. A Mac shows the call as a Live Activity (macOS 27.3 and later)
or in the notch or the menu bar, Windows in its notification-area icon, Linux in its tray, an iPhone or iPad as a Live
Activity and an Android phone as a call notification. Still to check, each on its own platform:

- **macOS:** none of it has been tried on a real Mac with a real call yet: hover and clicks on the island, close-to-hide,
  App Nap behaviour and external displays.
- **macOS 27.3:** the Live Activity is built (`MacCallActivity.swift`, the shared `apple/RaindropLiveActivity/` sources
  and a macOS widget extension) and needs Xcode 27.3, since the 27.2 SDK marks ActivityKit unavailable on macOS.
  Unverified on hardware:
  - whether `NSSupportsLiveActivities` is needed on a Mac
  - whether `Button(intent:)` and `Text(timerInterval:)` work in it
  - whether an ad-hoc-signed CI release can load the widget extension (if not, the pill shows)
  - the whole flow with a real call
- **Windows and Linux:** CI builds both runners, but neither has been run.
  Hiding, the tray, its menu, Quit, Explorer restarting, GNOME without the AppIndicator extension and KDE's timer label
  are untested.
- **iOS:** the Live Activity has been built and its Lock Screen view rendered off-screen, but never seen on a device or
  simulator with a real call: starting, updating and ending it, the iOS 17 buttons, the Dynamic Island, swiping the app
  away, and whether updates made while the app is in the background are throttled. Known limits: buttons need iOS 17, an
  activity lasts at most 8 hours, and there is no CallKit green pill. Its extension needs its own App ID (and a profile in
  a release pipeline that signs explicitly).
- **Android:** the call notification (CallStyle, the status bar chip, the Android 16 Live Update), its Mute and Leave, and
  swiping the app away have been built (`flutter build apk --debug` is clean) but never seen on a device or emulator with
  a real call.

See [Background and live calls](background-and-live-calls.md).

## Not implemented yet

### Background and live calls

- **Windows:** Mute and Leave buttons on the taskbar thumbnail (`ITaskbarList3`), and a one-off "still running" notice the
  first time the window is closed.
- **Linux:** a resident freedesktop notification with Mute and Leave, for desktops with no tray.
- **Android:** Settings does not yet show when the person has turned promotion off for the app
  (`canPostPromotedNotifications()`, `ACTION_MANAGE_APP_PROMOTED_NOTIFICATIONS`). Makers' islands (Samsung's Now Bar,
  Xiaomi's Super Island, OPPO's Fluid Cloud) are reached only through Live Updates: no maker SDK exists, and whether a
  maker shows a given app's is up to the maker. There is no Telecom/ConnectionService; the service stays `microphone`, and
  `phoneCall` would need Telecom.

### Voice

- **CallKit / ConnectionService.** A call is started from inside the app and never rings, so it does not appear in the
  phone's own call UI. That would need push to be worth much. [Android and iOS](mobile.md)
- **Push-to-talk.**
- **Camera effects on Windows and Linux.** Those two have no chain between the capturer and the video source to put a
  processor into, so `canUseCameraEffects` is false there and the sheet says so. The effects themselves are already built
  and tested for every target in [RaindropCrypto](../../RaindropCrypto/docs/video-effects.md).
- **Sixty frames a second from an iPhone or iPad's screen.** [Sharing the screen](mobile.md#sharing-the-screen) on iOS
  goes through a broadcast extension, a 50 MB process that hands each frame to the app as a JPEG, and that hop tops out
  around thirty.
- **A hardware codec for screen shares.** 1080p at 60 is software VP8 on most machines. H.264 would be cheap, but the codec
  is pinned for encryption's sake and the frame cryptor would have to be re-read for it first.
  [Voice](voice.md#codecs-and-the-frame-cryptor)
- **A window's sound on macOS and Linux.** macOS has no custom audio source in its WebRTC build short of a fork. Linux's
  capture records everything Raindrop plays too, and needs a change in flutter_webrtc. [Voice](voice.md#screen-sharing)
- **Microphone volume.** The voice library has no input gain on desktop; automatic gain control stands in for it.

### Identity

- Pinned ("verified") identities reach a device only through [device sync](device-sync.md), on a shared network, not
  through the vault.
- A prompt on paired devices when a new one starts pairing.
- Removing a paired device from the device list. [Identity](identity.md#limits)

### Chat

- **Threads.** They do not exist on the server either; they are joint work.
  [Server roadmap](../../RaindropServer/docs/roadmap.md#chat)

### Notifications

- **Opening a Windows toast when the app is not running.** Activation is in-process only, so a toast is opened only while
  the app runs.
- **iOS clear pushes are best effort.** iOS delivers background pushes when it chooses and may skip them, so a channel read
  on another device can leave its notification on an iPhone.
- **Pushes need the server to name a push gateway** that holds the app's credentials. A server that names none is notified
  about only while the app runs. Android also needs a Firebase project at build time, and iPhones a paid Apple Developer
  team (`ios/Flutter/Push.xcconfig`).

### Packaging

- **Store builds for phones.** `release.yml` packages Linux (AppImage/deb/rpm), macOS (dmg), Windows (zip) and Android
  (apk), but there is no `.aab` or TestFlight build. The APK carries the runner's throwaway debug key until the repository
  has the `ANDROID_*` signing secrets, so a newer one only installs after the old one is uninstalled
  ([Android and iOS](mobile.md#android-1)). [CI & releases](ci-and-releases.md)
- **Code signing and notarisation.** CI switches macOS to ad-hoc signing, so released desktop builds are unsigned.
  Until the Mac app is signed by a team it keeps its secrets in the
  [login keychain](identity.md#the-login-keychain-on-released-macs), asks for the password again after an update, and has
  no iCloud backup. Moving to a team signature also has to carry those secrets over.

## Deliberately not planned

- **Web.** The app compiles a Rust crypto core, pins TLS certificates itself and keeps keys in the platform keystore, none
  of which a browser allows.
- **Talking to anything but a Raindrop server.** No bridges, no federation. Each server is its own world, as the
  [server's architecture](../../RaindropServer/docs/architecture-overview.md#the-decentralisation-principle) requires.
- **Falling back to unencrypted messages where encryption is available.** When a server offers `e2ee.delivery.v1` and this
  device is set up, messages go through the group. Plaintext is only for servers that explicitly allow it.
- **Message text in notifications.** Messages are end-to-end encrypted, and a push passes through Apple or Google. A
  notification says who wrote and where.

## Related

- [Voice](voice.md), [Wire format](wire-format.md) and [Crypto](crypto.md) have the fuller context for the gaps above.
