# Architecture

How the Rust client is put together, and why. This page is about the parts that exist; the rest is in the
[parity checklist](parity.md) until it is built.

```
crates/raindrop_proto       every call and message of ../RaindropProto, generated and committed
crates/raindrop_core        the app without a screen: servers, encryption, storage, the person
crates/raindrop_app         what every screen shows and does, for the UIs to draw
crates/raindrop_media_api   what the app and the call engine say to each other
crates/raindrop_media       the call engine: LiveKit and WebRTC
crates/raindrop_ffi         raindrop_app as a library for Swift and Kotlin (UniFFI)
crates/raindrop_bindgen     writes the Swift and Kotlin that call it
crates/raindrop_system      Windows and Linux: the keystore, Windows Hello, notifications, and playing sounds and videos
crates/raindrop_discovery   finding devices on the network, for Windows, Linux and Android
crates/raindrop_testing     throwaway servers for tests, never part of the app
crates/raindrop_company     such a server with Bob on it, to look at the UIs with
apps/apple                  SwiftUI, for macOS and iOS
apps/android                Jetpack Compose
apps/desktop                Slint, for Windows and Linux
```

RaindropCrypto is used directly, from `../RaindropCrypto`.

## One core, three UIs

Wording, sorting, permissions, navigation and state live in Rust. A UI draws what it is handed and passes on what the
person does, so a rule is written and tested once.

### Pages

Most screens are a [`Page`](../crates/raindrop_app/src/page.rs): a title, sections of rows (text, fields, switches,
links, codes and so on), an error and buttons. Each UI has **one** renderer for all of them:

| UI | Pages | Settings | Dialogs |
|---|---|---|---|
| Apple | [`PageView`](../apps/apple/Raindrop/Pages/PageView.swift) | [`SettingsView`](../apps/apple/Raindrop/Pages/SettingsView.swift) | [`Dialogs`](../apps/apple/Raindrop/Pages/Dialogs.swift) |
| Android | [`PageView`](../apps/android/app/src/main/kotlin/com/raindrop/client/pages/PageView.kt) | [`SettingsView`](../apps/android/app/src/main/kotlin/com/raindrop/client/pages/SettingsView.kt) | [`DialogView`](../apps/android/app/src/main/kotlin/com/raindrop/client/pages/DialogView.kt) |
| Windows, Linux | [`page.slint`](../apps/desktop/ui/page.slint) | [`settings.slint`](../apps/desktop/ui/settings.slint) | `page.slint` |

So a new screen, or another button on one, is Rust alone. A new *kind* of row is drawn three times, and the compiler
names each place that lacks it.

A screen is an async function ([`screens`](../crates/raindrop_app/src/screens)). It shows a page, waits for a button and
goes on, so a flow of five steps reads from top to bottom:

```rust
let Some(typed) = Prompt::new("Pair a device", "Pairing code", "Continue").ask(&app).await else { return };
```

- `ui.ask(page)` shows a page and waits for a button. A button counts only while the screen waits, so nothing can be
  pressed twice.
- `ui.work(future)` shows the page busy meanwhile. `app.through(future)` runs something to its end even when the screen
  is closed, for what must not stop half way.
- `app.dialog`, `app.page`, `app.confirm`, `app.say` and `app.tell` put something over the window. The layers are a
  cover instead of the main view, pages, dialogs, and a notice at the foot.

A UI subscribes with one `Listener` that hears only *that* something changed, and then reads the `Window`, `Home` or
`Page` again. What it keeps itself is the text in a field, which it reports with every letter.

Settings are beside the list of them from 840 px, and one page after another below that. A UI says how wide its window
is (`set_width`), and Rust decides.

### The main view and its toolbars

Panes and toolbars are the person's own to arrange ([layout](layout.md)). Rust reads their layout and hands out
`Bars`: the buttons for the rail's foot, the person's own panel, the head of a conversation, and the call's bar in a
narrow window. A UI draws those lists and passes on which was pressed (`press_tool`). So a new toolbar button is an entry
in [`tools.rs`](../crates/raindrop_app/src/voice/tools.rs) and [`layout`](../crates/raindrop_core/src/layout),
and nothing in a UI.

The layout editor is a page with a row of its own: a draft of the panes, and `LayoutRules`, which say while something is
dragged whether it may go there. The UI draws the real panes with handles over them.

