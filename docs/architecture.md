# Architecture

How the Rust client is put together, and why. This page is about the parts that exist; the rest is in the
[parity checklist](parity.md) until it is built.

```
crates/raindrop_proto       every call and message of ../RaindropProto, generated and committed
crates/raindrop_core        everything that is not drawing
crates/raindrop_media_api   what the app and the call engine say to each other
crates/raindrop_media       the call engine: LiveKit and WebRTC
crates/raindrop_ffi         the core for Swift and Kotlin (UniFFI)
crates/raindrop_testing     throwaway servers for tests, never part of the app
apps/apple                  SwiftUI, for macOS and iOS
apps/android                Jetpack Compose
apps/desktop                Slint, for Windows and Linux
```

RaindropCrypto is used directly, from `../RaindropCrypto`.

## One core, four UIs

Wording, sorting, permissions and state live in the core. A UI draws what the core hands it and passes on what the
person does, so a rule is written and tested once.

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

## What follows the person

[`Follower`](../crates/raindrop_core/src/servers/follower.rs) carries settings between the person's devices in the vault:
themes, the main view's [layout](../crates/raindrop_core/src/layout), how members sound in calls, typing, and how long
messages are kept. The table at its top names them.

**Nothing the vault says erases messages here unasked**, because a stolen device can write to it too. A server removed on
another device, and a shorter time to keep messages, are a `Question` that this device's person answers.

Colours are worked out in [`look`](../crates/raindrop_core/src/look) from a theme's seven, the same for every UI. The
themes are the JSON files in `assets/themes`, in the format the Flutter client wrote.

## Tests against real servers

`tool/test-server.sh` builds `../RaindropServer` into `target/test-server`. Tests that need one start their own, with an
empty database, and skip themselves when it is not built. The call tests need `livekit-server` on the PATH.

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
