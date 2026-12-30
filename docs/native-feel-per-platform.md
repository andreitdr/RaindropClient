# Native feel per platform

RaindropClient has one widget tree for every OS. This page covers the pieces that adapt it: where platform checks
live, the controls and sheets that change shape, the layout that follows the window's width, and what each
platform's own code does.

## Contents

- [Platform checks: `platform_info.dart`](#platform-checks-platform_infodart)
  - [Which platform](#which-platform)
  - [Calls, camera and media](#calls-camera-and-media)
  - [Screen sharing](#screen-sharing)
  - [Identity and settings](#identity-and-settings)
- [Adapting the interface](#adapting-the-interface)
  - [Adaptive controls: `adaptive.dart`](#adaptive-controls-adaptivedart)
  - [Sheets, popovers and dialogs](#sheets-popovers-and-dialogs)
  - [Readable width and density](#readable-width-and-density)
  - [What Flutter already adapts](#what-flutter-already-adapts)
- [The responsive shell](#the-responsive-shell)
- [What is not shared](#what-is-not-shared)
  - [Showing a call outside the app](#showing-a-call-outside-the-app)
  - [Staying running with the window closed](#staying-running-with-the-window-closed)
- [Notifications](#notifications)
- [Local network](#local-network)
- [Related](#related)

## Platform checks: `platform_info.dart`

[`platform_info.dart`](../lib/core/platform/platform_info.dart) is the only file allowed to branch on
`Platform`/`defaultTargetPlatform`. Everything else asks it a question, so a new target only needs updating here.
One place does not follow this yet: `SyncListener` (`core/sync/sync_link.dart`) checks `Platform` itself, to bind its
port differently on macOS and iOS.

### Which platform

- `currentPlatform` is a `RaindropPlatform` (`ios`, `macos`, `android`, `windows`, `linux`, `web`).
- `isApplePlatform` is iOS or macOS, which get Cupertino-flavored chrome (nav bars, action sheets, switches), because
  that is what "native feel" means there.
- `isDesktopPlatform` is macOS, Windows or Linux.
- `isMobilePlatform` is iOS or Android.
- `isRunningOnWeb` and `operatingSystemName`.

### Calls, camera and media

- `canChooseAudioDevices`: desktop only. Whether the app may pick the microphone and speakers for a call. Phones route
  audio themselves. See [Voice](voice.md).
- `canUseSpeakerphone`: phones only. Whether a call can be moved between the earpiece and the loudspeaker. It is never
  offered alongside `canChooseAudioDevices`; they are each platform's answer to the same question. See
  [Android and iOS](mobile.md#the-speaker).
- `canChooseCamera`: true everywhere. A phone's front and back cameras are two devices the person chooses between,
  while audio routing is the OS's business.
- `canUseCameraEffects`: whether this platform has somewhere to put a frame processor. macOS, iOS and Android do.
  Windows and Linux have no chain between the capturer and the video source, though the camera itself works
  everywhere. This is only the platform half of the answer. `cameraEffectsAvailable`
  (`core/video/camera_effects_engine.dart`) adds whether the build carries a segmentation model, and the camera sheet
  reads that one, so a build without a model offers no effect instead of blurring the wrong shape. See
  [Voice](voice.md#camera-effects).
- `playsMediaThroughSystemPlayer`: iOS, macOS and Windows, where video and audio attachments play through the system's
  own player. Android and Linux use media_kit. See [Attachments](attachments.md#platform-notes).
- `supportsMacLiveActivities`: a Mac on macOS 27.3 or later (`macLiveActivitiesMinimum`), which can show a call as a
  Live Activity.

### Screen sharing

- `canShareScreen`: every platform Raindrop runs on.
- `sharesWholeDeviceOnly`: phones and tablets, which share everything on the screen. There is nothing to pick between,
  so the picker only says what will be seen (a sheet on a phone, a dialog on a tablet).
- `maximumShareFrameRate`: 30 on iOS, whose screen comes through a broadcast extension. There is no limit elsewhere.
- `needsScreenCapturePermission`: macOS, which asks for Screen Recording.
- `windowAudioUnavailableReason(windowId)`: why a window's own sound cannot be shared, or null. It can be only on
  Windows 11, and not for a window whose process tree contains Raindrop.
- `isThisAppsWindow` and `isWindowStillOpen` answer the share picker.

The Windows half of the window checks is `core/platform/windows_processes.dart` (`dart:ffi`). It never branches on the
platform itself, and loads nothing until called. See [Voice](voice.md#screen-sharing).

### Identity and settings

- `canScanCodes`: whether the camera can read another device's pairing code. It can on iOS, Android and macOS.
- `cloudBackupPlatform`: where an end-to-end encrypted copy of the identity can be kept. It is the keychain on Apple's
  platforms, Block Store on Android, and null on Windows, Linux and a Mac using the login keychain. See
  [Identity](identity.md#cloud-backup).
- `usesLoginKeychain`: whether this Mac build is signed ad hoc and so keeps its secrets in the
  [login keychain](identity.md#the-login-keychain-on-released-macs).
- `keepRunningSettingTitle`, `keepRunningSettingDetail`, `showCallSettingTitle` and `showCallSettingDetail` word the
  [Background settings](settings.md#background) for each platform.

## Adapting the interface

### Adaptive controls: `adaptive.dart`

[`adaptive.dart`](../lib/core/widgets/adaptive.dart) covers the few widgets Flutter doesn't adapt by itself:

- `AdaptiveSwitch` is a `CupertinoSwitch` on Apple platforms and a Material `Switch` elsewhere. Its `onChanged` is
  nullable: null shows it disabled.
- `AdaptiveActivityIndicator` is a `CupertinoActivityIndicator` or a Material `CircularProgressIndicator`.
- `showAdaptiveConfirm(context, {title, message, confirmLabel, destructive})` is a confirm/cancel dialog styled per
  platform (`CupertinoAlertDialog` or `AlertDialog`). It returns `true` only when the confirming action is picked.
- `showAdaptiveQuestion(context, {title, message, confirmLabel, declineLabel, destructive, withdrawn})` is the same for
  a question the app raises by itself. Only its two buttons close it. It returns null when it went away without an
  answer (`withdrawn` completed, or another dialog opened over it). See
  [Device sync](device-sync.md#nothing-is-erased-without-asking).

### Sheets, popovers and dialogs

A bottom sheet suits a phone, where it rises to the thumb. With a pointer, or on a tablet's wide screen, it stretches a
few rows across the whole window, far from what was clicked. So nothing opens one directly;
[`adaptive_sheet.dart`](../lib/core/widgets/adaptive_sheet.dart) decides.

`prefersBottomSheet(context)` is true on a phone: `isMobilePlatform` and a window whose *shorter* side is under
**600px** (Material's compact class), so a phone turned on its side is still a phone. It is false for a desktop window,
however narrow, and for a tablet.

`showAdaptiveSheet(context, builder:, anchor:, maxWidth:, maxHeight:, contentPadding:)` then shows one of three:

- **A bottom sheet** with a drag handle, where `prefersBottomSheet`.
- **A popover**, when given an `anchor`: a global `Rect`, from `anchorRectOf(context)` for a widget or a press position
  as a zero-sized rect. It opens on whichever side of the anchor has more room, its top level with the anchor's, or
  above or below an anchor too wide to sit beside, and always inside the screen. It is a `PopupRoute` with no dimming,
  dismissed by clicking outside it or Escape.
- **A centred dialog**, without an anchor.

The popover and the dialog are at most `maxWidth` × `maxHeight`, and add `contentPadding` to stand in for the handle's
space.

It is used by the member card ([Roles](roles.md#roles-from-the-member-list), beside the member's row), a message's touch
actions and the emoji picker (where the finger pressed), the voice member menu's fallback, and the phone and tablet
screen-share picker. The camera sheet and the voice member menu ask `prefersBottomSheet` themselves, since their desktop
forms (a dialog, a menu at the pointer) were already written.

### Readable width and density

Pages of settings, lists and forms keep their content in a centred column at most **720px** wide (`kReadableWidth`), so
a wide window does not spread a label and its switch to opposite edges. These are Device settings, Identity & devices,
Server settings, the theme editor, Roles and the role editor, Removed members and invites, and Reported messages.

They use `readablePadding(context)` ([`readable_width.dart`](../lib/core/widgets/readable_width.dart)). It is padding on
the page's `ListView`, not a box around it, so the scrollbar stays at the window's edge and the whole width scrolls.
`readablePaddingFor(width)` is the same for a list whose width is not the window's: the settings shell's content pane,
beside its [navigation pane](settings.md#the-navigation-pane-on-wide-windows) from 840px wide. The first-run screens
(welcome, pairing, recovery, connecting and signing in) already keep to 420px.

`AppTheme` sets `VisualDensity.compact` on the desktops and `standard` on phones and tablets, so rows, buttons and fields
are sized for a pointer or for a finger.

### What Flutter already adapts

- Sliders use Flutter's own `Slider.adaptive`, such as the per-member and output volume sliders in [Voice](voice.md).
- Page-transition style and scroll physics (bouncing or clamping) come from `MaterialApp`'s default behavior on each
  platform.

## The responsive shell

[`HomeShell`](../lib/features/home/screens/home_shell.dart) is responsive by width, not by platform. A `LayoutBuilder`
collapses the four-pane layout (server rail → channel sidebar → chat → optional member list) into a single pane under
**680px**. The server rail and channel list go behind a left-hand `Drawer`, and the member list behind a right-hand one,
opened by the top bar's **Members** button or a swipe in from the right edge. The same code serves phones and small
windows, so there is no separate mobile codebase.

Above 680px the panes' order and widths come from the user's saved [layout](layout.md). Whether the member list shows by
itself is derived from those widths: it shows while the chat keeps at least **440px** (`kMinContentWidth`) beside it,
which is a 1056px window at the default widths. Otherwise it folds behind the **Members** button, wherever the layout put
it. See [Members & presence](members-presence.md).

## What is not shared

Five things a phone or desktop does could not be covered by a responsive layout. Each sits behind its own seam, not a
branch at the call site:

| What | Seam | Why |
|---|---|---|
| Keeping a call alive off screen, and [showing it there](#showing-a-call-outside-the-app) | `CallSessionHost` (`core/voice/`) | iOS needs static configuration to keep it running, Android a foreground service, desktop nothing |
| Re-reading everything after suspension | `AppLifecycleListener` → `EventStream.resubscribe()` | A suspended phone may have missed any number of events; a fresh `ready` makes every controller re-read |
| [Staying running with the window closed](#staying-running-with-the-window-closed) | `AppResidency` (`core/platform/`) | On a desktop the close button decides: hide to an icon, or quit |
| Earpiece or loudspeaker | `VoiceEngine.setSpeakerphone` | Desktop picks a device instead; phones have no picker |
| Telling the person about a message | `NotificationHost` (`core/notifications/`) | Every platform has its own notification system, and phones are also pushed to ([below](#notifications)) |

Each does nothing on a platform that does not need it: `NoAppResidency`, a lifecycle state that never leaves `resumed`, a
button that draws nothing. Full detail is in [Android and iOS](mobile.md) and
[Background and live calls](background-and-live-calls.md).

### Showing a call outside the app

`CallSessionHost` also shows the call outside the app and takes its controls back.

| Platform | Host | What shows |
|---|---|---|
| iOS | `IosCallSessionHost` | A Live Activity, drawn by a widget extension |
| Android | `AndroidCallSessionHost`, `CallForegroundService.kt` | A call notification (`CallStyle`) with Mute and Leave |
| macOS 27.3+ | `MacCallSessionHost` | A Live Activity, drawn by the shared widget extension |
| Older macOS | `MacCallSessionHost` | The notch or the menu bar |
| Windows | `DesktopCallSessionHost` | The notification-area icon's tooltip and menu |
| Linux | `DesktopCallSessionHost` | The tray's menu and a timer label |

The person may turn three of these off:

- On iOS, "Show calls as a Live Activity".
- On macOS 27.3 and later, the same setting. With it off, or whenever there is no activity, the Mac shows the call in the
  notch or the menu bar.
- On Android, "Show calls in the status bar". Android 12+ draws the call notification as a status bar chip and Android 16
  as a Live Update; with the setting off it is a plain ongoing notification. Swiping the app away ends the call.

### Staying running with the window closed

`DesktopAppResidency` implements this on all three desktops: a menu bar item on macOS, a notification-area icon on
Windows and a tray icon on Linux. Each is written in its runner, not with `tray_manager`, whose build hook compiles a
large C++ library for every target. A phone has `NoAppResidency`. The Windows and Linux runners build in CI and have not
yet been run.

## Notifications

`NotificationHost` is written by hand in each runner, like the tray and the call surfaces, and answers the one method
channel `raindrop/notifications`: `requestPermission`, `show`, `cancelChannel`, `cancelServer` and `takeLaunchTap`, with
`tap` coming back when the person opens one. Phones add the push token and key calls. One notification is kept per
channel, so a channel's messages group and reading it takes them down. What they say, and how the rest works, is in
[Notifications](notifications.md).

| Platform | Where | How |
|---|---|---|
| macOS | `macos/Runner/Notifications.swift` | `UNUserNotificationCenter`, one thread per channel |
| Windows | `windows/runner/notifications.cpp` | Toasts through the WRL COM interfaces |
| Linux | `linux/runner/notifications.cc` | `org.freedesktop.Notifications` over GDBus |
| Android | `MessageNotifications.kt`, `RaindropMessagingService.kt` | A notification channel `raindrop.messages`, and FCM pushes ([Android and iOS](mobile.md#notifications)) |
| iOS | `ios/Runner/Notifications.swift`, the `RaindropNotificationService` extension | APNs pushes ([Android and iOS](mobile.md#notifications)) |

- **macOS** threads are `serverTag/channelId`, so Notification Center groups them. Opening one brings the window forward.
  A Mac is never pushed to: the app keeps running with its window closed.
- **Windows** needs an AppUserModelID, which an unpackaged app does not have. The app registers `Raindrop.Client` (with a
  display name) under `HKCU\Software\Classes\AppUserModelId` at startup. **Activation is in-process only**: a click is
  handled while the app runs, and nothing launches the app from a toast.
- **Linux** replaces a channel's earlier notification instead of stacking them, by passing its id as `replaces_id`.

## Local network

Finding the person's other devices on the network ([Device sync](device-sync.md)) is DNS-SD through the `bonsoir`
package, so each platform answers with its own service: Bonjour on iOS and macOS, `NsdManager` on Android, the DNS API on
Windows, Avahi on Linux.

| Platform | Needs |
|---|---|
| iOS, macOS | `NSLocalNetworkUsageDescription` and `NSBonjourServices` (`_raindrop-sync._tcp`) in `Info.plist` |
| Android | No permission while `targetSdk` is 36; `ACCESS_LOCAL_NETWORK` from 37 |
| Windows | No manifest entry or `Info.plist` key |
| Linux | The Avahi daemon. The `.deb` and `.rpm` recommend it, like the tray library |

iOS and macOS ask the first time the app looks, which is when a device is first paired. macOS releases are ad-hoc signed,
and Apple (TN3179) says the permission is unreliable then. The iOS simulator does not ask.

Not tried on real hardware: iOS's question, Android, Windows and Linux.

## Related

- [Android and iOS](mobile.md): what a phone needs, in full.
- [Theming](theming.md): colours and shapes, the same on every platform.
- [Architecture overview](architecture-overview.md): where `core/platform/` and `core/widgets/` sit in the folder layout.