### Outside the window

`App::outside()` says what there is to show without a window: the call as a glance shows it, whether the app goes on when
the window is closed, and whether it is unlocked. A locked app's call has no name.

| | The call | Closing the window |
|---|---|---|
| macOS | A Live Activity from 27.3 on, else an island at the notch, else the menu bar ([`Outside`](../apps/apple/Raindrop/Outside)) | [`MacShell`](../apps/apple/Raindrop/Outside/MacShell.swift) keeps the app in the menu bar, and awake |
| iOS | The same Live Activity, drawn by an [extension](../apps/apple/RaindropLiveActivity) | — |
| Android | The notification of [`CallService`](../apps/android/app/src/main/kotlin/com/raindrop/client/calls/CallService.kt), as a call that Android 16 shows in the status bar | Swiping the app away ends the call |
| Windows, Linux | The [tray](../apps/desktop/src/tray.rs) | It goes on in the tray, where there is one |

A Live Activity's buttons run in the app, whichever process drew them, and press the same tools as the window's.

### Names and platforms

Some types have other names in Swift and Kotlin (`#[uniffi(name = "PageButton")]`), where a `Button` already is
something. What only the system can do is the [`Platform`](../crates/raindrop_app/src/platform.rs) trait, implemented in
Swift, in Kotlin, and in Rust for [Windows and Linux](../apps/desktop/src/platform.rs).

Apple's own symbols are used on Apple. Android and Slint share the drawings in `assets/symbols`, made from Google's
Material Icons by [`tool/symbols`](../tool/symbols/src/main.rs).

`raindrop_system` holds no C code, so a Mac can check it for both systems: `tool/check-system.sh`.

## Connections

[`net`](../crates/raindrop_core/src/net) opens every connection to a server.

- **One TLS check** ([`tls.rs`](../crates/raindrop_core/src/net/tls.rs)). The system's own trust comes first. Where it
  fails, the certificate has to be the pinned one, or is recorded when nothing is pinned yet. `Pinner::refused` tells
  a refused certificate from a server that cannot be reached.
- **gRPC** ([`channel.rs`](../crates/raindrop_core/src/net/channel.rs)). `ServerChannel` connects when first used and
  again after a drop. `call` puts a deadline on a call and turns any failure into an
  [`ApiError`](../crates/raindrop_core/src/error.rs), whose `code` is the server's or this client's own
  `certificate_mismatch` and `network_error`.
- **A call's signalling** ([`socket.rs`](../crates/raindrop_core/src/net/socket.rs)) is a web socket, because the
  protocol is LiveKit's own. It gets the same check, and is refused without TLS.

Android has no checker that works without Java, so there the trusted certificates are read from the system's folders.

Every call a server answers with one message is a method of [`Api`](../crates/raindrop_core/src/net/api.rs), named as
in RaindropProto. A new call there is one line in its list.

## What is kept, and where

[`storage`](../crates/raindrop_core/src/storage) has three places:

| Place | What |
|---|---|
| The system's keystore (`Keystore`, implemented per platform) | The identity (`client.*`), and each server's pins, session and store key (`server.<id>.*`) |
| One SQLCipher file per server (`CryptoStores`) | Private keys, groups and decrypted messages. Its key is only in the keystore. |
| `preferences.json` (`Preferences`) | Settings and lists that are no secret |

A Mac app signed without a team is refused the keychain that secrets normally go to. `SingleItem` keeps them all in
one item of the login keychain instead, so an update asks for the person's password once and not a dozen times.

## The person

[`identity`](../crates/raindrop_core/src/identity) holds the one identity: a root secret from which every server
account is derived. [`IdentityKeeper`](../crates/raindrop_core/src/identity/keeper.rs) is the only way to change it, one
change at a time. [`sign_in`](../crates/raindrop_core/src/servers/sign_in.rs) signs this device in to a server with its
own key. The [vault](../crates/raindrop_core/src/identity/vault.rs) carries servers, devices and settings between the
person's devices. Two devices compare it byte for byte, so the order of its fields is part of the format:
`crates/raindrop_core/tests/samples/vaults.jsonl` was written by the Flutter client and must stay reproducible.

## A server, from its address to a session

