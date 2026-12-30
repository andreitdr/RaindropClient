# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Branches: `internal` first

`internal` is the base branch: all changes go there, and new branches start from it and merge back
into it. Never commit or merge work straight into `main`, which only receives `internal` when
releasing. CI builds `internal` against RaindropCrypto's `internal`, and `main` against its `main`,
so a change spanning both lands on `internal` in each.

## Documentation wiki

[`docs/`](docs/README.md) is a per-feature documentation wiki for this project, meant to stay current.
**Whenever you change a feature or add a new one — a new screen, a changed controller, a new provider,
a new dependency, a change to how the client talks to the server — update the matching file(s) under
`docs/` as part of that same change**, not as a follow-up. If nothing existing fits, add a new file and
link it from `docs/README.md`. If a change affects the server's API contract, also update the matching
doc under [`../RaindropServer/docs/`](../RaindropServer/docs/README.md).

RaindropClient is the Flutter client for [RaindropServer](../RaindropServer/CLAUDE.md) — a
decentralised, self-hosted chat server. Everything it says to a server is gRPC, defined in the sibling
[RaindropProto](../RaindropProto/CLAUDE.md) repo — read that file before changing anything in
`core/network/`; a change to a call or a message starts there, and is regenerated on both sides. What a
call *means* still has to track the server's CLAUDE.md exactly: this client has no other client to check
compatibility against.

## Commands

The Flutter SDK is on `PATH` (on the reference dev machine it lives at `~/sdks/flutter`).

```bash
flutter pub get
flutter analyze --fatal-infos --fatal-warnings
flutter run -d macos      # or: -d windows, -d linux, -d ios, -d android, -d chrome (web is not a target)
flutter build macos --debug
```

