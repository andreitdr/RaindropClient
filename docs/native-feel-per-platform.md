# Native feel per platform

Nothing in RaindropClient builds separate UI trees per OS. Instead, a small number of focused pieces
adapt the one widget tree:

## `core/platform/platform_info.dart` — the only place that branches on OS

[`platform_info.dart`](../lib/core/platform/platform_info.dart) is the *only* file allowed to branch on
`Platform`/`defaultTargetPlatform` in the whole app. Everywhere else asks it a question instead of
re-deriving the check:

- `currentPlatform` → `RaindropPlatform` (`ios`, `macos`, `android`, `windows`, `linux`, `web`)
- `isApplePlatform` — iOS or macOS: gets Cupertino-flavored chrome (nav bars, action sheets, switches),
  because that's what "native feel" means there.
- `isDesktopPlatform` — macOS, Windows, or Linux.
- `isMobilePlatform` — iOS or Android.
- `canChooseAudioDevices` — desktop only: whether the app may pick the microphone and speakers for a
  call (phones route audio themselves). See [Voice](voice.md).
- `canChooseCamera` — **true everywhere**, unlike the audio devices: a phone's front and back cameras
  are two devices and choosing between them is the whole point, where audio routing is the OS's
  business.
- `canUseCameraEffects` — whether this platform has somewhere to put a frame processor: macOS, iOS and
  Android do, Windows and Linux have no chain between the capturer and the video source. The camera
  itself works everywhere. This is only the platform half of the answer — `cameraEffectsAvailable`
  (`core/video/camera_effects_engine.dart`) adds whether the build carries a segmentation model, and
  that is what the camera sheet reads, so a build without one offers no effect rather than one that
  would blur the wrong shape. See [Voice](voice.md#camera-effects).
- `canShareScreen` — every platform Raindrop runs on. `sharesWholeDeviceOnly` — phones and tablets,
  which share everything on the screen and have nothing to pick between, so the picker only says what
  will be seen there (a sheet on a phone, a dialog on a tablet). `maximumShareFrameRate` — 30 on iOS, whose screen comes through a broadcast extension; no
  limit elsewhere. `needsScreenCapturePermission` — macOS, which asks for Screen Recording.
- `windowAudioUnavailableReason(windowId)` — why a window's own sound cannot be shared, or null: only
  on Windows 11, and not for a window whose process tree contains Raindrop. `isThisAppsWindow` and
  `isWindowStillOpen` answer the share picker. The Windows half of these is
  `core/platform/windows_processes.dart` (`dart:ffi`; it never branches on the platform itself, and
  loads nothing until called). See [Voice](voice.md#screen-sharing).
- `canUseSpeakerphone` — phones only: whether a call can be moved between the earpiece and the
  loudspeaker. Deliberately never offered alongside `canChooseAudioDevices`; they are each platform's
  answer to the same question. See [Android and iOS](mobile.md).
- `canScanCodes` — whether the camera can read another device's pairing code.
- `isRunningOnWeb`, `operatingSystemName`

Keeping every check in one file means a new target only needs updating here.

## `core/widgets/adaptive.dart` — swapping controls, not screens

[`adaptive.dart`](../lib/core/widgets/adaptive.dart) covers the handful of widgets Flutter doesn't
already adapt automatically:

- `AdaptiveSwitch` — `CupertinoSwitch` on Apple platforms, Material `Switch` elsewhere. Its `onChanged`
  is nullable: null shows it disabled.
- `AdaptiveActivityIndicator` — `CupertinoActivityIndicator` vs. a Material `CircularProgressIndicator`.
- `showAdaptiveConfirm(context, {title, message, confirmLabel, destructive})` — a confirm/cancel dialog
  styled per platform (`CupertinoAlertDialog` vs. `AlertDialog`), returning `true` only when the
  confirming action is picked.
- `showAdaptiveQuestion(context, {title, message, confirmLabel, declineLabel, destructive, withdrawn})` — the same for
  a question the app raises by itself: only its two buttons close it, and it returns null when it went away without an
  answer (`withdrawn` completed, or another dialog opened over it). See
  [Device sync](device-sync.md#nothing-is-erased-without-asking).

## Sheets, popovers and dialogs

A bottom sheet suits a phone — it rises to where the thumb is — and nothing else: with a pointer, or on a
tablet's wide screen, it stretches a few rows across the whole window, far from what was clicked. So
nothing opens one directly; [`adaptive_sheet.dart`](../lib/core/widgets/adaptive_sheet.dart) decides:

- `prefersBottomSheet(context)` — a phone: `isMobilePlatform` and a window whose *shorter* side is under
  **600px** (Material's compact class), so turning a phone on its side keeps it a phone. A desktop
  window is never one, however narrow; a tablet is not either.
- `showAdaptiveSheet(context, builder:, anchor:, maxWidth:, maxHeight:, contentPadding:)` — a bottom sheet
  with a drag handle where `prefersBottomSheet`; otherwise, given an `anchor` (a global `Rect`:
  `anchorRectOf(context)` for a widget, or a press position as a zero-sized rect), a **popover** beside
  it — on whichever side has more room, its top level with the anchor's, or above or below an anchor
  too wide to sit beside, always inside the screen — and without one a centred dialog. Both are at most
  `maxWidth` × `maxHeight`, and add `contentPadding` to stand in for the handle's space. The popover is
  a `PopupRoute` with no dimming, dismissed by clicking outside it or Escape.

Used by the member card ([Roles](roles.md#roles-from-the-member-list): beside the member's row), a
message's touch actions and the emoji picker (where the finger pressed), the voice member menu's
fallback, and the phone/tablet screen-share picker. The camera sheet and the voice member menu ask
`prefersBottomSheet` themselves, since their desktop forms (a dialog, a menu at the pointer) were already
written.

## Readable width and density

Pages of settings, lists and forms — Device settings, Identity & devices, Server settings, the theme
editor, Roles and the role editor, Removed members and invites, Reported messages — keep their content in
a centred column at most **720px** wide (`kReadableWidth`) through `readablePadding(context)`
([`readable_width.dart`](../lib/core/widgets/readable_width.dart)), so a wide window does not spread a
label and its switch to opposite edges. It is padding on the page's `ListView`, not a box around it, so
the scrollbar stays at the window's edge and the whole width scrolls. `readablePaddingFor(width)` is the
same for a list whose width is not the window's — the settings shell's content pane, beside its
[navigation pane](settings.md#the-navigation-pane-on-wide-windows) from 840px wide. The first-run screens (welcome, pairing, recovery,
connecting and signing in) already keep to 420px.

`AppTheme` sets `VisualDensity.compact` on the desktops and `standard` on phones and tablets: rows,
buttons and fields sized for a pointer or for a finger.

Sliders use Flutter's own `Slider.adaptive` (the per-member and output volume sliders in
[Voice](voice.md)), so no wrapper was needed for them.

Page-transition style and scroll physics (bouncing vs. clamping) come for free from Flutter's default
`MaterialApp` behavior per platform — nothing had to be written for those.

## The responsive shell

[`HomeShell`](../lib/features/home/screens/home_shell.dart) is responsive **by width, not by
platform**: a `LayoutBuilder` collapses the four-pane desktop layout (server rail → channel sidebar →
chat → optional member list) into a single pane under **680px**: the server rail and channel list
behind a left-hand `Drawer`, the member list behind a right-hand one (the top bar's **Members** button,
or a swipe in from the right edge). This is what makes
phones and small windows usable without a separate mobile codebase — the same layout code runs
everywhere, and the breakpoint (not the OS) decides which arrangement to render.

Above 680px the panes' order and widths come from the user's saved [layout](layout.md). Whether the
member list shows by itself is derived from those widths: it shows while the chat keeps at least
**440px** (`kMinContentWidth`) beside it — a 1056px window at the default widths — and otherwise folds
behind the **Members** button, wherever the layout put it. See [Members & presence](members-presence.md).

## What is *not* shared

Five things a phone or desktop does that the shared UI could not paper over with a responsive layout,
so each sits behind its own seam rather than a branch at the call site:

| | Seam | Why |
|---|---|---|
| Keeping a call alive off screen, and showing it there | `CallSessionHost` (`core/voice/`) | iOS needs static configuration to keep it running, Android a foreground service, desktop nothing; showing the call outside the app (and taking its controls back) goes through the same seam. On iOS it is a Live Activity (`IosCallSessionHost`, with a widget extension drawing it; the person may turn it off, "Show calls as a Live Activity"). On Android it is a call notification (`CallStyle`, with Mute and Leave) that Android 12+ draws as a status bar chip and Android 16 as a Live Update, which the person may turn off ("Show calls in the status bar"; off, it is a plain ongoing notification) (`AndroidCallSessionHost`, `CallForegroundService.kt`); swiping the app away ends the call. On macOS 27.3 and later it is a Live Activity (`MacCallSessionHost`, drawn by the shared widget extension; the person may turn it off, and an older Mac, or one with no activity, shows the call in the notch or the menu bar instead), on Windows in the notification-area icon's tooltip and menu, on Linux in the tray's menu and a timer label (`DesktopCallSessionHost`) |
| Re-reading everything after suspension | `AppLifecycleListener` → `EventStream.resubscribe()` | A suspended phone may have missed any amount of events; a fresh `ready` makes every controller re-read |
| Staying running with the window closed | `AppResidency` (`core/platform/`) | A desktop decides by what its close button does: hide to a menu bar / notification area / tray icon, or quit. Implemented on all three desktops by `DesktopAppResidency`: a menu bar item on macOS, a notification-area icon on Windows, a tray icon on Linux, each written in its runner (not with `tray_manager`, whose build hook compiles a large C++ library for every target); a phone has `NoAppResidency`. Windows and Linux are not yet built or run |
| Earpiece vs. loudspeaker | `VoiceEngine.setSpeakerphone` | Desktop picks a device instead; phones have no picker |
| Telling the person about a message | `NotificationHost` (`core/notifications/`) | Every platform has its own notification system; each runner implements the one `raindrop/notifications` method channel, and phones are also pushed to (see [below](#notifications)) |

Each is inert off the platform that needs it — `NoAppResidency`, a lifecycle state that never
leaves `resumed`, a button that draws nothing — so the desktop builds are unchanged by their
existence. Full detail: [Android and iOS](mobile.md) and
[Background and live calls](background-and-live-calls.md).

## Notifications

`NotificationHost` is written by hand in each runner, like the tray and the call surfaces, and answers
the one method channel `raindrop/notifications`: `requestPermission`, `show`, `cancelChannel`,
`cancelServer` and `takeLaunchTap`, with `tap` coming back when the person opens one. One notification
is kept per channel, so a channel's messages group and reading it takes them down. What they say, and
how the rest works, is in [Notifications](notifications.md).

| Platform | Where | How |
|---|---|---|
| macOS | `macos/Runner/Notifications.swift` | `UNUserNotificationCenter`, one thread per channel (`serverTag/channelId`) so Notification Center groups them. Opening one brings the window forward. Never pushed to: the app keeps running with its window closed |
| Windows | `windows/runner/notifications.cpp` | Toasts through the WRL COM interfaces. The app registers its AppUserModelID `Raindrop.Client` (with a display name) under `HKCU\Software\Classes\AppUserModelId` at startup, since an unpackaged app has none. **Activation is in-process only**: a click is handled while the app runs, and nothing launches the app from a toast |
| Linux | `linux/runner/notifications.cc` | `org.freedesktop.Notifications` over GDBus. One notification per channel, replaced rather than stacked by passing the earlier one's id as `replaces_id` |
| Android | `MessageNotifications.kt`, `RaindropMessagingService.kt` | A notification channel `raindrop.messages`; FCM pushes. See [Android and iOS](mobile.md#notifications) |
| iOS | `ios/Runner/Notifications.swift`, the `RaindropNotificationService` extension | APNs pushes. See [Android and iOS](mobile.md#notifications) |

## Local network

Finding the person's other devices on the network ([Device sync](device-sync.md)) is DNS-SD through the `bonsoir`
package, so each platform answers with its own service: Bonjour on iOS and macOS, `NsdManager` on Android, the DNS
API on Windows, Avahi on Linux. What that needs of each:

| Platform | Needs |
|---|---|
| iOS, macOS | `NSLocalNetworkUsageDescription` and `NSBonjourServices` (`_raindrop-sync._tcp`) in `Info.plist`. The system asks the first time the app looks, which is when a device is first paired. macOS releases are ad-hoc signed, and Apple (TN3179) says the permission is unreliable then. The iOS simulator does not ask |
| Android | No permission while `targetSdk` is 36; `ACCESS_LOCAL_NETWORK` from 37 |
| Windows | No manifest entry or `Info.plist` key; not tried on real hardware |
| Linux | The Avahi daemon. The `.deb` and `.rpm` recommend it, like the tray library |

Not tried on real hardware: iOS's question, Android, Windows and Linux.

## Related

- [Android and iOS](mobile.md) — the mobile half of "native feel", in full.
- [Theming](theming.md) — the other major cross-platform-consistency mechanism (colors, not controls).
- [Architecture overview](architecture-overview.md) — where `core/platform/` and `core/widgets/` sit in
  the overall folder layout.
