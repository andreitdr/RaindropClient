# Architecture

How the app is put together, and why. What each part does has a page of its own ([index](README.md)).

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
crates/raindrop_window_sound  what is heard of a share, without the call in it, and Windows' default sound devices
crates/raindrop_browsers    which browsers there are, what each is made from, and opening a page in one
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

### Names and platforms

Some types have other names in Swift and Kotlin (`#[uniffi(name = "PageButton")]`), where a `Button` already is
something. What only the system can do is the [`Platform`](../crates/raindrop_app/src/platform.rs) trait, implemented in
Swift, in Kotlin, and in Rust for [Windows and Linux](../apps/desktop/src/platform.rs).

Apple's own symbols are used on Apple. Android and Slint share the drawings in `assets/symbols`, made from Google's
Material Icons by [`tool/symbols`](../tool/symbols/src/main.rs).

`raindrop_system` holds no C code, so a Mac can check it for both systems: `tool/check-system.sh`.

## Where things are

`raindrop_core` is made of these, and each has its page:

| Folder | What it does |
|---|---|
| [`net`](../crates/raindrop_core/src/net) | Every connection to a server: [network layer](network-layer.md), [live updates](live-updates.md) |
| [`storage`](../crates/raindrop_core/src/storage) | The keystore, the encrypted stores, preferences: [storage](storage.md) |
| [`servers`](../crates/raindrop_core/src/servers) | [Connecting](connecting-to-a-server.md), and [sessions](servers-and-sessions.md) |
| [`identity`](../crates/raindrop_core/src/identity), [`person`](../crates/raindrop_core/src/person) | [The person's identity](identity.md), and what they change about it everywhere |
| [`device_sync`](../crates/raindrop_core/src/device_sync) | [The person's devices](device-sync.md) among themselves |
| [`channels`](../crates/raindrop_core/src/channels), [`members`](../crates/raindrop_core/src/members) | [Channels](channels.md), [members](members-presence.md), [roles](roles.md) |
| [`chat`](../crates/raindrop_core/src/chat), [`messages`](../crates/raindrop_core/src/messages) | [Conversations](messages-chat.md), and each channel's [encryption](crypto.md) |
| [`files`](../crates/raindrop_core/src/files) | [Attachments](attachments.md) |
| [`notifications`](../crates/raindrop_core/src/notifications) | What is unread and muted, and [pushes](notifications.md) |
| [`voice`](../crates/raindrop_core/src/voice) | [Calls](voice.md) |
| [`look`](../crates/raindrop_core/src/look), [`layout`](../crates/raindrop_core/src/layout) | [Themes](theming.md), and the [main view](layout.md) |

[`Raindrop`](../crates/raindrop_core/src/app.rs) holds them together: the app without a screen. It keeps one `Server` for each
in the list, whichever one is shown. An `OpenServer` lasts as long as its session, and everything that follows the server
belongs to it and stops with it. So nothing carries over from one session to the next.

**Three rules** that most of it depends on:

- **An event is a notification, not the truth.** A server replays nothing. So whoever follows events also reads again when
  told to, and begins to follow before the first read ([live updates](live-updates.md)).
- **Messages are read oldest first**, whichever channel is open. The key of a skipped message is gone for good
  ([messages](messages-chat.md#messages-are-read-oldest-first)).
- **Nothing the vault says erases messages unasked**, because a stolen device can write to it too
  ([device sync](device-sync.md#nothing-is-erased-without-asking)).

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

**Avatars** name a picture, and a UI asks for it with `Client.picture`. Another picture has another name, so what a UI has once
is never out of date.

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

On Linux WebRTC also brings a C++ library of its own. The engine uses that one alone, for our C++ too, and leaves the
system's out (`link-cplusplus` in its `Cargo.toml`). With both, an error that one throws is not caught by the other, and ends
the program.

The engine must not need a library that a system lacks. On Android its own C++ is linked in
([`.cargo/config.toml`](../.cargo/config.toml)), and the Gradle build stops when a library asks for one that neither
Android nor the app has.

### Who takes the pictures

| | Camera | Screen | Where sound comes out |
|---|---|---|---|
| macOS | [`CameraFilmer`](../apps/apple/Raindrop/Calls/CameraFilmer.swift) (AVFoundation) | [`ScreenFilmer`](../apps/apple/Raindrop/Calls/ScreenFilmer.swift) (ScreenCaptureKit) | The engine |
| iOS | The same | From 27.2 on ScreenCaptureKit, before that a [broadcast extension](../apps/apple/RaindropBroadcast/SampleHandler.swift), which hands each picture to the app through a socket in their shared folder | [`CallSound`](../apps/apple/Raindrop/Calls/CallSound.swift) |
| Android | [`CameraFilmer`](../apps/android/app/src/main/kotlin/com/raindrop/client/calls/CameraFilmer.kt) (CameraX) | [`ScreenFilmer`](../apps/android/app/src/main/kotlin/com/raindrop/client/calls/ScreenFilmer.kt) (MediaProjection) | [`CallSound`](../apps/android/app/src/main/kotlin/com/raindrop/client/calls/CallSound.kt) |
| Windows, Linux | [The engine](../crates/raindrop_media/src/capture) (WebRTC's) | The engine; a share's sound is [`raindrop_window_sound`](../crates/raindrop_window_sound/src/lib.rs) | The engine |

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
| Windows, Linux | Slint's `ListView`, which keeps its place when rows are added above it, but not at its very top. There [`chat.slint`](../apps/desktop/ui/chat.slint) puts the message that was read back into its place |