The end-to-end encryption core is Rust, in `../RaindropCrypto` (kept out of this tree on purpose),
compiled into the app by the build hook in `native/raindrop_crypto_builder/hook/build.dart`, a plain
Dart package (`raindrop_crypto_ffi`, no Flutter plugin) that runs during `flutter build`, `run` and
`test` on every platform (`flutter_rust_bridge_hooks` 2.13.0 over `native_toolchain_rust`). Building
needs `rustup` on `PATH` (Homebrew's is keg-only: `export PATH=/opt/homebrew/opt/rustup/bin:$PATH`)
and the toolchain pinned in `RaindropCrypto/crates/raindrop_crypto_ffi/rust-toolchain.toml`: run
`rustup toolchain install` inside that folder once (it installs every target the client ships, so no
`rustup target add`). There is no CocoaPods: iOS and macOS are Swift Package Manager only, with no
Podfile or `Pods/`. After changing `RaindropCrypto/crates/raindrop_crypto_ffi/src/api/`, regenerate the bindings
from this folder:

```bash
flutter_rust_bridge_codegen generate
```

The Dart package, the Rust crate and the codegen must all be flutter_rust_bridge **2.13.0**. See
`docs/crypto.md`.

`native/raindrop_camera_effects` is the other local plugin of ours (`fc_native_video_thumbnail`, `local_auth_windows`
and `media_kit_video` beside it are patched copies of published ones, see each `PATCHED.md`): it puts the camera effects' native
processor on a camera track flutter_webrtc is already capturing, through flutter_webrtc's own public
API. Like every iOS/macOS plugin here it is SPM on Apple and a plain `com.android.library` on Android, and it
builds no Rust of its own — the effects are in the same library the crypto core already ships. See
`docs/voice.md#camera-effects` and its own README.

The wire protocol lives in `../RaindropProto`. Its Dart is generated into
`lib/core/network/grpc/generated/` and **committed**, so nothing has to run before `flutter run`; after
any change to RaindropProto, regenerate it and commit the result (needs `brew install protobuf` and
`dart pub global activate protoc_plugin`, 25.x):

```bash
tool/gen_protos.sh
```

The app icon is generated too, for every platform, from one definition in `tool/icons/make_svgs.py`;
its outputs are committed. After changing it, rerun (macOS only) and commit what it changed — see
`docs/app-icon.md`:

```bash
tool/icons/gen_icons.sh
```

Integration tests against a live server (the real Rust core, the real server) are under
`test/integration/` and skip themselves unless `RAINDROP_TEST_SERVER=host:port` names a server with a
fresh database, and need the Rust library built (`cargo build -p raindrop_crypto_ffi` in
`RaindropCrypto/`), because they sign people up with device keys through
`test/integration/support/sign_up.dart` (`signUp`, `signUpIn`, `newPerson`, `loadCrypto`,
`integrationSkip`); see `docs/crypto.md#tests`.
`tool/integration_test.sh` runs them all against a throwaway server on the test server, over an SSH tunnel.

Unit tests live under `test/` (`flutter test`) — pure logic only (models, merges, settings round-trips,
the payload encodings), plus one widget test for the layout editor's hit-testing (`test/core/layout/`), and where sheets, popovers and readable columns go (`test/core/widgets/adaptive_layout_test.dart`), and the settings navigation pane (`test/features/settings/settings_shell_test.dart`)
and three that stand a fake platform up behind a channel or a binding
(`test/core/voice/call_session_host_test.dart`, `test/core/platform/app_lifecycle_test.dart`,
`test/core/platform/app_residency_test.dart`), and reading the macOS version (`test/core/platform/mac_version_test.dart`), and notifications
(`test/core/network/notifications_api_test.dart`, `test/features/notifications/*`), and what a file really is from its first bytes (`test/core/media/file_signature_test.dart`), and how a refusal's
`RetryInfo` and `ErrorInfo.metadata` are read (`test/core/network/api_exception_test.dart`), and which certificates are accepted and pinned, over real TLS (`test/core/network/tls_pinning_test.dart`, `test/features/servers/session_pins_test.dart`, `test/features/onboarding/connect_server_flow_test.dart`, `test/features/identity/recover_screen_test.dart`, with `test/support/fake_server.dart` and `test_certificates.dart`), and the moderation calls (`test/core/network/members_api_test.dart`), and profiles (`test/features/members/member_profile_test.dart`, `test/integration/profiles_test.dart`), and changing a username (`test/features/members/username_test.dart`, `username_dialog_test.dart`, `test/integration/username_test.dart`), and reports (`test/features/members/reports_test.dart`, `report_files_test.dart`, `test/integration/e2ee_reports_test.dart`, and cases in `e2ee_attachments_test.dart`), and replacing the identity (`test/features/identity/identity_replacement_test.dart`, `lost_device_test.dart`, `test/integration/identity_replacement_test.dart`, and cases in `channel_groups_test.dart` and `identity_change_dialog_test.dart`), and device sync (`test/core/sync/*`, `test/features/identity/{sync_peers,device_sync_session,device_sync,device_sync_pairs,device_sync_removal,device_sync_identity,device_sync_dialling,device_sync_widgets,device_list_watch,pairing_adopt,vault_follower,vault_keep_days,vault_settings,vault_time_limit,text_prompt}_test.dart`, `test/features/home/vault_questions_test.dart`, `test/features/servers/servers_erasure_test.dart`, `test/features/chat/history_arrived_test.dart`, `test/core/theme/theme_catalog_test.dart`, `test/support/`, `test/integration/device_sync_test.dart`), and disappearing messages (`test/features/chat/disappearing_test.dart`, plus cases in `chat_top_bar_test.dart`, `channel_messages_test.dart` and `message_search_test.dart`, and `test/integration/disappearing_test.dart`), and widget tests of single screens and dialogs beside the rest of their feature (`test/features/{chat,home,identity,onboarding,roles,settings}/`). The tests of
the crypto facade, file encryption, device sync, erasing a server and the camera effects run the real Rust core and **skip
themselves** unless `cargo build -p raindrop_crypto_ffi` was run in `RaindropCrypto/`; CI's `test` job builds it, on Linux, so
such a test must not count on macOS or on fixed delays (`docs/ci-and-releases.md#the-rust-library-for-the-tests`). Note that
`flutter test` reports `defaultTargetPlatform` as **android**, so anything that branches on the platform
has to say which one it means (`debugDefaultTargetPlatformOverride`) rather than relying on the default.
To check the network layer against a real server, run the server per its own CLAUDE.md
(`dotnet run --project ServerCli` from `RaindropServer/`, default `https://localhost:5001`) and run
`test/integration/transport_test.dart` — the handshake and the pin, error
codes, and the event stream (like every integration test it needs the Rust library built, to sign in):

```bash
RAINDROP_TEST_SERVER=localhost:5001 flutter test test/integration/transport_test.dart
```

`test/integration/roles_test.dart` is the same kind for roles and the permission
catalogue, and needs a server with a fresh database, since the first account to register owns it. So do
`e2ee_reports_test.dart`, `e2ee_attachments_test.dart`, `pins_layout_test.dart` and `direct_messages_test.dart`, each a
database of its own.

The web toolchain is not set up on the reference dev machine (`flutter doctor` will show Chrome
missing, and the web is not a target); macOS, iOS, Android, Windows and Linux build as-is. The macOS
app is **Apple silicon only** (`macos/Runner/Configs/Architectures.xcconfig`, and the
build hook refuses an x86_64 macOS build): an x86_64 slice makes `ld` warn on tract-linalg's x86 kernels, see
`docs/ci-and-releases.md`.
**Windows** needs more than the other desktops — Visual Studio's C++ workload, rustup's MSVC toolchain,
Strawberry Perl and NASM (the vendored OpenSSL under SQLCipher), Developer Mode, and a short Rust build
folder (the build hook sets `CARGO_TARGET_DIR=%LOCALAPPDATA%\rdcargo` itself) to stay
under the 260-character path limit. The full list with links is `docs/building-on-windows.md` and the
top of `windows/CMakeLists.txt`. The
Android SDK and NDK are installed — the build hook cross-compiles the Rust core for Android itself, so a
`flutter build apk` needs no extra step, but the first one is slow for the same reason the first
desktop build is.
**Android is still proven in CI as well as locally** — `.github/workflows/ci.yml` builds `android` and
`ios` alongside the desktop targets, so a change to either platform's configuration is not verified
until that runs. The Rust targets for the Android ABIs come
with `rustup toolchain install` in the crate folder. See
`docs/mobile.md`, which also covers installing the iOS app on a physical iPhone (signing, wireless
install, and declining Xcode's "Update to recommended settings").

## Warnings are errors; no release with either

**A release cannot be published while any platform has a compilation error, and every warning is an
error.** `release.yml` packages nothing unless `ci.yml` builds Linux, macOS, Windows (x64 and ARM64), Android and iOS
and every one of those builds is clean. Each language in this repository is set to fail on its own
warnings: `flutter analyze --fatal-infos --fatal-warnings` for Dart (run it before pushing, not plain
`flutter analyze`), `Warnings.xcconfig` under `ios/Flutter/` and `macos/Runner/Configs/` for Swift, `.treatAllWarnings(as: .error)` in the camera-effects `Package.swift` files,
`allWarningsAsErrors` / `-Werror` in the Gradle files for Kotlin and Java, `/WX` / `-Werror` in the
CMake files for C++, and RaindropCrypto's workspace lints for the Rust that the build hook builds. When you
see a warning in this repository's code — a new file, a new plugin of ours, a toolchain bump — fix it
in the same change; never silence it (`// ignore:`, `@Suppress`, `#pragma`, a removed flag) to get a
build through. Warnings from third-party plugins are not ours to fix and do not fail the build. Code
that only one platform compiles is only checked on that platform, so build it there or let CI do it
before calling it clean. See [`docs/ci-and-releases.md`](docs/ci-and-releases.md).

## Architecture

`lib/` splits into `core/` (reusable across every screen and platform) and `features/` (one folder
per screen area). A feature may depend on `core/`; `core/` never depends on a feature. This is what
makes the theming and the network layer reusable — neither knows anything about servers rails or
chat views.

```
core/
  platform/   — the only place that branches on OS (RaindropPlatform, isApplePlatform, …),
                windows_processes (which process owns a window, over dart:ffi, for screen sharing), and
                appLifecycleProvider (whether the app is on screen — a phone suspends a backgrounded
                app outright, and calls have to be told), and AppResidency (whether closing the
                window keeps a desktop app running; DesktopAppResidency on all three desktops: the
                menu bar, the notification area, the tray)
  theme/      — AppThemeDefinition (JSON-backed theme model), AppTheme's ThemeData builder, the
                AppSurfaces color-role extension, and the catalog/active-theme controllers
  widgets/    — Panel (flat chrome surface), PaneSheet, DropBorder, Ripple, SectionHeading,
                AdaptiveSwitch/AdaptiveActivityIndicator/showAdaptiveConfirm,
                showAdaptiveSheet (a sheet on a phone, a popover beside its anchor or a dialog
                elsewhere; prefersBottomSheet), readablePadding (a page's centred 720 px column)
  network/    — RaindropChannel (one TLS-pinned gRPC connection per server; turns failures into
                ApiException from the ErrorInfo reason), grpc/ (the code generated from RaindropProto,
                imported as `pb` through grpc/protocol.dart, and Wire's enum/time conversions),
                CertificatePinner, ServerTrust (identity-key pin, follows signed certificate changes),
                PinRegistry (the same pins, process-wide, for the voice engine's own sockets),
                EventStream (the bidirectional push stream, heartbeating; can be hidden from
                presence), and one wrapper per service with its models: UsersApi, ChannelsApi,
                TextMessagesApi, MembersApi, RolesApi, VoiceApi, E2eeApi, AttachmentsApi,
                NotificationsApi (notifications_api.dart)
  notifications/ — NotificationHost (notification_host.dart): the platform's notifications, written
                by hand in each runner over the one method channel `raindrop/notifications`
                (show, cancel, taps, and on phones the push token and each server's push key);
                InactiveNotificationHost for tests
  voice/      — VoiceEngine (a call's microphone, camera and screen share, transport-agnostic) +
                LiveKitVoiceEngine, the only code that imports livekit_client / flutter_webrtc, and
                VoiceVideoView (draws a feed, which builds its own surface — so no widget outside
                core/voice/ ever names a track type), and CallSessionHost (keeping a call running
                while the app is off screen, telling Android a call is capturing the screen, and
                showing the call outside the app with its mute/deafen/leave controls coming back
                as `actions`: on Android it is the foreground service (a call notification, a
                status bar chip and an Android 16 Live Update), on iOS a Live Activity
                (IosCallSessionHost, drawn by the shared `apple/RaindropLiveActivity` sources), on macOS
                27.3+ a Live Activity too (MacCallSessionHost, extending DesktopCallSessionHost), and on the
                desktops (DesktopCallSessionHost) the call in the notch or the menu bar, the
                notification-area icon, or the tray; InactiveCallSessionHost is for tests)
  video/      — VoiceCameraEffect (what the user chose to do to their camera's background) and
                CameraEffects, the handle on the running native effects — the only file outside
                crypto/ that imports the generated bridge, because the effects ride in the same Rust
                library. No frame comes through Dart; the work is ../RaindropCrypto's raindrop_video
  media/      — MediaPlayback (SystemPlayback, MediaKitPlayback) and what a file really is from its
                first bytes (file_signature)
  crypto/     — CryptoEngine (end-to-end encryption, MLS) + MlsCryptoEngine over the generated Rust
                bridge in crypto/bridge/ (never import it elsewhere), IdentityCrypto (the root, recovery
                words, pairing, profiles), MessagePayload and isUnproven, Totp, AttachmentCipher (files, per-file
                keys) + RustAttachmentCipher, CryptoStores (one SQLCipher store per server, its
                key in SecureStore), and DeviceChannel and SyncedStore (the Noise channel and the store
                comparison between a person's devices)
  sync/       — device sync's network half: SyncLink (a TCP connection with the Noise channel on top) +
                SyncListener, and PeerDiscovery (`bonsoir`, `_raindrop-sync._tcp`, a random name and the daily tag)
  storage/    — AppPrefs (plain prefs), SecureStore (Keychain/Credential Manager/libsecret/Keystore; also each server's push key and
                gateway token: pushTarget/savePushTarget/deletePushTarget), IdentityStore (the person's identity,
                `client.*` keys), CloudBackupStore (the opt-in copy in iCloud Keychain or Block Store),
                and AttachmentCache (encrypted attachments, and the temporary plaintext folder)
  layout/     — LayoutConfig (the main view's pane order/widths and slot buttons, JSON), LayoutStore
                (the local layout file), LayoutScope/LayoutRow/LayoutSlot, LayoutEditBarrier
  models/     — ServerProfile, the one cross-feature domain model
  router/     — go_router route table
features/
  identity/   — the person's one identity: IdentityController, AppLock + LockGate (unlocking),
                signInWithDevice, the Vault and its sync, pairing, the welcome / pair / recover
                screens, the Identity & devices section, I lost a device, replacing the identity
                (the journal, the recovery authority), device sync (SyncPeers, deviceSyncProvider,
                DeviceSyncSession), the cloud copy, the emergency kit and the VaultFollower that makes
                settings follow
  onboarding/ — ConnectServerFlow + the connect and sign-in screens
  servers/    — ServersController (the local server list), ServerSession, serverEventsProvider +
                LiveSync (following the event stream), the per-server UUID→name lookup cache, the
                left-hand server rail and each server's menu (server_actions: mark as read, mute, settings,
                leave, remove), and server_presence (openedServersProvider)
  roles/      — editing roles: the server's permission catalogue, the roles list and editor, roles
                from the member list (`docs/roles.md`)
  channels/   — the server's channel list + the sidebar that renders it (unread dot, muted bell, the
                channel menu, categories and arranging, direct messages and blocking)
  notifications/ — controllers: notification_state (per server: read markers and mutes, unread),
                message_notifier (shows and takes down the OS notification, and holds
                readingChannelProvider and pendingJumpProvider), notifications_binding (permission,
                taps, registering phones with the push gateway); widgets: notification_menu (the
                mute menu, UnreadDot)
  search/     — searching the messages this device has read: MessageSearch (reads what the core has
                queued and indexes it) + the search panel (a dialog, or the whole screen under 680 px)
  chat/       — ChatController (send, follow the event stream, page back), AttachmentTransfers
                (upload/open encrypted files) + the chat pane, its composer and attachment previews
  members/    — the roster with each member's presence + the right-hand member pane (tap a member
                for their picture, about line and roles, and to kick or ban them), member profiles
                (the avatar, the editor opened from the sidebar's user panel, the sealed profiles
                this device can open), the moderation screen (bans and invites) and the
                reported-messages screen
  voice/      — the call, who is in each call, voice settings + per-member media, the voice view and
                its video tiles, the camera-and-effects sheet, the share picker and share tiles,
                member menu and call controls
  security/   — end-to-end encryption: DeviceSetupController (confirm this device's registration,
                sync the vault, enrol the authenticator), ChannelGroups (each channel's MLS group: join, catch up, Welcomes, key
                packages, roster reconcile, recovery of a group nobody can follow by new generations, encrypt/decrypt),
                identity_changes.dart with the identity-change dialog and banner (a member's changed key is
                the person's decision), the setup pane that takes the chat pane
                when this device has no keys, key_rotation (this device's own keys in each channel),
                recovery_watch (somebody getting in with the words), the recovery-words dialog, the
                Encryption section
  settings/   — Device settings (/settings: theme, layout editor, chat, voice & video, background, the
                servers on this device), Identity & devices (/settings/identity), and Server settings
                (/servers/:serverId/settings: your username there, that server's encryption, roles,
                moderation, leaving it);
                from 840 px wide all three are SettingsShell, a navigation pane beside one entry
  home/       — HomeShell/MainView, which assemble the above into the responsive shell, and
                layout/ — the main view's pane/slot/button ids, defaults, rules and button registry
```

State management is Riverpod (`flutter_riverpod`, `Notifier`/`AsyncNotifier`/`.family`), navigation is
`go_router`. Both are used plainly — no code generation — so there's nothing to run before `flutter
run` picks up a change.

### Theming

Full detail: [`docs/theming.md`](docs/theming.md). The rail, channel list and member list share one
**ground**; the conversation is a rounded **sheet** on it (`PaneSheet`). Colors come from `context.surfaces`
(`AppSurfaces`), flat and solid. `AppSurfaces.attention` (the lamp) is only for what wants the person: unread
and mentions. A **drop** shape (`DropBorder`) is only ever a server, a **`Ripple`** only somebody speaking.
Use `Gap`, `Corner` and `Motion` (`core/theme/tokens.dart`) rather than new numbers, `TextStyle.place` for
names of places, and `SectionHeading` (sentence case) above groups. `test/design/` draws and lays out the
main screens with made-up content.

A **theme** (`AppThemeDefinition`, `core/theme/theme_definition.dart`) is a name, a brightness, an
accent `seedColor` (used as it is, adjusted by `readableOn` only where it could not be read), and the six
`AppSurfaces` colors — serialized to and from plain JSON (`{id, name, brightness, seedColor,
surfaces: {...}}`, colors as `"#RRGGBB"` hex). The app ships exactly two, `assets/themes/light.json`
and `assets/themes/dark.json`, loaded once at startup (`loadBuiltInThemes()`) and handed in via
`builtInThemesProvider` — the same "load before `runApp`, then override a provider" pattern
`AppPrefs`/`SharedPreferences` uses. Retheming either shipped theme is a matter of editing its
JSON file, not touching Dart; a third bundled one is a JSON file in `assets/themes/` (which `pubspec.yaml` lists as a
folder) and a line in `loadBuiltInThemes()`, which names each file.

Users can create their own themes too: `ThemeEditorScreen` (`features/settings/screens/
theme_editor_screen.dart`) is a color-by-hex-field form that saves through `ThemeCatalogController`
(`core/theme/theme_controller.dart`), which persists custom themes as a JSON array in `AppPrefs`
(`customThemesJson` — plain `SharedPreferences`, not a file on disk, since that's the storage layer
every other small piece of local app state already goes through). `themeCatalogProvider` is the
built-in-plus-custom list the Settings screen's theme selector renders; `activeThemeIdProvider` is
which one is picked (`kSystemThemeId` is the "match OS" pseudo-entry, resolved to the built-in
`light`/`dark` theme by `resolveActiveTheme()` using the platform's live brightness). Editing a
built-in theme forks it into a new custom one rather than mutating the shipped JSON in place; deleting
a custom theme that's currently active falls back to `kSystemThemeId`.

### Layout

Full detail: [`docs/layout.md`](docs/layout.md). The wide main view is arranged by a user-editable
`LayoutConfig` (`core/layout/`): panes in order with widths, and **slots** (toolbars inside panes —
`rail.footer`, `user.trailing`, `topBar.trailing`) listing button ids. It is saved to
`<app support>/layout.json` — a file, not `AppPrefs`, so it can be exported and imported — and applies
to every server. The ids, defaults, rules and the button registry live in `features/home/layout/`;
`core/` knows them only as open strings and keeps unknown ones. Every layout goes through
`LayoutConfig.normalize` (load, import, each edit, save). Rail, channel list and chat are required;
User settings must stay in some slot. The editor (Settings → Customize layout, `/settings/layout`) renders
the real `MainView` over a draft, made inert by `LayoutEditBarrier` except over slots. A new toolbar
button is an entry in `mainLayoutButtons`, not a widget hard-coded into a pane.

### Native feel per platform

Nothing here builds separate UI trees per OS. Instead:

- `core/platform/platform_info.dart` is the *only* file allowed to branch on `Platform`/
  `defaultTargetPlatform`. Everywhere else asks it a question (`isApplePlatform`, `isDesktopPlatform`)
  instead of re-deriving the check.
- `core/widgets/adaptive.dart` swaps in Cupertino controls (switches, alert dialogs, activity
  indicators) on iOS/macOS and Material ones elsewhere, for the handful of widgets Flutter doesn't
  already adapt on its own.
- **Nothing opens a bottom sheet directly.** `showAdaptiveSheet` (`core/widgets/adaptive_sheet.dart`)
  makes it a sheet only on a phone (`prefersBottomSheet`: a mobile platform whose shorter side is under
  600 px), and otherwise a popover beside an `anchor` (`anchorRectOf`, or a press position) or a
  dialog — the member card opens beside the member's row. Settings-like pages pad their `ListView` with
  `readablePadding(context)` (`core/widgets/readable_width.dart`) so they stay a 720 px column on a wide
  window, and `AppTheme` is `VisualDensity.compact` on the desktops. See
  `docs/native-feel-per-platform.md#sheets-popovers-and-dialogs`.
- Page-transition style and scroll physics (bouncing vs. clamping) come for free from Flutter's
  default `MaterialApp` behavior per platform — nothing had to be written for those.
- The shell (`features/home/screens/home_shell.dart`) is responsive by width, not by platform: a
  `LayoutBuilder` collapses the four-pane desktop layout into a single pane behind a drawer under
  680px, which is what makes phones and small windows usable without a separate mobile codebase.
- What a responsive layout *cannot* cover — a phone stopping a backgrounded app, and having two
  speakers instead of a device picker — sits behind its own seam (`CallSessionHost`,
  `appLifecycleProvider`, `VoiceEngine.setSpeakerphone`), each inert off the platform that needs it.
  See `docs/mobile.md`.
- Notifications are the same: `NotificationHost` over the `raindrop/notifications` method channel, with
  a native implementation in each runner (`macos/Runner/Notifications.swift`, `windows/runner/
  notifications.cpp`, `linux/runner/notifications.cc`, Android's `MessageNotifications.kt` and
  `RaindropMessagingService.kt`, iOS's `Notifications.swift` and the `RaindropNotificationService`
  extension). See `docs/notifications.md` and `docs/native-feel-per-platform.md#notifications`.

### Connecting to a server

Raindrop has no directory server — a client's only way to find a server is being told its address.
`ConnectServerFlow` (`features/onboarding/controllers/connect_server_flow.dart`) drives the whole
lifecycle:

1. `ServerService.GetServerInfo` to confirm the server is reachable; this is also what triggers the
   TLS handshake `CertificatePinner` observes. A server with no identity key is refused.
2. Derive the account id from the person's root secret and the server's identity key
   (`IdentityCrypto.accountId`), or take the id the vault has written down for this server
   (`knownServers`), since after a claim code or a replaced identity it no longer follows from the root.
   It is the same from every device of theirs, and doubles as this
   client's local storage key (`ServerProfile.id`).
3. `UserService.GetUserStatus` with that id: `unregistered`/`erased` asks for a username;
   `active`/`left_preserved` asks for nothing — another of their devices already joined, or they are
   adding back a server they removed.
4. `signInWithDevice` (`features/identity/device_sign_in.dart`): `BeginAuth`, a device-key signature,
   `CompleteAuth` (with an `invite_code` when the person typed one, or a `claim_code` from the server's owner,
   which takes over an existing account: `ConnectServerFlow.useClaim`).
   `GetServerInfo` says whether the server is `open` or `invite`-only (`ServerInfo.registration`; absent
   means open). `ServerAuthScreen` asks for an invite code when it is `invite` (`ConnectServerFlow.needsInvite`,
   `signIn(inviteCode:)`, `signInWithDevice(inviteCode:)`), or when the server refuses with `invite_required`. On success `ConnectServerFlow.persist` pins the fingerprint and identity key
   (`ServerTrust.settlePins`: trust-on-first-use, whether or not the system trusts the certificate), saves the
   session token, and registers the server with `ServersController`.

**There are no passwords.** A person has one identity (`features/identity/`, full detail
[`docs/identity.md`](docs/identity.md)): a root secret held by their paired devices, from which every
server account is derived (and, held by the device, the public half of a key only the 24 words open, from
which each server gets a **recovery authority**). The app shows nothing until an identity exists (`WelcomeScreen`: new, pair
with another device, or recovery words) and the device is unlocked (`LockGate`/`AppLock`: the system's
biometrics or passcode through `local_auth`, or an app PIN where there is neither). A vault sealed on
every server carries the server list and device names between devices (`VaultController.sync`), so a
server joined on one device appears on the others, and so do the settings in `Vault.settings` (theme, layout,
and so on: `VaultFollower`). **Nothing the vault says erases messages here without the person's answer on this
device**, because a stolen device can write it too: a server removed elsewhere and a shorter `chat.keep_days` are
questions (`vaultQuestionsProvider`, asked by the `VaultQuestions` widget in `HomeShell`; a no is kept in `AppPrefs`). An optional authenticator is what a device new to an
account must also present, so leaked recovery words are not the account.

*New recovery words* (`identity_settings_section.dart`) ask for the current words, then `rotateRecoveryAuthority`
(`recovery_authority.dart`) retires them on every reachable server; servers still on older words are found by
`ensureRecoveryAuthority` into `olderWordsProvider` and listed under "Retire older recovery words". The vault carries
the recovery seed (`Vault.recovery*`, newest wins; only sealed copies hold the seed) so paired devices follow.

**Device sync** ([`docs/device-sync.md`](docs/device-sync.md)). A paired device gets the whole message history
straight from the device that paired it, and the person's devices then keep each other the same by talking
directly on the same network: no server, relay, STUN or third party. The comparing and the Noise channel are the
core's (`SyncedStore`, `DeviceChannel`); `core/sync/` is the TCP link and Bonjour/DNS-SD discovery;
`deviceSyncProvider` (`DeviceSyncController`, watched by the root) is on the network only while the app is
unlocked, in front on a phone, and has a device to meet, and runs one `DeviceSyncSession` per connection
(frames in RaindropProto's `device_sync.proto`). **Holding the root is not enough to be let in**: a device is
approved by pairing (a ticket in `PairingPayload.sync`), by comparing a 20-digit number on both screens, or by an
approved device vouching (`SyncPeers`, keystore key `client.device_sync`); keys of removed devices are never
approved again. Both apps must be open on the same network, files are not copied, and iOS's local network
question, Android, and Windows and Linux discovery are untried on real hardware.

**A device stolen while unlocked has the identity**, so removing it is not enough: *I lost a device*
(`LostDeviceController`) removes it on every server and replaces the authenticator, and *Replace my
identity* (`ReplaceIdentityScreen`, `IdentityReplacementController`, `replaceIdentityOnServer`) uses the
old recovery words, which a thief never had, to give the account a new root on every server
(capability `identity.replacement.v1`). A **journal** (`client.identity_replacement` in the keystore) is
written before the new identity is installed and is how a crash or an offline server is picked up again;
its old secrets are dropped once no server is pending. The new device key is staged and committed only
once a server has said yes. The person's other devices see `identity_mismatch` and are asked to **Pair
again**, keeping their messages; the cloud copy of the old root is deleted; contacts get the changed-key
prompt with the server's stated reason and nothing is accepted for them; `ChannelGroups._ensureJoined`
removes the person's retired devices from a group before sending. Limits (words needed, an offline
server, what the thief already read) are in `docs/identity.md#limits`.

`ServerSessionController` (`features/servers/controllers/session_controller.dart`) resolves the
*current* session for an already-connected server on cold start: read the token from `SecureStore`,
call `UserService.GetMe`, and **sign in again with the device key when the token is missing or
refused** — a lapsed session or a restarted server reaches nobody. Only what needs the person (an
authenticator code this device cannot compute, an account the server no longer has, a device that was
removed, or a moderator who removed the member: `banned`) lands on `SignInPane`, via `signInFailureProvider`.
`EventStream` treats `removed_from_server` as a session ending (no reconnect loop), the session controller then
fails to sign in with `banned`, and `SignInPane` says "A moderator removed you from <server> until <date>"
(`ErrorInfo.metadata` `until`) or "You are banned from <server>", with **Try again**. A session's token lives only in
`SecureStore`; the identity lives in `IdentityStore` (`client.*` keys, untouched by removing a server);
`AppPrefs` holds the non-secret server list, the merged vault and UI settings.

**Removing a server** asks *Only this device* or *All my devices* (`features/servers/controllers/server_removal.dart`,
`widgets/remove_server.dart`): the second marks it `VaultServer.removed` in the vault, and each other device asks the
person there before taking it off.

**Leaving is the server rail's right-click menu** (`features/servers/widgets/server_actions.dart`,
shared with Server settings and Device settings' server list): "Leave server" asks
whether to erase the account and has the person unlock the device (`UserService.LeaveServer`,
`preserveData` inverted), hangs up a call on that server, then forgets the server locally. The menu's
"Remove server…" (`confirmRemoveServer`, also on the unreachable and sign-in panes and in Settings) is
local and needs nothing from the server (for *All my devices* it first spends at most 5 s writing the vault
there), so it works for one that is down or gone; the account stays on the
server, reachable only by the person's paired devices or recovery words.

**Settings are split** ([`docs/settings.md`](docs/settings.md)): **Device settings** (`/settings`) are
this device's — theme, layout, chat, voice & video, background, a link to Identity & devices, and the servers it is in —
and open from the User settings button beside the person's name (by default only there, not in the
rail). **Server settings** (`/servers/:serverId/settings`) are one server's — your username there, its encryption, its roles
and moderation, and the ways out — and open from the server's name above its channel list or the rail's server menu. A
signed-out or unreachable server shows no channel list, so its pane links to User settings itself. From 840 px
wide (`useSettingsSideNav`) the three routes are one `SettingsShell` (`features/settings/widgets/settings_shell.dart`):
a navigation pane — This device (Appearance, Layout, Chat, Voice & video), You (Identity & devices), Servers (one
entry each, `ServerSettingsBody`) — beside the chosen entry, each route opened at its own; switching entries is
local state, so back still returns to where settings were opened.

Alongside the fingerprint, the client pins the server's **identity key** (`core/network/server_trust.dart`).
When a pinned certificate stops matching, session restore follows the change only if that pinned key
signed the new certificate; otherwise the mismatch stands.

`core/network/tls_pinning.dart` opens each connection itself (`CertificatePinner.connect`, under gRPC through a
connector in `raindrop_channel.dart`) and looks at the certificate the handshake presented, because
`onBadCertificate` only fires when the platform's trust check *fails*. A certificate the system trusts is always
accepted, so it can be renewed, and is **pinned like any other**. **A missing pin never means "accept anything"**:
`RaindropChannel.forServer` with a null pin accepts only what the system trusts (a server added by an older build,
pinned as its next session opens), and only `RaindropChannel.firstContact` takes any certificate, then stays with it.
LiveKit's sockets get the same rule from `HttpClient.badCertificateCallback` (`PinRegistry`). A pin refusal and an
unreachable server both surface from gRPC as a failure to connect; the pinner's `rejected` flag is what makes the
first `certificate_mismatch`.

### Messages

Text channels are real: `ChannelsApi` wraps `ChannelService`, and `TextMessagesApi` wraps
`TextChannelService` (`SendEncryptedMessage`, `GetHistory`, `DeleteMessage`, `ReportMessage`, and the calls
for updates, typing, pins and reviewing reports described below). `ChatController`
(`features/chat/controllers/chat_controller.dart`) owns one channel's timeline, keyed by a
`(serverId, channelId)` pair — the same client can be signed into several servers at once, and
channel ids are only unique within one.

**Receiving is pushed.** Sending is ordinary unary calls; everything that changes on the server — from
this client, its other devices, or any other member — arrives over the event stream
(`EventService.Connect`, a bidirectional gRPC stream; see `docs/live-updates.md` and the server's
`docs/events.md`). `EventStream` (`core/network/`) keeps one reconnecting stream per signed-in server on
that server's `RaindropChannel`, sends a `Heartbeat` every `ready.heartbeat_interval` (that is what keeps
this member online in everybody's roster), and `resubscribe()`s — asking for a fresh `ready` — when the
app returns to the foreground; `serverEventsProvider(serverId)` owns it for the life of the session; and
each controller follows it through `LiveSync` (`features/servers/controllers/live_sync.dart`), which
hands it events, asks it to **re-read after every `ready`** (the server replays nothing, so that is how a
reconnect catches up), and polls only while the stream is down. A `ServerEvent` wraps the typed
`pb.ServerEvent`; its `type` is the server's event name (`message.created`, …) derived from the `oneof`
case, and `userId`/`channelId` are read the same way, so a feature filters first and then reads its
case (`event.proto.messageCreated`) with the wrapper's `fromProto`. `ChatController` merges
`message.created`/`message.deleted` on id (a deletion is a tombstone in place); its fallback poll is
three seconds. The provider is `autoDispose` so leaving a channel drops its subscription.

Two rules for anything new that follows the stream: create the `LiveSync` *before* the first fetch
and buffer events that arrive during it (`_early`), and reset per-build fields at the top of `build` —
Riverpod reuses the notifier instance on rebuild. A stream ended as `session_ended` (or refused as
`invalid_session`, e.g. after a server restart) invalidates `serverSessionProvider`, which signs in
again with the device key.

**Edits, replies and reactions** (`docs/messages-chat.md#editing-replying-and-reacting`): an edit or reaction is
a message update (`SendMessageUpdate`, `messages.updates.v1`), encrypted like a message but stored apart and
not a message (no unread, push or history slot); a reply is an ordinary message whose payload has
`target_message_id`. `ChatController.edit` / `toggleReaction` are optimistic and undone on failure. An edit
counts only if its proven sender is the message's author and its encrypted target is the message it is
attached to. The model is `models/message_updates.dart`; `ChannelGroups` decrypts missed updates in order with
missed messages.

**Messages are end-to-end encrypted** when the server offers it (`e2ee.delivery.v1`) and this device
is set up: `ChatController` encrypts through `ChannelGroups` (`features/security/`) and sends it with
`SendEncryptedMessage`; received and paged messages are decrypted (or read from the local encrypted cache) in
`_decode`, and each `ChatMessage` carries a `MessageSecurity` — `encrypted`, `undecryptable` (sent
before this device joined; shown with a lock), `awaitingIdentity` (held until the sender's changed key is
accepted), `wrongAuthor` (the server names a different author than the encryption proves; hidden),
`unproven` (could not be reported: `isUnproven` in `core/crypto/message_proof.dart`; hidden), or
`plaintext` (pre-encryption; open-lock marker). **Messages must be decrypted oldest first** (`ChannelGroups` finds what was missed from `CryptoEngine.lastReceived`, which ignores messages another device handed over): a skipped one
loses its key for good, so `ChannelGroups` reads missed history before anything newer, and each message as
it arrives whichever channel is open. See `docs/messages-chat.md#end-to-end-encryption`.

**Sending is optimistic.** A message appears immediately with a local id, and is replaced by the
server's copy — real id and timestamp — when the send returns; a merge on id means an event or
re-read that already picked it up cannot leave it showing twice. The server pushes our own message
back too, sometimes before the send returns; that echo retires the matching pending copy. A failed
send stays in the timeline marked `MessageStatus.failed`, with retry and discard, rather than throwing
away what was typed.

Two server rules the client has to honour rather than work around:

- A message carries its author's **UUID**, never a name. `userLookupProvider`
  (`features/servers/controllers/user_lookup.dart`) resolves it through `UserService.LookupUser`,
  using Riverpod's per-argument caching as the cache: one request per distinct author, however many
  messages they wrote.
- A **deleted message still arrives**, with null content and `deleted` set. It is rendered as
  "message deleted" in place; dropping it would misrepresent the conversation and break the paging
  cursor that points at it.

**Mentions and typing** (`docs/messages-chat.md#mentions`): mentions are in the encrypted payload
(`MessagePayload.mentions`, read by `MessageMention.readAll`); the server is deliberately never told, so a
phone's push cannot say "mentioned you" and a muted channel stays quiet. A running app decrypts the arriving
message (`mentionsYouProvider`, 2 s at most) to word its notification. Typing is the unary `NotifyTyping`
and the `typing` event (`typing.v1`): `typing.dart`, at most every 4 s, shown 6 s, switched by
`AppPrefs.sendTyping` (Settings > Chat).

**Pinned messages** (`docs/messages-chat.md#pinned-messages`, capability `messages.pins.v1`): the server knows
which message is pinned, never its text. `features/chat/controllers/pins.dart` has `pinsProvider` (the pins as
the server gives them, re-read on `pins.updated`), `pinnedIdsProvider` and `pinsSupportedProvider`.
`pins_panel.dart` decrypts them through the timeline's ordering (`ChatController.describe`): a dialog on wide
windows, full screen under 680 px; unpin for moderators; a tap jumps through `pendingJumpProvider`. `message_row.dart`
offers Pin / Unpin (toolbar and long-press sheet) with `manage_messages`, and a pin mark beside the time. The
button is the layout id `messages.pins`; the default top bar is search, pins, members, and a layout customised
before does not get it by itself.

**Disappearing messages** (`docs/messages-chat.md#disappearing-messages`, capability `messages.disappearing.v1`,
`disappearingMessagesCapability`): a text or direct channel can make messages go after 1 day, 1 week or 4 weeks.
`ChannelsApi.setDisappearing` and `ChannelsController.setDisappearing` set it; `ChannelSummary.disappearAfter` and
`Channel.disappearAfter` read it, and `Channel.canSetDisappearing` is `manage_messages` or a direct channel. It
applies to messages sent afterwards, each carrying its own `expiresAtUtc` (`ChannelMessage`, `MessageUpdate`).
`ChannelGroups` records every cached message's expiry (`CryptoEngine.setMessageExpiry`; `decryptOrHeld`, `decrypt`
and `rememberSent` take `expiresAt`, and so does catching up on missed history). `ChatMessage.expiresAt`,
`withoutExpired` and `nextExpiry` (`models/message.dart`) let `ChatController` leave expired messages out of every
timeline it holds (it overrides its `state` setter) with one timer for the next to go. No event tells the client a
message went; it goes by its own clock. `features/chat/controllers/message_janitor.dart` has `keepMessagesProvider`
(`AppPrefs.keepMessagesDays`) and `messageJanitorProvider(serverId)`, which `notifications_binding` watches for
every server: at once and every minute it runs `CryptoEngine.forgetExpiredMessages`, and
`forgetMessagesSentBefore` when the person keeps less. `MessageSearch` forgets expired messages before each search.
`widgets/disappearing.dart` has `disappearingSupportedProvider`, `showDisappearingDialog` (which says people can
still copy or screenshot), `DisappearingBadge` (in `ChatTopBar.status`) and backs the channel menu's "Disappearing
messages…" (direct channels too). Settings > Chat has "Keep messages" (Forever, 1 year, 90 days,
30 days), which asks before erasing and travels to the person's other devices (`chat.keep_days` in the vault), each
of which asks too before it keeps less, unless it holds no messages yet (`holdsMessages`, `CryptoEngine.hasMessages`).