| Step | Where |
|---|---|
| Reach it, find the person's account there, sign in, list it, or give up without a trace | [`Connecting`](../crates/raindrop_core/src/servers/connect.rs) |
| Open its session at every start: the stored one, else a new one with the device's key | [`Sessions`](../crates/raindrop_core/src/servers/session.rs) |
| Agree with the server that this device is the person's | [`device`](../crates/raindrop_core/src/servers/device.rs) |
| Bring the vault up to date on both sides | [`VaultKeeper`](../crates/raindrop_core/src/servers/vault_keeper.rs) |
| Take it off this device and erase what was kept | [`ServerList`](../crates/raindrop_core/src/servers/list.rs) |

Every server is pinned to the certificate it showed first, **also when the system trusts that certificate**. The pin is
only asked where the system's trust fails, so a renewed certificate from an authority is still accepted. Without the
pin, a server with such a certificate would accept one that anybody made themselves on every connection, not just the
first.

Opening, adding and erasing one server take turns on one lock per server, so they never cross.

A new device is paired through a server both can reach ([`pairing`](../crates/raindrop_core/src/servers/pairing.rs)).
What protects the exchange is the code on the new device's screen, which that server never sees.

## The running app

[`Raindrop`](../crates/raindrop_core/src/app.rs) is the app without a screen. It keeps one
[`Server`](../crates/raindrop_core/src/servers/server.rs) for each server in the list, whichever one is shown:

| The server is | When | What ends it |
|---|---|---|
| Open | It has a session | The session ends, here or elsewhere: a new one is opened with the device's key |
| Failed | It could not be reached | *Try again* |
| Signed out | It answered, and only the person can help | What they supply, or the end of a recovery wait |

An [`OpenServer`](../crates/raindrop_core/src/servers/open.rs) lasts as long as its session. Everything that follows the
server belongs to it and stops with it, so nothing carries over from one session to the next.

**Events are notifications, not the truth.** [`EventStream`](../crates/raindrop_core/src/net/events.rs) keeps one stream
per server open, and the server replays nothing. So a feature follows `Updates`, which gives it each event, and
`Resync` whenever it has to read again: after every `ready`, when it fell behind, and now and then while the stream is
down. Make the `Updates` before the first read, so that nothing falls between the two.

A stream is hidden until the person opens the server in this run: it hears everything and does not show them online. A
server without `notifications.v1` may not take that change on an open stream, so there the stream is opened again.

When a server shows another certificate while the app runs, the change is followed only if the server's pinned key
signed it, as at a start. Otherwise the stream keeps trying and the session stays as it was.

## Channels and conversations

What an open server shows is not a page: it changes all the time, and a conversation has no end. So it has views of its
own, which work like pages otherwise. A UI subscribes, hears that something changed, and reads again.

| View | What it shows | From the core |
|---|---|---|
| [`ServerView`](../crates/raindrop_app/src/server/mod.rs) | The list of channels, the members, and what is between them | [`Channels`](../crates/raindrop_core/src/channels/mod.rs), [`members`](../crates/raindrop_core/src/members/mod.rs) |
| [`ChatView`](../crates/raindrop_app/src/chat/mod.rs) | One channel: head, messages, files, the place to write | [`Chat`](../crates/raindrop_core/src/chat/mod.rs) |

Search, pins and the edits of a message are pages again, with the look `Panel`.

**The rows of a conversation** are a list of marks: an id, and a version that changes when the row does. A UI compares
marks, and asks for a row only as it draws it. That is also when the row's pictures are fetched, so a long history costs
nothing until somebody looks at it. The place to write works the other way round: the UI has the text and reports it with
every letter, and takes over the core's only when its `version` changes, as after a name is completed.

What is written and not sent is kept for each channel while the app runs.

**Messages are read oldest first**, whichever channel is open. The key of a skipped message is gone for good, so
[`Groups`](../crates/raindrop_core/src/messages/groups/mod.rs) reads what was missed before anything newer. It joins each
channel's encryption, repairs it, and holds back what comes under a changed identity until the person has decided. A
message that cannot be proven to be its author's is not shown.

**Files** ([`files`](../crates/raindrop_core/src/files/mod.rs)) are encrypted here, each with its own key. A file has to be
what its name says, by its first bytes, before it is sent, shown, played or saved. What is opened lies readable in
`cache/opened`, which is emptied at every start.

