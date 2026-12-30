# Architecture overview

How the client's code is split up, how state is managed, and how the app starts.

## Contents

- [`core/` and `features/`](#core-and-features)
  - [`core/`](#core)
  - [`features/`](#features)
- [State management](#state-management)
- [Load-before-`runApp` pattern](#load-before-runapp-pattern)
- [Navigation](#navigation)
- [Related](#related)

## `core/` and `features/`

`lib/` holds `main.dart`, `app.dart` and two folders: `core/`, reusable across every screen and platform, and
`features/`, one folder per screen area. **A feature may depend on `core/`; `core/` never depends on a feature.** Because
of that rule the theming system and the network layer know nothing about server rails or chat views, and can be reused.
The route table is the one exception: `core/router/` names the screens.

### `core/`

| Folder | What is in it | Doc |
|---|---|---|
| `platform/` | The only place that branches on OS (`RaindropPlatform`, `isApplePlatform`, …); `AppResidency` (whether closing the window keeps a desktop app running: the menu bar, the notification area, the tray); whether the app is on screen; which process owns a window on Windows | [Native feel per platform](native-feel-per-platform.md) |
| `theme/` | `AppThemeDefinition` (the JSON-backed theme model), `AppTheme`'s `ThemeData` builder, the `AppSurfaces` colors, the spacing and motion tokens, and the catalog and active-theme controllers | [Theming](theming.md) |
| `crypto/` | `CryptoEngine` (MLS, over the generated Rust bridge), `CryptoStores`, `AttachmentCipher`, and `DeviceChannel` and `SyncedStore` (the Noise channel and store comparison between a person's devices) | [End-to-end encryption](crypto.md) |
| `sync/` | `SyncLink` and `SyncListener` (TCP with the Noise channel on top) and `PeerDiscovery` (DNS-SD) | [Device sync](device-sync.md) |
| `network/` | `RaindropChannel` (one TLS-pinned gRPC connection per server), the code generated from RaindropProto (`grpc/generated/`, through `grpc/protocol.dart`), `CertificatePinner`, `ServerTrust`, `PinRegistry` (the same pins, process-wide, for the voice engine's own sockets), `EventStream`, and one wrapper per service with its models: `UsersApi`, `ChannelsApi`, `TextMessagesApi`, `MembersApi`, `RolesApi`, `VoiceApi`, `E2eeApi`, `AttachmentsApi`, `NotificationsApi` | [Network layer](network-layer.md) |
| `notifications/` | `NotificationHost`, the platform's notifications over one method channel | [Notifications](notifications.md) |
| `voice/` | `VoiceEngine` (a call's media, transport-agnostic) and `LiveKitVoiceEngine`, the only code that imports livekit_client / flutter_webrtc; `CallSessionHost` | [Voice](voice.md) |
| `video/` | The camera effects' handle on the Rust library | [Voice](voice.md#camera-effects) |
| `media/` | `MediaPlayback` for video and audio attachments, and what a file is from its first bytes | [Attachments](attachments.md) |
| `storage/` | `AppPrefs` (plain prefs), `SecureStore` (Keychain/Credential Manager/libsecret/Keystore), `LoginKeychain` (where released Mac builds keep their secrets), `IdentityStore`, `CloudBackupStore` and `AttachmentCache` | [Storage](storage.md) |
| `layout/` | `LayoutConfig` (the main view's pane order, widths and slot buttons, as JSON), `LayoutStore` (the layout file), `LayoutScope`/`LayoutRow`/`LayoutSlot`, and the editor's `LayoutEditBarrier`. Ids are open strings. | [Layout](layout.md) |
| `widgets/` | `Panel` and `PaneSheet`, `AdaptiveSwitch`, `AdaptiveActivityIndicator`, `showAdaptiveConfirm`, `showAdaptiveSheet`, `readablePadding`, the drop and the ripple | [Native feel per platform](native-feel-per-platform.md), [Theming](theming.md) |
| `models/` | `ServerProfile`, the one cross-feature domain model | [Servers & sessions](servers-and-sessions.md) |
| `router/` | The `go_router` route table | [Routing](routing.md) |

`CallSessionHost` keeps a call running off screen, shows it outside the app and carries its controls back. On the
desktops the call is in the notch or menu bar (a Live Activity on macOS 27.3+), the notification-area icon or the tray.
On iOS it is a Live Activity, and on Android a call notification. See
[Background and live calls](background-and-live-calls.md).

### `features/`

| Folder | What is in it | Doc |
|---|---|---|
| `identity/` | The person's identity, unlocking, the vault, pairing, recovery, replacing the identity and device sync | [Identity](identity.md), [Device sync](device-sync.md) |
| `onboarding/` | `ConnectServerFlow` and the connect and sign-in screens | [Connecting to a server](connecting-to-a-server.md) |
| `servers/` | `ServersController` (the local server list), `ServerSession`, `LiveSync`, the per-server UUID→name lookup cache, the server rail, and the sign-in and unreachable panes | [Servers & sessions](servers-and-sessions.md) |
| `channels/` | The server's channel list and the sidebar that renders it | [Channels](channels.md) |
| `chat/` | `ChatController` (send, follow the event stream, page back), attachment transfers and the chat pane | [Messages & chat](messages-chat.md) |
| `search/` | Searching the messages this device has read | [Messages & chat](messages-chat.md#searching) |
| `notifications/` | Read markers, mutes, showing notifications and registering phones for pushes | [Notifications](notifications.md) |
| `members/` | The roster with each member's presence, the member pane, profiles, moderation and reported messages | [Members & presence](members-presence.md) |
| `roles/` | The roles list and editor, and roles from the member list | [Roles](roles.md) |
| `voice/` | The call (`voiceCallProvider`), who is in each call (`voiceRosterProvider`), voice settings and per-member media, the voice view, member menu and call controls | [Voice](voice.md) |
| `security/` | `ChannelGroups` (each channel's MLS group), device setup, key rotation and changed identity keys | [End-to-end encryption](crypto.md) |
| `settings/` | Device, identity and server settings, and the theme and layout editors | [Settings](settings.md) |
| `home/` | `HomeShell`, which assembles the above into the responsive shell, and the main view's layout | [Layout](layout.md) |

Each `features/<name>/` folder splits into `controllers/`, `models/`, `screens/` and `widgets/` as needed.

## State management

[Riverpod](https://riverpod.dev) (`flutter_riverpod`), used plainly: `Notifier`, `AsyncNotifier` and
`.family`/`.autoDispose` variants, with **no code generation**. There is nothing to run (`build_runner` or otherwise)
before `flutter run` picks up a change. Every provider is a hand-written top-level `final ... = NotifierProvider(...)`
(or `AsyncNotifierProvider`, and so on) next to its controller class.

Two patterns recur:

- **`.family`** is a provider keyed by an argument, used whenever state exists per server or per channel:
  `serverSessionProvider(serverId)`, `chatProvider((serverId, channelId))`, `channelsProvider(serverId)`,
  `membersProvider(serverId)`.
- **`.autoDispose`** is for anything that follows the event stream only while it is on screen (chat, members). Leaving a
  channel or hiding the member pane drops its subscription and any fallback poll. The stream itself
  (`serverEventsProvider`) is *not* auto-disposing: it stays open for the whole session. See
  [Live updates](live-updates.md).

## Load-before-`runApp` pattern

Some state is asynchronous to load but read synchronously everywhere else in the app. `main.dart` loads it once *before*
`runApp`, then hands it to the widget tree by overriding a `Provider` that otherwise throws `UnimplementedError` if read
too early:

| State | Provider | Doc |
|---|---|---|
| `SharedPreferences` (`AppPrefs`) | `appPrefsProvider` | [Storage](storage.md) |
| The two bundled theme JSON files | `builtInThemesProvider` | [Theming](theming.md) |
| The saved layout, its store and its rules | `initialLayoutProvider`, `layoutStoreProvider`, `layoutRulesProvider` | [Layout](layout.md#the-file) |

Use this pattern any time a new piece of state has to exist before the first frame.

Before that, `main.dart` also installs the process-wide certificate pins, loads the Rust library
([`CryptoStores.initialize()`](crypto.md#cryptostores)), starts media playback and the call audio stack, and empties the
folder of decrypted attachments, which it empties again on exit.

## Navigation

`go_router`; see [Routing](routing.md). Routes are shallow: `/` alone decides whether to show onboarding or the main
shell, so nothing needs a redirect guard.

## Related

- [Theming](theming.md) and [Native feel per platform](native-feel-per-platform.md): the two `core/` concerns most
  visible to a user.
- [Network layer](network-layer.md) and [Storage](storage.md): the two `core/` concerns every feature builds on.