**Search** (`docs/messages-chat.md#searching`) runs on the device, because the server cannot read messages.
The index is an FTS5 table in the crypto store, beside the message cache (same file and key); a trigger
queues every message that enters the cache, and `MessageSearch.catchUp` reads the queue (`searchPending`,
`indexForSearch`) just before each search, so nothing runs in the background. What is deleted or edited
away leaves the index in the same transaction. The button is the layout id `messages.search` (shown only
when this device is set up for encryption there; Cmd/Ctrl+F opens it in a chat), and a result opens the
channel at the message through `pendingJumpProvider`. Only messages this device has decrypted are found.

**Deleting a message** (`ChatController.delete`) is offered by `canDeleteMessage` (`features/chat/models/
message.dart`): **your own message always** — no permission is consulted — and somebody else's only with
`manage_messages` (`Channel.canManageMessages`). Not optimistic; the server's tombstone is merged in, and
`mergeMessages` never lets a non-deleted copy overwrite a tombstone. Desktop shows a hover toolbar (react, reply, edit, pin, report, delete), touch a
long-press sheet (message text is `SelectableText` on desktop only, since selecting uses the same gestures). The
confirm dialog says the server owner keeps a copy — the server archives deleted text for its owner.

**Channels are managed from the sidebar.** `ChannelsController` has `create`/`rename`/`delete` (the echoed
`channel.*` event merges on id). Rename/delete are per-channel permissions (`Channel.canRename`/`canDelete`);
`create_channels` is server-wide, so it comes from `serverPermissionsProvider` (`RoleService.GetMyRoles`, re-read on
role events). The "+" and the per-channel menu (hover "…"/right-click on desktop, long-press on touch) appear
only when allowed; `channel_name_dialog.dart` pre-checks names with a copy of the server's policy and shows
server errors such as `channel_name_taken` inline.