| UI | Sounds and videos |
|---|---|
| Apple | AVFoundation |
| Android | Media3 |
| Windows | The system's `MediaPlayer` ([`windows.rs`](../crates/raindrop_system/src/player/windows.rs)) |
| Linux | libmpv, loaded when it is first needed ([`mpv.rs`](../crates/raindrop_system/src/player/mpv.rs)). A Mac with mpv from Homebrew plays through it too, so this can be tried there. |

On Windows and Linux the player hands over one picture after another, and Slint draws them. libmpv is told to read
nothing but the file itself, as it comes from somebody else.

## Members, and what is told of messages

[`members`](../crates/raindrop_core/src/members/mod.rs) has the roster, profiles, roles, moderation and reports. Their
screens are pages, but for the member list. A profile's picture and line are sealed under a key that others learn from
the person's messages, so whoever has not read one sees the first letter of the name. Avatars name a picture, and a UI
asks for it with `Client.picture`: another picture has another name.

**What is unread and muted** is kept by the server, so all of the person's devices agree
([`notifications`](../crates/raindrop_core/src/notifications/mod.rs)). A message counts as read once it was looked at
for 700 ms: the app is in front (`Client.set_in_front`), nothing covers the conversation, and its newest message is in
view.

**A notification** says who wrote and where, and never what. [`raindrop_app`](../crates/raindrop_app/src/notifications.rs)
decides what is told, and the system's part is behind `Platform`:

| System | Shown by | Pushed to while it does not run |
|---|---|---|
| macOS | [`Notifications.swift`](../apps/apple/Raindrop/Core/Notifications.swift) | No |
| iOS | The same | [`NotificationService`](../apps/apple/RaindropNotificationService/NotificationService.swift), an extension |
| Android | [`Notifications.kt`](../apps/android/app/src/main/kotlin/com/raindrop/client/core/Notifications.kt) | [`PushListener`](../apps/android/app/src/main/kotlin/com/raindrop/client/core/Pushes.kt) |
| Windows, Linux | [`raindrop_system`](../crates/raindrop_system/src/notifications.rs): toasts, and D-Bus | No |

**A push** is sealed by the server under a key that only this phone has, and goes through the gateway that the server
names ([`push`](../crates/raindrop_core/src/notifications/push.rs)). What opens it runs without the app, so the key and
the server's name are kept where it finds them, in the keychain or encrypted under one from Android's keystore.

Who builds the app decides whether it receives pushes:

| For | Give |
|---|---|
| iOS | `RAINDROP_IOS_PUSH = YES` in `apps/apple/Config/Push.local.xcconfig`, which needs a team in the paid Apple Developer Program |
| Android | The Gradle properties `raindrop.fcm.projectId`, `appId`, `apiKey` and `senderId`, or `RAINDROP_FCM_PROJECTID` and so on in the environment |

Android's Firebase library stays at 25.0: from 25.1 on it registers phones by installation ids, and the push gateway
sends to tokens.

## What follows the person

[`Follower`](../crates/raindrop_core/src/servers/follower.rs) carries settings between the person's devices in the vault:
themes, the main view's [layout](../crates/raindrop_core/src/layout), how members sound in calls, typing, and how long
messages are kept. The table at its top names them.

**Nothing the vault says erases messages here unasked**, because a stolen device can write to it too. A server removed on
another device, and a shorter time to keep messages, are a `Question` that this device's person answers.

Colours are worked out in [`look`](../crates/raindrop_core/src/look) from a theme's seven, the same for every UI. The
themes are the JSON files in `assets/themes`, in the format the Flutter client wrote.

## The person's own devices

[`device_sync`](../crates/raindrop_core/src/device_sync) keeps them the same: message history, servers and settings go
straight from one to the other over the network they share. What it does, and why, is in [device-sync](device-sync.md).

| File | What is in it |
|---|---|
| `mod.rs` | `DeviceSync`: when this device is on the network, whom it dials, and whom it lets in. `status()` is what the screens show |
| `peers.rs` | The list of devices that are approved, removed or were given a ticket, and what other devices say of theirs |
| `link.rs` | One connection: TCP, with RaindropCrypto's Noise channel on it |
| `session.rs` | The conversation of two devices over it |
| `meeting.rs` | This device as such a conversation sees it. Once the identity changes, every answer is "closed" |
| `finding.rs` | What was found on the network, and how often each address is worth a try |
| `number.rs` | The number that the person compares on two screens |

