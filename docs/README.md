# RaindropClient documentation

RaindropClient is the Flutter app for Raindrop, a decentralised, self-hosted chat platform. One install connects
to one or more independent [Raindrop servers](../../RaindropServer/docs/README.md). Each server is identified by
its own address and pinned certificate, and holds a separate account id (a GUID) for the person.

Each page here covers one area of the app as it is today. If you are new to the codebase, start with the
[Architecture overview](architecture-overview.md). The [Roadmap](roadmap.md) lists what is and is not built yet.

## The Raindrop projects

Raindrop is four repositories, checked out side by side in one folder:

| Project | What it is | Its docs |
|---|---|---|
| **RaindropClient** (this one) | The Flutter app for macOS, Windows, Linux, iOS and Android | you are here |
| [RaindropServer](../../RaindropServer/README.md) | The self-hosted .NET backend. This app is its only client, so `lib/core/network/` must track its API exactly | [docs](../../RaindropServer/docs/README.md) |
| [RaindropCrypto](../../RaindropCrypto/README.md) | The Rust end-to-end encryption core (MLS over OpenMLS), and the camera effects. The app compiles it in and is its only caller | [docs](../../RaindropCrypto/docs/README.md), [this app's side](crypto.md) |
| [RaindropProto](../../RaindropProto/README.md) | The wire protocol: the gRPC services and protobuf messages the app and the server share | [docs](../../RaindropProto/docs/README.md), [this app's side](network-layer.md) |

The app does not compile without RaindropCrypto beside it, because `native/raindrop_crypto_builder` builds
`../RaindropCrypto` during `flutter build`. RaindropProto is needed only to regenerate the Dart code made from it,
which is committed here.

## Contents

### Getting started

- [Architecture overview](architecture-overview.md): how the code is split up, how state is managed and how the
  app starts.
  - [`core/` and `features/`](architecture-overview.md#core-and-features)
  - [State management](architecture-overview.md#state-management)
- [Connecting to a server](connecting-to-a-server.md): `ConnectServerFlow`, from a typed address to a pinned
  fingerprint and a session signed in with the device key.
  - [Step 1: the address](connecting-to-a-server.md#step-1-the-address)
  - [Step 2: signing this device in](connecting-to-a-server.md#step-2-signing-this-device-in)
- [Servers & sessions](servers-and-sessions.md): the local server list, `ServerSession`, restoring a session at a
  cold start and signing in again.
  - [The server list](servers-and-sessions.md#the-server-list)
  - [The live connection](servers-and-sessions.md#serversession-and-serversessioncontroller-the-live-connection)
  - [Leaving or removing a server](servers-and-sessions.md#leaving-or-removing-a-server)

### Accounts and devices

- [Identity, devices & signing in](identity.md): the one identity behind every account, with no passwords.
  - [Unlocking](identity.md#unlocking)
  - [The vault](identity.md#the-vault)
  - [Pairing a device](identity.md#pairing-a-device)
  - [Recovery words](identity.md#recovery-words)
  - [Authenticator](identity.md#authenticator)
  - [I lost a device](identity.md#i-lost-a-device)
  - [Replacing the identity](identity.md#replacing-the-identity)
- [Device sync](device-sync.md): how a person's devices get each other's message history by talking directly on
  the same network, and how their settings follow.
  - [Who is let in](device-sync.md#who-is-let-in)
  - [Settings that follow](device-sync.md#settings-that-follow)
  - [Removing a server](device-sync.md#removing-a-server) from all devices
  - [Platform notes](device-sync.md#platform-notes)
  - [Limits](device-sync.md#limits)

### Features

- [Channels](channels.md): the channel list and the sidebar that draws it.
  - [Creating, renaming and deleting](channels.md#creating-renaming-and-deleting)
  - [Order, categories and topics](channels.md#order-categories-and-topics)
  - [Direct messages](channels.md#direct-messages)
- [Messages & chat](messages-chat.md): a channel's conversation, from `ChatController` to what can be done to a
  message.
  - [The timeline](messages-chat.md#the-timeline): pushed messages, optimistic send, history paging, marking read
    and jumping to a message
  - [End-to-end encryption](messages-chat.md#end-to-end-encryption)
  - [Editing, replying and reacting](messages-chat.md#editing-replying-and-reacting)
  - [Deleting a message](messages-chat.md#deleting-a-message) and
    [tombstones](messages-chat.md#deletion-tombstones)
  - [Pinned messages](messages-chat.md#pinned-messages)
  - [Mentions](messages-chat.md#mentions) and [typing](messages-chat.md#typing)
  - [Disappearing messages](messages-chat.md#disappearing-messages)
  - [Searching](messages-chat.md#searching) on the device
- [Attachments](attachments.md): end-to-end encrypted files and the server's rules for them.
  - [Sending](attachments.md#sending): picking, dropping, streamed uploads and thumbnails
  - [Receiving](attachments.md#receiving): image, video and audio previews, and saving
  - [Content check](attachments.md#content-check)
  - [What stays on disk](attachments.md#on-disk-attachmentcache)
- [Members & presence](members-presence.md): the member list, who is online, and moderating members.
  - [The roster](members-presence.md#the-roster)
  - [Profiles](members-presence.md#profiles): a picture and an about line
  - [Removing a member](members-presence.md#removing-a-member)
  - [Reported messages](members-presence.md#reported-messages)
- [Roles](roles.md): editing roles and their permissions, and giving them to members.
  - [The server's permission list](roles.md#the-permission-list-comes-from-the-server)
  - [Screens](roles.md#screens)
  - [Roles from the member list](roles.md#roles-from-the-member-list)
- [Voice](voice.md): voice channels, the LiveKit engine and its certificate pinning.
  - [End-to-end encrypted calls](voice.md#end-to-end-encrypted-calls)
  - [Camera](voice.md#camera) and [camera effects](voice.md#camera-effects)
  - [Screen sharing](voice.md#screen-sharing)
  - [Joining and following a call](voice.md#joining-and-following-a-call)
  - [Mute and deafen](voice.md#mute-and-deafen)
  - [Volume](voice.md#volume), per member
  - [The member menu](voice.md#member-menu), with mute for everyone
- [Background and live calls](background-and-live-calls.md): showing the ongoing call outside the app, and running
  with the window closed.
  - [What exists on every platform](background-and-live-calls.md#what-exists-on-every-platform)
  - [On a Mac](background-and-live-calls.md#on-a-mac): a Live Activity from macOS 27.3, otherwise the notch or the
    menu bar
  - [On Windows](background-and-live-calls.md#on-windows): the notification-area icon
  - [On Linux](background-and-live-calls.md#on-linux): the tray
  - [On an iPhone or iPad](background-and-live-calls.md#on-an-iphone-or-ipad): a Live Activity
  - [On Android](background-and-live-calls.md#on-android): the call notification
- [Notifications](notifications.md): how the app tells a person about new messages, and what it leaves out.
  - [Unread and muted](notifications.md#unread-and-muted), with **Mark as read**
  - [Notifications while the app runs](notifications.md#notifications-while-the-app-runs), through
    `NotificationHost`
  - [Phone pushes](notifications.md#phone-pushes), through the push gateway each server names
  - [Building with pushes](notifications.md#building-with-pushes)

### Interface

- [Layout](layout.md): the main view the user can rearrange, with its panes, slots and buttons.
  - [The model](layout.md#the-model)
  - [The file](layout.md#the-file)
  - [The editor](layout.md#the-editor)
  - [Adding a button or a slot](layout.md#adding-a-button-or-a-slot)
- [Theming](theming.md): how the app looks and where its colors come from.
  - [The look](theming.md#the-look)
  - [`AppSurfaces`](theming.md#appsurfaces-what-things-are-painted-on)
  - [Themes](theming.md#themes): `AppThemeDefinition`, the two built-in themes, custom themes and choosing one
- [Settings](settings.md): the settings pages, what each holds and how it is opened.
  - [Device settings](settings.md#devicesettingsscreen): theme, layout, chat, voice & video, background, and the
    servers on this device
  - [Identity & devices](settings.md#identitysettingsscreen)
  - [Server settings](settings.md#serversettingsscreen)
  - [The theme editor](settings.md#themeeditorscreen)
- [App icon](app-icon.md): the icon's one source in `tool/icons/`, and what is generated from it.
  - [Regenerating it](app-icon.md#one-source-generated-everywhere)
  - [What each platform gets](app-icon.md#what-each-platform-gets): Liquid Glass, adaptive Android, and themed and
    tinted variants

### Platforms

- [Native feel per platform](native-feel-per-platform.md): how one widget tree adapts to every OS.
  - [Platform checks](native-feel-per-platform.md#platform-checks-platform_infodart)
  - [Adapting the interface](native-feel-per-platform.md#adapting-the-interface)
  - [The responsive shell](native-feel-per-platform.md#the-responsive-shell)
- [Android and iOS](mobile.md): what a phone needs that a desktop does not.
  - [Background voice](mobile.md#background-voice)
  - [Coming back from the background](mobile.md#coming-back-from-the-background)
  - [Rejoining a dropped call](mobile.md#a-call-that-drops-picks-itself-back-up)
  - [The speaker](mobile.md#the-speaker)
  - [Sharing the screen](mobile.md#sharing-the-screen)
  - [Building](mobile.md#building), also for a [physical iPhone](mobile.md#on-a-physical-iphone)
  - [Permissions](mobile.md#permissions)
- [Building on Windows](building-on-windows.md): building and running the app on a Windows PC from a fresh
  checkout.
  - [What to install](building-on-windows.md#what-to-install), with download links: Visual Studio, Rust, Strawberry
    Perl, NASM and Developer Mode
  - [Path length](building-on-windows.md#path-length)
  - [When it fails](building-on-windows.md#when-it-fails)

### Internals

- [Network layer](network-layer.md): gRPC to a server, with one API wrapper per service.
  - [The generated code](network-layer.md#the-generated-code) and
    [regenerating it](network-layer.md#regenerating-it)
  - [`RaindropChannel`](network-layer.md#raindropchannel-the-transport) and
    [`ApiException`](network-layer.md#apiexception)
  - [Trusting a server](network-layer.md#trusting-a-server), with `CertificatePinner`
  - [The API wrappers](network-layer.md#the-per-domain-api-wrappers)
- [Live updates](live-updates.md): the server's event stream, and how each controller follows it.
  - [`EventStream`](live-updates.md#eventstream-one-reconnecting-stream), with reconnects and hidden streams
  - [`serverEventsProvider`](live-updates.md#servereventsprovider-one-per-signed-in-server)
  - [`LiveSync`](live-updates.md#livesync-how-a-controller-follows-the-stream), with fallback polling
  - [Who follows what](live-updates.md#who-follows-what)
- [Storage](storage.md): what the app keeps between launches, and why each thing is kept where it is.
  - [Where new state goes](storage.md#where-new-state-goes)
  - [`AppPrefs`](storage.md#appprefs-plain-settings)
  - [`SecureStore`](storage.md#securestore-everything-that-must-never-leak)
  - [Files](storage.md#files)
- [Routing](routing.md): the `go_router` route table.
  - [Routes](routing.md#routes)
- [End-to-end encryption](crypto.md): the Rust MLS core as the app uses it.
  - [The Dart API](crypto.md#the-dart-api), with `CryptoEngine`
  - [Groups](crypto.md#groups)
  - [Messages on the device](crypto.md#messages-on-the-device), in the encrypted store
  - [Identity and trust](crypto.md#identity-and-trust)
  - [Building](crypto.md#building), with the bridge and the build hook
  - [Tests](crypto.md#tests), with [running the integration tests](crypto.md#running-the-integration-tests)
- [Wire format](wire-format.md): protobuf over gRPC, and the payload inside encrypted messages.
  - [What the client relies on](wire-format.md#what-the-client-relies-on)
  - [Inside an end-to-end encrypted message](wire-format.md#inside-an-end-to-end-encrypted-message), where version 1
    (MessagePack) is still read

### Releases and status

- [CI & releases](ci-and-releases.md): the GitHub Actions workflows and the packages they publish.
  - [The side-by-side checkout](ci-and-releases.md#the-side-by-side-checkout)
  - [Build and test](ci-and-releases.md#build-and-test-ciyml), with
    [warnings as errors](ci-and-releases.md#warnings-are-errors)
  - [Package and publish](ci-and-releases.md#package-and-publish-releaseyml)
  - [Making a release](ci-and-releases.md#making-a-release)
- [Roadmap](roadmap.md): what the app does today and what it does not.
  - [Implemented](roadmap.md#implemented)
  - [Built, still to verify](roadmap.md#built-still-to-verify)
  - [Not implemented yet](roadmap.md#not-implemented-yet)
  - [Deliberately not planned](roadmap.md#deliberately-not-planned)

## Quick facts

- **Stack.** Flutter, for macOS, Windows, Linux, iOS and Android. The web is not a target. State management is
  Riverpod (`Notifier`/`AsyncNotifier`/`.family`, no code generation), and navigation is `go_router`.
- **Talking to a server.** Everything is gRPC except a call's signalling, which is LiveKit's own WebSocket relayed
  by the server. The services are defined in [RaindropProto](../../RaindropProto/README.md) and generated into
  `lib/core/network/grpc/generated/`. The server compiles the same files, so the two cannot disagree about a field.
  What a call means still has to track [RaindropServer](../../RaindropServer/docs/README.md), which has no other
  client.
- **Encryption.** End-to-end encryption is on by default wherever the server offers it. The app drives each
  channel's MLS group through the server's delivery service, and text, files and call media are all encrypted. See
  [Crypto](crypto.md).

### What works today

The [Roadmap](roadmap.md#implemented) has the full list. In short:

- **Accounts:** signing in to servers with a device key, setting up and pairing devices, message history copied
  directly from the device that paired a new one, and devices that stay the same on a shared network.
- **Channels and messages:** encrypted text channels and direct messages; editing, replying, reacting, pinning,
  searching and disappearing messages; encrypted files with inline image, video and audio previews. Creating,
  renaming and deleting channels, and deleting other people's messages, depend on what the server says the account
  may do.
- **Members:** the member list with presence, profiles, editing roles and who holds them, kicking and banning, and
  reported messages.
- **Calls:** encrypted group calls with mute, deafen, per-member volume and mute, mute for everyone, camera and
  screen sharing.
- **Live updates:** messages, deletions, channels, the roster, presence and who is in which call arrive over the
  server's event stream as they happen.
- **Notifications:** unread dots, mute, **Mark as read**, a desktop notification per new message, and encrypted
  pushes to phones. They say who wrote and where, never what.
- **The interface:** built-in and custom themes, adaptive controls per platform, and a main view whose panes and
  buttons can be moved, resized and hidden in a layout editor and are saved to a local file.
- **Phones:** calls that survive switching apps, event streams read again on the way back, a dropped call rejoined,
  and the choice of earpiece or loudspeaker. See [Android and iOS](mobile.md).

### What is missing

Push-to-talk, threads, and camera effects on Windows and Linux are not implemented. Notifications have gaps too: a
Windows toast, for example, cannot be opened while the app is not running. The
[Roadmap](roadmap.md#not-implemented-yet) lists the rest, and also what is
[built but not yet verified](roadmap.md#built-still-to-verify) on real devices.

## Keeping these docs current

Update the matching page in the same change as the code: a new screen, a changed controller, a new provider, a new
dependency, or a change to how the client talks to the server. Docs that have drifted from the code mislead the
people who read them. If nothing here fits, add a page and link it from [Contents](#contents).

- A change to the server's API contract also goes in the matching
  [RaindropServer page](../../RaindropServer/docs/README.md).
- Anything that moves between implemented and not implemented also goes in the [Roadmap](roadmap.md).
- A gap that crosses a project boundary is recorded in the other project's roadmap too:
  [RaindropServer](../../RaindropServer/docs/roadmap.md), [RaindropCrypto](../../RaindropCrypto/docs/roadmap.md).