**Order, categories and topics** (`docs/channels.md#order-categories-and-topics`, capability
`channels.layout.v1`). `ChannelList` carries `CategorySummary`s beside the channels; `Channel` has `position`,
`categoryId` and `topic`. `arrangeChannels` puts them in the server's order and `sectionsOf` (which replaced
`groupByType`) makes the sidebar's `ChannelSection`s: channels in no category grouped by type, then each
category. `ChannelsController` adds `setTopic`, `move` (optimistic, reverted on failure), `createCategory`,
`renameCategory`, `deleteCategory` and `moveCategory`, with `channelCategoriesProvider`; `channel.updated`
and `channel.layout` events feed it. It is all `rename_channels` server-wide (`canArrangeChannels`) plus the
capability. In the sidebar: drag a channel onto another or onto a heading (desktop only, since a long press
opens the menu on a phone), and the menus (Edit topic…, Move up/down, Move to category…, and rename, move,
delete on a category). The topic shows beside the name in the chat's top bar. Older servers have no
categories and order by name.

**Direct messages** (`docs/channels.md#direct-messages`, capability `channels.direct.v1`). The server's type
`direct` becomes `ChannelType.text` with `participantIds` (`Channel.isDirect`, `otherParticipant`), so the chat
pane, composer and encryption treat it as any text channel. `ChannelsController.openDirect` makes or finds one;
`ChannelsApi` has `openDirect`, `block`, `unblock` and `blocked`, and `blockedMembersProvider` holds the
blocks. `sectionsOf` and `moveChannel` leave direct channels out; `directChannels` lists them for the sidebar's
**Direct messages** section, where each is named after the other member (`channel_label.dart`: `@name`). The
member sheet shows `DirectMessageActions` (`widgets/direct_actions.dart`): **Message** and **Block** / **Unblock**
(with a confirmation), hidden without the capability or on yourself. `resolveChannel` never opens a direct
channel by itself: one that has just appeared is still being set up by whoever opened it, and joining its
encryption before they add this device would leave their first message unreadable. The owner and
administrators cannot see other people's; the server decides (`yourPermissions`). A direct channel has no pins
button. Notifications say "Direct message · server" instead of a channel name.