What came from another device is told as an `Arrival`, a second after it did, so open conversations and profiles read
again. Whoever changes whom this device trusts goes through `DeviceSync::change`, which cuts connections off before
anything is saved.

**Finding devices** is the system's on Apple (Bonjour's C interface, in
[`Discovery.swift`](../apps/apple/Raindrop/Core/Discovery.swift)). Elsewhere the app speaks multicast DNS itself
([`raindrop_discovery`](../crates/raindrop_discovery/src/lib.rs)), because Android has another way on most of its
versions and Linux needs a service that may not run. The service type is in the Apple app's `Info.plist` too, as those
systems answer only for types that an app lists there.

### A device that is lost, or stolen

| Where | What it does |
|---|---|
| [`servers/lost_device.rs`](../crates/raindrop_core/src/servers/lost_device.rs) | *I lost a device*: signs it out of each server, then gives each the new authenticator. What could not be reached is kept in the preferences and done when the server next opens |
| [`identity/replacement.rs`](../crates/raindrop_core/src/identity/replacement.rs) | The journal of a replacement, in the keystore. It is written before this device takes the new identity on, and its old secrets go once no server is waiting |
| [`servers/replacer.rs`](../crates/raindrop_core/src/servers/replacer.rs) | Replaces the identity on one server. `Sessions` runs it in the place of signing in, as long as the journal says that the server is pending |
| [`person/`](../crates/raindrop_core/src/person) | What the screens start: `lost.rs`, `replacing.rs`, and the copy in the person's cloud (`cloud.rs`) |

An answer may get lost: the server has the new identity and this device does not know. That is why the next device key is
staged beside the old one, and each try signs in with it first.