**Encryption groups run from the start.** `notifications_binding.dart` watches `channelGroupsProvider` for every
server, so each server's groups are running once the app is, not only after a chat is opened: this device's key
packages go up and Welcomes are taken. Without it, a member who had opened nothing could not be added to a new
group and could not read the first message sent to them, most visibly a first direct message.

History pages backwards through the server's opaque cursor — pass `nextCursor` back untouched, never
parse it (`next_cursor` on the wire; absent at the beginning of the channel). The chat pane exposes that as a "Load earlier messages" row at the top of the list.

**Notifications** (`docs/notifications.md`) say who wrote where, never what: messages are end-to-end
encrypted. Every signed-in server is followed on a hidden event stream (`EventStream` `visible` /
`setVisible` / `presenceSupported`, `openedServersProvider`), so a server shows the member online only
once it has been opened this run. Phones register with the push gateway each server names in its
handshake (`push_gateway_url`; https only, `pushGatewayOf` in `notifications_binding.dart`): nothing about
gateways is built into the app, and each server may name its own. Android also needs the four
`raindrop.fcm.*` Gradle properties, which identify the app to Google (`docs/mobile.md#notifications`).

**Reading and jumping** ([`docs/notifications.md`](docs/notifications.md)). With the channel on screen,
the app in front and the list at its newest message, `ChatView` sets `readingChannelProvider` (no
notification for what arrives there) and, 700 ms after the newest message changes, marks the channel
read. A tapped notification sets `pendingJumpProvider`; `ChatController.jumpTo` finds the message,
a few pages back or, with `history.around.v1`, by replacing the timeline with the page around it
(`ChatTimeline.newerCursor` / `isDetached`: it no longer reaches the present, so new messages are not
added). `loadNewer` and `jumpToPresent` lead back, from a "Load newer messages" footer and a "Jump to
present" button, and the message is highlighted for 2 s (`MessageRow.highlighted`).

**Files** ([`docs/attachments.md`](docs/attachments.md)) are end-to-end encrypted: each is encrypted
under its own key by the Rust core (`AttachmentCipher`), streamed up (`AttachmentsApi.upload`: one
`Upload` client stream from the server's `received_size`, in frames of its `frame_bytes`, resumed from
`GetUploadStatus` after a break), and described — key, name,
type, hash, a sender-made thumbnail — inside a `files` message, attested under v2. The composer's
paperclip and desktop drag-and-drop check every file against the server's `GetAttachmentPolicy`
first; it shows only with `attachments.v1`, `attach_files` in the channel, and encryption on this
device. Received files preview inline (image, video and audio through `core/media/`'s `MediaPlayback`: the system player
`video_player` on iOS, macOS and Windows (`SystemPlayback`), media_kit on Android and Linux; videos get
a thumbnail on every platform) only when the
server's `preview.extensions` lists them, `AttachmentPreviewRegistry` knows them (the plugin seam), and
the extension the sender declared to the server matches the name in the message; everything else is a
file card that saves, and nothing received is ever opened by the app. **A file's first bytes must be
what its extension says** (`core/media/file_signature.dart`, `checkFileContent`): the server never sees
plaintext, so the client checks it when queueing, uploading, opening and saving — a `.mp4` that is really
a program is not sent, never previewed, played or saved (a disguised program is blocked outright; any other mismatch saves only after a warning) (`docs/attachments.md#content-check`). Decrypted files live in a temporary
folder emptied at startup and exit.