**The copy in the cloud** is one entry that `Platform::write_cloud` keeps: a synchronizable keychain item on an iPhone,
Block Store on Android. A Mac has none, because an app without a signature from Apple only gets the login keychain, which
iCloud does not carry. What is in it, and when it is written again, is in [identity](identity.md#cloud-backup).

**The emergency kit** is a PDF that [`kit.rs`](../crates/raindrop_app/src/kit.rs) writes by hand: one page, in the
typeface every reader of PDFs has. The words are only ever in memory, and on a phone in a file until the system has its
copy. That file is where opened attachments are, which is emptied whenever the app starts.

## Tests against real servers

`tool/test-server.sh` builds `../RaindropServer` into `target/test-server`. Tests that need one start their own, with an
empty database, and skip themselves when it is not built. The call tests need `livekit-server` on the PATH.
`cargo run -p raindrop_company` runs one to try the apps with, where Bob greets whoever writes in #general, and answers
whatever ends in a question mark five seconds later, which is long enough to look away. The walks below talk to him.
`cargo run -p raindrop_company phone 127.0.0.1:5001` is another device of the person who tries the app, and `desk` one
that pairs a new device: [`main.rs`](../crates/raindrop_company/src/main.rs) says how to talk to them.

**Screens** are tested without a UI in [`raindrop_app`](../crates/raindrop_app/src/tests.rs): several devices of one
person, each pressing buttons by their labels. Each UI then has a walk that goes from the first start through the
settings and saves pictures to the folder in `RAINDROP_PICTURES`:

| UI | How |
|---|---|
| Windows, Linux | `cargo test -p raindrop_desktop`, without a window, through what a screen reader sees |
| macOS | `xcodebuild test -scheme Raindrop`, in a window that is never on the screen |
| iOS | The same with `-scheme RaindropPhone`, inside the app in a simulator |

The two on Apple need a server's address in `RAINDROP_TEST_SERVER`, and a stand-in for the system keeps their secrets in
memory. With the code that `raindrop_company walk` prints in `RAINDROP_TEST_PAIRING` they pair that device, and the
iPhone finds it again on the network. `RAINDROP_TEST_CALL` names a server where Bob sits in a call
(`raindrop_company call`), for a walk of its own, whose pictures go to `RAINDROP_CALL_PICTURES`. No walk opens a camera,
the microphone or a speaker. Give the variables to `xcodebuild` as `TEST_RUNNER_RAINDROP_…`.

Android has no walk. `./gradlew lintDebug` finds what the compiler does not, such as calls that older phones lack. It
always names the Firebase library that is kept back, so it fails on that alone.

## The call engine is a library of its own

LiveKit brings BoringSSL. The encrypted store brings OpenSSL on Windows, Linux and Android. In one binary the two
corrupt each other's memory ([livekit/rust-sdks#1187](https://github.com/livekit/rust-sdks/issues/1187)). So:

| Platform | How the engine gets into the app |
|---|---|
| Windows, Linux, Android | `raindrop_media` is a shared library, loaded when the first call starts |
| macOS, iOS | Linked in (`linked-media`): the store uses Apple's own cryptography there |

On Windows the engine is also built differently: libwebrtc comes with Microsoft's C runtime linked in, and the ready-made
Skia that Slint draws with needs the ordinary one. So the engine has flags of its own
([`windows.toml`](../crates/raindrop_media/windows.toml)), and the app ships the runtime's files beside it.

Both go through the same small C interface ([`raindrop_media_api`](../crates/raindrop_media_api/src/lib.rs)):
commands and events as JSON, with an optional run of bytes beside them. The engine opens no connection to a server
itself. It asks the core for one, so the pin above holds for calls too.

`crates/raindrop_core/tests/call_beside_the_store.rs` makes two calls while the store is busy in the same process.

The engine must not need a library that a system lacks. On Android its own C++ is linked in
([`.cargo/config.toml`](../.cargo/config.toml)), and the Gradle build stops when a library asks for one that neither
Android nor the app has.

### Who takes the pictures

| | Camera | Screen | Where sound comes out |
|---|---|---|---|
| macOS | [`CameraFilmer`](../apps/apple/Raindrop/Calls/CameraFilmer.swift) (AVFoundation) | [`ScreenFilmer`](../apps/apple/Raindrop/Calls/ScreenFilmer.swift) (ScreenCaptureKit) | The engine |
| iOS | The same | A [broadcast extension](../apps/apple/RaindropBroadcast/SampleHandler.swift), which hands each picture to the app through a socket in their shared folder | [`CallSound`](../apps/apple/Raindrop/Calls/CallSound.swift) |
| Android | [`CameraFilmer`](../apps/android/app/src/main/kotlin/com/raindrop/client/calls/CameraFilmer.kt) (CameraX) | [`ScreenFilmer`](../apps/android/app/src/main/kotlin/com/raindrop/client/calls/ScreenFilmer.kt) (MediaProjection) | [`CallSound`](../apps/android/app/src/main/kotlin/com/raindrop/client/calls/CallSound.kt) |
| Windows, Linux | [The engine](../crates/raindrop_media/src/capture) (WebRTC's) | The engine; a window's sound on Windows 11 is [`raindrop_window_sound`](../crates/raindrop_window_sound/src/lib.rs) | The engine |

The core asks for them through one trait ([`Capture`](../crates/raindrop_core/src/voice/capture.rs), for the apps
[`CallSystem`](../crates/raindrop_app/src/voice/system.rs)) and passes every picture on to the engine, which encrypts it.
An extension or a service never sees the network. The engine opens the microphone and the speakers itself.

Pictures to be seen come back as feeds. A UI says where one is drawn and how large that is
([`feed.rs`](../crates/raindrop_app/src/voice/feed.rs)), and gets pictures of about that size on the engine's own
threads. How large the largest place is goes to the media server, which then sends no better version than that.

On Android a [service](../apps/android/app/src/main/kotlin/com/raindrop/client/calls/CallService.kt) with a notification
keeps the call going while the app is not on the screen. The system hands out the screen only while it runs.

### What the engine has to do itself

- **The key's slot.** LiveKit fills slot 0 and starts every new track on it. The engine puts a random key there and
  moves each track to the right slot after publishing it, so a track that was missed is heard by nobody.
- **The versions of a picture.** For some sizes LiveKit's default smaller version is as large as the whole, so the
  versions are always stated.
- **The size to receive.** Nothing picks it for us: the UI says how large a tile is.

## Lists that keep their place

A conversation is read from its newest end, and older messages arrive above it. Nothing on screen may move then.

| UI | How |
|---|---|
| Apple | [`TimelineList`](../apps/apple/Raindrop/Timeline/TimelineList.swift), a list of our own that measures from the newest end. SwiftUI's own lists guess at row heights. |
| Android | `LazyColumn` with `reverseLayout` |
| Windows, Linux | Slint's `ListView`, which keeps its place when rows are added above it |