### Members and presence

`MembersApi` wraps `MemberService`: `ListMembers` is every active member with a `presence` of `online` or
`offline` (the enum `raindrop.v1.Presence` on the wire, turned back into the name by `Wire.presence`). `MembersController` reads it once and then follows `member.joined`/`.renamed`/`.left`/
`.presence` events (presence is a state, applied as "set"), re-reading after every reconnect and
polling every fifteen seconds only while the stream is down. It is `autoDispose`, so the pane stops
following when it is hidden (which it is below 1056px unless toggled on; under 680px it is the right-hand
drawer, and the shell keeps the roster alive while that layout is up). `ChannelsController`
follows `channel.*` events the same way and re-reads its list on any role event, since a role change
can change what this account sees.

`PresenceStatus` (`features/members/models/member.dart`) is the enum the UI works in, parsed from the
wire name rather than from an index. It is **declared in the order the roster shows them**, and
`groupByPresence` sorts on that declaration order and then on username, lower-cased so `Zoe` sorts
next to `alice` instead of after every lower-cased name. Adding a status — `idle`, `doNotDisturb` —
means inserting a value in its rightful place here and a matching one on the server; neither side
persists the numbers, so there is nothing to migrate. A wire name this build has never heard of parses
to `offline`, the one bucket that claims nothing about somebody.

The server already returns the list sorted the same way, but the pane sorts again for itself: it has
to group under headings regardless, and a list that merely arrived in the right order is one refactor
away from arriving in the wrong one. Only the `online` status has a colour of its own in the theme
(`AppSurfaces.onlineIndicator`); everything else borrows a muted foreground rather than adding a
colour every theme JSON would have to define.

**Removing members.** `MembersApi` also has `remove` (kick with an end, or ban; `RemovalKind`), `unban`, `bans`,
`createInvite` (the code is returned once), `invites` and `revokeInvite`. The member sheet
(`features/roles/widgets/member_roles_sheet.dart`) shows `MemberRemovalActions`
(`features/members/widgets/member_removal.dart`): **Kick…** (1 hour, 1 day, 7 days) and **Ban…** (confirm), only
to callers holding `kick_members` / `ban_members` and never on yourself. `ModerationScreen`
(`/servers/:serverId/moderation`, "Removed members and invites") lists bans with *Let back in* and invites with
*Withdraw*, and *Make an invite* (any number of people, a week) shows the code once with *Copy*; Server
settings → Members links to it for a caller holding `kick_members`, `ban_members` or `create_invites`.
`ReportsScreen` (`/servers/:serverId/reports`, "Reported messages"; `reportsProvider` in
`features/members/controllers/reports_controller.dart`, capability `moderation.reports.v1`) lists reports Open or Closed,
paged, kept current by `message.reported` / `message.report_updated`; its menu resolves, dismisses or reopens (optional
note), jumps to the message, deletes it, kicks or bans the author (the dialogs are `askKickLength` / `confirmBan` in
`member_removal.dart`), and nothing closes a report by itself; Server settings → Members links to it for a caller
holding `administrator` (the owner included; `manage_messages` is not enough). A report's files
(`moderation.report_files.v1`): reporting reveals their keys only if the dialog said so (`report(revealFiles:)`),
and `ReportFiles` on each card fetches nothing until *Show N files*, then shows `reportAttachments` (numbered names,
`reportId` set, so `download(reportId:)`) in the chat's own previews. `openReportCountProvider` counts the open
ones ("50+" with pages left) for `OpenReportsBadge`, on that tile and beside the server's name in the sidebar.
`Wire.userState` maps `removed`, and `member.left` carries a `reason` (`left`, `kicked`, `banned`) the roster
ignores. See `docs/members-presence.md`.

**Profiles.** A member can set a picture (a square JPEG, 256 px, at most 60 KiB) and an "about" line (at most 190
characters) per server; usernames stay the only names. The server cannot read them (capability
`members.profiles.v1`, `profilesCapability`). `MembersApi.setProfile` and `profiles` (in batches of 12) carry the
sealed blobs, `MemberSummary.profileUpdatedAtUtc` says when a member's changed, and `member.profile` is the event.
The profile is sealed on the device (`IdentityCrypto.sealProfile` / `openProfile`) under a **profile key** derived
from the root secret and the server's pinned identity key (`IdentityCrypto.profileKey`), so every paired device has
the same one and nothing is synced. Others learn the key from the person's messages: `ChatController` puts it in
`MessagePayload.profileKey` on every text and files message it sends when the server has the capability, and
`ChannelGroups.decryptOrHeld` keeps a key (`CryptoEngine.rememberProfileKey`, announced on `profileKeysLearned`)
only for the member MLS proves sent the message, never from an update or a message the server credits to someone
else. Until a member has read a message from someone, they see that person's initial.
`features/members/controllers/profiles.dart` holds `profilesSupportedProvider`, `ownProfileKeyProvider` and
`profilesProvider` (per server: it fetches the profiles it can open after each ready or resync, on `member.profile`
and when a key is learned; `setOwn` saves your own). `MemberProfile` (`models/member_profile.dart`) encodes
`ProfileContent`, and `profilePictureFrom` makes the picture (middle square, run with `compute`; the photo's EXIF, its location included, is dropped). `MemberAvatar`
shows the picture or the initial in message rows, the member list, the sidebar's user panel and the member sheet;
tapping your own avatar in the user panel opens `showProfileEditor`. Known limits: no key rotation (someone who once
read a message from you keeps seeing your profile changes, even after a block), profiles are per server, and
decrypted profiles are kept in memory only and fetched again each launch. See `docs/members-presence.md#profiles`.

Presence comes from the server's event streams: a member is online while their client has its stream
open and heartbeating, so a client killed rather than closed reads as offline about a minute later, and
everybody reads as offline after a server restart until their clients reconnect. See the server's own
CLAUDE.md.

### Voice

Full detail: [`docs/voice.md`](docs/voice.md). The server decides who may join, speak, show their
camera and moderate; the media goes over the transport it names on join (`livekit`), behind
`core/voice/VoiceEngine`, so the rest of the app never imports the media library.

- **One call at a time, across servers**: `voiceCallProvider` (global, kept alive). It follows the
  session with `ref.listen`, not `watch` — renaming a server rebuilds its session, and a watch would end
  the call. It never auto-rejoins after being replaced by another device, removed, or the call ending;
  it ends with a `notice` the shell shows once.
- **Signalling goes through the server this client already pins** (`/api/channels/voice/signal`, relayed
  to LiveKit) — the one connection to the server that is not gRPC, because it is LiveKit's own
  WebSocket protocol; joining, leaving and mute are `VoiceService` calls. LiveKit's SDK opens its own sockets, so the pins are also installed process-wide:
  `PinRegistry` + `PinnedHttpOverrides` as `HttpOverrides.global` in `main.dart`, registered by
  `ServerSessionController` (and on `adopt`). LiveKit's own pinning option cannot trust a self-signed
  certificate — it checks chain and hostname first.
- **Mute/deafen are persisted settings** (`voiceSettingsProvider`), not call state: deafen mutes,
  undeafen restores the mic as it was, unmute while deafened undeafens. **Per-member volume, local
  mute and a hidden camera** (`memberAudioProvider` → `MemberMedia`, keyed `serverId/userId`) affect
  only what this person hears and sees, and follow them to their own devices through the vault (`VaultFollower`). Each remote member plays at `effectiveVolume` = own × output volume, capped at 2.0
  (libwebrtc source gain: 1 = as sent), 0 while deafened or locally muted.
- **The camera is call state, not a setting.** You cannot pre-arm a camera, so what is remembered is
  only *which* camera and *which* effect. Turning it on opens the camera-and-effects sheet first
  (a live preview; nothing is published while it is open), and then runs a handshake: tell the server,
  **wait for the media server's grant**, then publish — because a call token names the microphone only
  until the server adds the camera. A grant that never comes takes the claim back, so the roster never
  shows a camera nobody can see. Turning it off reverses the order, so the grant is never withdrawn
  from under a live track.
- **Screen sharing** (`voice.screen.v1`): a screen or a window on the desktops, the whole screen on a
  phone or tablet, with the camera's handshake (`startScreenShare`). A screen never carries sound; a
  window's sound only on Windows 11, through flutter_webrtc's process-tree loopback, refused for any
  window whose tree contains Raindrop (`windowAudioUnavailableReason`). **Nobody's share is received
  until it is watched** (`disable()` on publish): a card with **Watch**, then the large stage. The
  picker's "Also share this window's sound" checkbox is the sharer's consent — unticked every time.
  Adaptive stream and dynacast are on, which is why the feed list never reads `publication.enabled`.
  See `docs/voice.md#screen-sharing`.
- **A share's quality is a ceiling, and "automatic" is three versions sent at once.** The sharer picks
  Auto (up to 1080p at 30) or a maximum — 480p/720p/1080p at 15/24/30/60 (`VoiceShareQuality`,
  remembered). A share always goes out as a three-version VP8 simulcast ladder (`shareLadder`); the
  media server sends each viewer the largest version *their* connection carries, and the sharer's own
  upload simply stops filling the top one. Nothing in the app measures a connection. **Always three
  versions**, because the count is fixed at publish — that is what lets `setScreenShareQuality` re-aim
  a running share without recapturing. `_ShareSendGuard` owns every encoder's scale, frame rate and
  bitrate outright, from the size really being captured (livekit_client sizes a desktop share from
  what it asked for, not what it got), and reports what is really going out
  (`voiceShareSendStatsProvider`), including *why* it is below the ceiling. Three ceilings apply, lowest
  wins (`voiceShareLimitProvider`): the sharer's, the server owner's (`VoiceRoster.shareLimit` —
  **honoured by this client, not enforced by the server**, which never sees encrypted media) and the
  platform's (iOS: 30 fps). A viewer can also pin a share to a smaller version, for themselves only.
- **On a phone the system's consent comes before the server is told** (`prepareScreenCapture`), and is
  handed back if the share does not start. Android: MediaProjection consent before *every* share, and
  the call's foreground service takes the `mediaProjection` type only while a share runs
  (`CallSessionHost.setScreenCapture`); a capture the system ended is noticed by watching the capture's
  virtual display, since nothing reports it. iOS: a Broadcast Upload Extension (`ios/RaindropBroadcast`)
  hands each frame to the app through an App Group socket — the app encodes and encrypts, the extension
  never touches the network — and `BroadcastManager().shouldPublishTrack` must stay false or LiveKit
  publishes a share of its own around the handshake. See `docs/voice.md#on-a-phone` and
  `docs/mobile.md#sharing-the-screen`.
- **Hiding somebody's camera really stops the stream** (`publication.disable()`, not a hidden widget),
  saving the bandwidth as well as the screen space, and it is re-applied on every republish so it does
  not leak when they turn their camera off and on. `unsubscribe()` is kept for the untrusted case.
- **Camera effects run on macOS, iOS and Android**, and nothing is forked to make them: flutter_webrtc's
  per-frame hook is already public natively (`addProcessing:` / `addProcessor`) and only its Dart layer
  never uses it, so `native/raindrop_camera_effects` is a small plugin of ours that reaches it. Frames
  never come through Dart — `core/video/camera_effects_engine.dart` hands the platform a Rust handle and
  a function address, and the capture thread does the rest. The effects themselves are
  `../RaindropCrypto`'s `raindrop_video`, whose segmentation model is committed, so effects are on by
  default on those three. **A build with no model offers no effect at all** rather than a wrong one —
  that is `cameraEffectsAvailable`, the platform answer `canUseCameraEffects` plus what the native side
  says it has. Windows and Linux have no processor chain to insert into, and are still to do.
- **Calls are end-to-end encrypted** on a server with `e2ee.voice.v1`: the media key comes from the
  voice channel's MLS group (`ChannelGroups.mediaKey`, before joining — no key, no join), LiveKit's
  frame cryptor uses it (`VoiceEngine.connect(mediaKey:)`, `setMediaKey` on every epoch change), the
  lowest member id in the call rotates it every 10 minutes, unencrypted or undecryptable audio is kept
  silent, and `VoiceConnectionBar` shows a lock. See `docs/voice.md#end-to-end-encrypted-calls`.
- **"Mute for everyone"** needs server-wide `mute_members` (`serverPermissionsProvider`), and is
  enforced by the server; it arrives back as `voice.state`.
- `voiceRosterProvider(serverId)` follows `voice.state` / `voice.left` / `channel.deleted` and drives
  the sidebar's per-channel participant list and the voice view. Selecting a voice channel opens the
  view; joining is its button.
- **Calls survive the app leaving the screen on a phone**, and a call the network drops is rejoined
  (five tries over ~30s) rather than ended. The two platforms want opposite things for the first —
  iOS a background mode in `Info.plist`, Android a `microphone` foreground service — so both go
  through `core/voice/CallSessionHost`, which every platform has a real host for
  (`InactiveCallSessionHost` is left for tests). See `docs/mobile.md`.
- **A rejoin keeps the OS session open** (`_teardown(keepSession: true)`, saying "reconnecting"):
  Android will not start a microphone foreground service again from the background, nor iOS a Live
  Activity. The session carries the whole call as a glance shows it (`describeCall`), re-sent only when
  it really changes, with only the app lock's generic words while locked. Showing it outside the app
  is built on the desktops (a Mac's notch and menu bar, Windows' notification-area icon, Linux's tray;
  written in each runner, not with `tray_manager`) and on iOS (a Live Activity: `ios/Runner/CallActivity.swift`
  starts and updates it, the `apple/RaindropLiveActivity` sources draw it, and swiping the app away
  ends it) and on macOS 27.3+ (the same Live Activity, started by `macos/Runner/MacCallActivity.swift`
  and drawn by a macOS widget extension, falling back to the notch or menu bar; a click sends the
  `open` action, which selects the call's server and voice channel), and on Android (`CallForegroundService`: a `CallStyle` notification with Mute and Leave, a
  status bar chip and a requested Live Update, a plain ongoing one when the person turns it off, and
  swiping the app away ends the call): `docs/background-and-live-calls.md`. Quitting is never done by
  `AppResidency`; every way out goes through Flutter's exit request, where `leaveNow` leaves the call.
- **Hanging up lets go of every device at once.** The microphone, camera and share stop immediately,
  without `Room.disconnect()`, which waits 10 s for an acknowledgement before stopping the tracks.
  **Quitting the app leaves the call first** (`leaveNow`, bounded to 1.5 s), and the server drops a
  crashed client after 5 s without a signalling connection. Watchers forget a share when its sharer
  leaves the call, and the full view closes itself. See `docs/voice.md`.

### What's still missing

- Push-to-talk, **camera effects on Windows and Linux** (they run on macOS, iOS and Android), a
  window's sound on macOS and Linux, sixty frames a second from an iOS screen share, a hardware codec
  for shares, microphone gain.
- **Showing a call outside the app:** macOS 27.3's Live Activities are built but untried with a real
  call, and building macOS needs Xcode 27.3. The three desktops show it and stay running with the window
  closed (the notch and menu bar, the
  notification-area icon, the tray), an iPhone or iPad shows it as a Live Activity and an Android phone
  as a call notification; the Mac, the Live Activity and Android's notification are not yet tried with
  a real call (and Settings does not yet show when Android's promotion is turned off for the app), and the Windows and Linux runners are
  built in CI but have never been run — see
  `docs/background-and-live-calls.md`.
- **Notifications** are built (`docs/notifications.md`); what is left: opening a Windows toast when the
  app is not running (activation is in-process only), and that iOS clear pushes are best effort. Full-text
  previews are deliberately not done: messages are end-to-end encrypted.

The full, maintained inventory is [`docs/roadmap.md`](docs/roadmap.md) — update it in the same change
that closes one of these.

### Wire format

Protobuf over gRPC, nothing else (see `docs/wire-format.md` and RaindropProto's conventions): UUIDs as
lower-case strings, `Timestamp`s, crypto blobs as `bytes`, open sets (permissions, channel types, leave
reasons, capabilities) as strings, closed sets as enums that `Wire` turns back into names, and refusals
as gRPC statuses whose `ErrorInfo.reason` becomes `ApiException.code`. There is no JSON on the wire and
no `dio`.

The plaintext *inside* an end-to-end encrypted message (`core/crypto/message_payload.dart`) is protobuf
too — version byte `0x02`, then `raindrop.v1.MessagePayload`. Version 1 was MessagePack and is still
read (its first byte is a map marker, never `0x02`), so `msgpack_dart` stays for that alone. The
attestation bytes are built from fields, not from either encoding, so reports verify the same.
