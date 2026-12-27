# Background and live calls

A person in a call who switches to another app, locks the phone or closes the window should still see the
call, know whether they are muted, and be able to mute or hang up from there. This page covers how each
platform shows the ongoing call outside the app, and how the desktops keep running with their window
closed.

| Platform | How a call shows outside the app | Stays running with the window closed |
|---|---|---|
| macOS 27.3 or later | [Live Activity](#on-a-mac-with-macos-273-or-later) | Yes |
| Older macOS | [Notch island or menu bar](#what-a-person-sees-on-a-mac) | Yes |
| Windows | [Notification-area icon](#on-windows) | Yes |
| Linux | [Tray icon](#on-linux) | Yes, where the desktop shows tray icons |
| iPhone and iPad | [Live Activity](#on-an-iphone-or-ipad) | Does not apply |
| Android | [Call notification, status bar chip, Live Update](#on-android) | Does not apply |

The work was planned in phases, and all of them are done: the shared foundation, macOS, Windows and Linux,
iPhone and iPad, Android, and macOS 27.3's own Live Activity. CI builds Windows and Linux, but neither has been
run, and neither the Live Activities nor Android's notification has been seen with a
real call. Each section says what is untested.

## Contents

- [What exists on every platform](#what-exists-on-every-platform)
  - [The call, described](#the-call-described)
  - [The controls coming back](#the-controls-coming-back)
  - [A rejoin keeps the session](#a-rejoin-keeps-the-session)
  - [Staying running with the window closed](#staying-running-with-the-window-closed)
  - [The settings](#the-settings)
  - [The Dart hosts](#the-dart-hosts)
  - [Tests](#tests)
- [On a Mac](#on-a-mac)
  - [What a person sees on a Mac](#what-a-person-sees-on-a-mac)
  - [On a Mac with macOS 27.3 or later](#on-a-mac-with-macos-273-or-later)
  - [How the Mac shell is built](#how-the-mac-shell-is-built)
  - [How the Mac Live Activity is built](#how-the-mac-live-activity-is-built)
  - [Not yet verified on a Mac](#not-yet-verified-on-a-mac)
- [On Windows](#on-windows)
  - [What a person sees on Windows](#what-a-person-sees-on-windows)
  - [One Raindrop at a time](#one-raindrop-at-a-time)
  - [How the Windows shell is built](#how-the-windows-shell-is-built)
  - [Not yet done on Windows](#not-yet-done-on-windows)
- [On Linux](#on-linux)
  - [What a person sees on Linux](#what-a-person-sees-on-linux)
  - [How the Linux shell is built](#how-the-linux-shell-is-built)
  - [Not yet done on Linux](#not-yet-done-on-linux)
  - [Why not tray_manager and window_manager](#why-not-tray_manager-and-window_manager)
- [On an iPhone or iPad](#on-an-iphone-or-ipad)
  - [What a person sees on an iPhone](#what-a-person-sees-on-an-iphone)
  - [Apple's limits](#apples-limits)
  - [How the iOS app drives it](#how-the-ios-app-drives-it)
  - [The shared extension sources](#the-shared-extension-sources)
  - [The extension target and signing](#the-extension-target-and-signing)
  - [Not yet verified on iOS](#not-yet-verified-on-ios)
- [On Android](#on-android)
  - [What a person sees on Android](#what-a-person-sees-on-android)
  - [How the notification is built](#how-the-notification-is-built)
  - [Not yet done on Android](#not-yet-done-on-android)
- [Related](#related)

## What exists on every platform

### The call, described

[`CallSessionDescription`](../lib/core/voice/call_session_host.dart) is the whole call as a glance shows
it, so a surface needs nothing else from Dart:

| Field | Meaning |
|---|---|
| `title`, `body` | `In <channel>` and the server's name. Before the channel list loads, or while the app is locked, the title is "In a voice call" and the body is empty |
| `connectedAt` | When the call first connected. Kept across a rejoin, so a timer does not restart |
| `micOn` | What others hear: false when self-muted, moderator-muted, suppressed, or the microphone failed |
| `deafened`, `reconnecting`, `participants`, `sharingScreen`, `cameraOn`, `encrypted` | State a surface may show |
| `concealed` | The app lock is engaged: generic words only, and the surface names nothing else |
| `showOutsideApp` | The person's [setting](#the-settings) |

Nothing ticks from Dart: each surface draws its own clock from `connectedAt`. `cameraOn` is drawn as a
camera icon in the Live Activity's summary (iOS and Mac) and in the Mac's notch island. Android, Windows
and Linux ignore it.

The description is compared by value and sent over the platform channel with `toMap()`. The pure function
`describeCall` (in `voice_call_controller.dart`) builds it, so the same call always describes the same way.
`VoiceCallController` opens the session once the call connects (`_announceSession`) and sends it again only
when it really changed (`_refreshSession`). What can change it is the call's own state, voice settings, the
app lock, the background settings, the call's roster, the channel list, and a rebuilt server session.

### The controls coming back

`CallSessionHost.actions` is a stream of `CallSessionAction` (`toggleMute`, `toggleDeafen`, `leave`,
`open`), found by name. A name the build does not know is ignored. The controller applies each as the call
bar's matching button does, so mute while the microphone has failed retries it.

`open` is a click or tap on a Live Activity, or the Mac island's Open button, which has already brought the
window forward. `VoiceCallController._openCall` selects the call's server and voice channel
(`activeServerIdProvider`, `selectedChannelIdProvider`) and goes to `/`. It names no call, since only one
can be live.

The channel hosts (`ChannelCallSessionHost`) relay a channel method `action` whose argument is the action's
name. The desktop runners, iOS (`CallActivity.swift`, `CallActivityLink`), a Mac's Live Activity
(`MacCallActivityLifecycle`) and Android (the notification's Mute and Leave, through `MainActivity`) send
it.

### A rejoin keeps the session

When a dropped call is rejoined, the controller tears the engine down but keeps the OS session
(`_teardown(keepSession: true)`) and describes it as `reconnecting`. The session ends only when the call
settles. Android will not start a microphone foreground service again from the background, and iOS will not
start a Live Activity, so closing the session and opening a new one would leave a call dropped in the
background with nothing to show it or keep it alive.

A session could still outlive its call when a rejoin is abandoned between two of its tries, while the state
briefly holds no call for `leave()` to end. So `join()` ends any session still open before it connects. A
new call opens its own session, with its own `connectedAt`.

### Staying running with the window closed

[`AppResidency`](../lib/core/platform/app_residency.dart) is the desktops' seam. It decides whether closing
the window quits the app or hides it, kept signed in, online and in any call behind a menu bar,
notification-area or tray icon. It has `available`, `setKeepRunningWhenClosed` and a `commands` stream
(`ResidencyCommand.openSettings`, from the icon's Settings item).

`createAppResidency` returns `DesktopAppResidency` on every desktop (`isDesktopPlatform`) and
`NoAppResidency` on a phone, and `appResidencyProvider` holds it. `DesktopAppResidency` talks to native code
over `raindrop/residency`: `setKeepRunning` with `{keep}` goes out, and `command` with a name comes back
(`ResidencyCommand.named`; an unknown name is ignored).

The residency never quits the app. The icon's Quit, Cmd+Q, logging off and closing the window with
residency off all go through Flutter's exit request, where `VoiceCallController.leaveNow` leaves the call
first. Because that is in one place, no platform can forget it.

A hidden desktop app is also what shows notifications for new messages. It keeps a hidden event stream to
every server, so it hears each message with the window closed. See [Notifications](notifications.md).

### The settings

`BackgroundSettings` has `keepRunningWhenClosed` and `showCallOutsideApp`, both on by default.
`backgroundSettingsProvider` persists it in `AppPrefs` under `settings.background`.

`appResidencyBindingProvider`, watched by `lib/app.dart`, hands `keepRunningWhenClosed` to the residency at
startup and on every change. It opens `/settings` on the icon's command, but only while the app is unlocked.

`BackgroundSettingsSection` ([Settings](settings.md#background)) shows a row only where it does something,
and the section only where it has a row:

| Platform | Keep running | Show calls |
|---|---|---|
| macOS 27.3 or later | Keep running in the menu bar | Show calls as a Live Activity |
| Older macOS | Keep running in the menu bar | Not offered: the call always shows |
| Windows | Keep running in the notification area | Not offered: the call always shows |
| Linux | Keep running in the tray | Not offered: the call always shows |
| iOS | Not offered | Show calls as a Live Activity |
| Android | Not offered | Show calls in the status bar |

The first column follows the residency's `available`, and the second `CallSessionHost.showsCallOutsideApp`.
The names come from `showCallSettingTitle` and the subtitles from `showCallSettingDetail`, both in
`platform_info.dart`. Turning the second setting off means something different on each platform; their
sections say what.

### The Dart hosts

Every platform has a real host in `call_session_host.dart`, chosen by `createCallSessionHost`.
`InactiveCallSessionHost` is left for tests and any platform not listed.

- `ChannelCallSessionHost` is the shared logic for talking to native code over `raindrop/call_session`:
  `begin` and `update` carry `toMap()`, `end` ends the session, and `action` comes back with an action's
  name. A missing plugin (`MissingPluginException`) is swallowed, so a build without the native side behaves
  as if there were no host.
- `AndroidCallSessionHost` adds `capture`, for screen sharing. `showsCallOutsideApp` is true.
- `IosCallSessionHost` has `showsCallOutsideApp` true. Its `setScreenCapture` answers true without asking,
  because the broadcast extension asks the system itself.
- `DesktopCallSessionHost`, on Windows and Linux, also answers `setScreenCapture` with true.
  `showsCallOutsideApp` is false.
- `MacCallSessionHost` extends the desktop host with `showsCallOutsideApp` set to
  `supportsMacLiveActivities`. That is in `platform_info.dart` with `macLiveActivitiesMinimum`,
  `macOSVersionOf` and `macOSVersionHasLiveActivities`, and parses `Platform.operatingSystemVersion`.

### Tests

- `test/core/voice/call_session_host_test.dart`: a group each for `AndroidCallSessionHost`,
  `DesktopCallSessionHost`, `IosCallSessionHost` and `MacCallSessionHost`, and `createCallSessionHost` on
  iOS and all three desktops.
- `test/core/platform/mac_version_test.dart`: `macOSVersionOf` and `macOSVersionHasLiveActivities`.
- `test/core/platform/app_residency_test.dart`: `DesktopAppResidency`, and `createAppResidency` per
  platform.
- `test/features/voice/call_description_test.dart` and
  `test/features/settings/background_settings_test.dart`.

## On a Mac

### What a person sees on a Mac

Closing the window hides it, and so does Cmd+W. Raindrop stays signed in, online and in any call, and its
Dock icon stays. The Dock icon, the menu bar item or the island's Open button brings the window back. With
**Keep running in the menu bar** off in [Device settings](settings.md#background) (it is on by default),
closing the window quits.

A menu bar item exists while the app is kept running, and during a call that shows neither at a notch nor
as a Live Activity. Its menu has:

- Open Raindrop;
- during a call, the call's title and server (greyed out), Mute / Unmute, Deafen / Undeafen and Leave Call;
- Settings... (Cmd+,), which shows the window and opens Device settings, only while the app is unlocked;
- Quit Raindrop (Cmd+Q).

A call shows for as long as it lasts. On macOS 27.3 or later it is a
[Live Activity](#on-a-mac-with-macos-273-or-later). On an older Mac, and on 27.3 whenever there is no Live
Activity, Raindrop shows it itself:

- On a Mac with a notch, the call is an island around the notch. Compact, it shows the microphone on the
  left (red when nobody can hear you) and the call's timer on the right, or a reconnect symbol while
  reconnecting. Hovering over it grows it into the call's title and server, screen-share, camera and lock
  icons, the participant count, round Mute, Deafen and Leave buttons, and an Open Raindrop button. That
  button sends the `open` action, as a click on a Live Activity does.
- On a Mac without a notch, the menu bar item becomes a pill: a microphone symbol (mic, mic.slash, or
  speaker.slash when deafened) and the elapsed time, or "Reconnecting...".

The compact island's wings cover a strip of the menu bar beside the notch. A menu bar item crowded right up
against the notch cannot be clicked while a call shows. This is a known trade-off.

Quit Raindrop and Cmd+Q leave the call first, through Flutter's exit request. Nothing native quits or hangs
up by itself; Leave is sent to Dart as an action.

### On a Mac with macOS 27.3 or later

macOS 27.3 lets a Mac app show a Live Activity (ActivityKit and WidgetKit, the same API as iOS). The new
MacBook Pro with the PROLED display has a Dynamic Island where it shows, and every other Mac shows it in the
menu bar. The system places it, and the app cannot tell which it was.

The Live Activity replaces Raindrop's own island or pill. Its expanded layout is made for a Mac: one row
with the microphone, the call's title and server, the participant count, screen-share, camera and lock
icons, and the timer, with Mute, Deafen and Leave below. Clicking it opens Raindrop on the call.

Raindrop falls back to the notch island or the menu bar pill whenever there is no activity:

- macOS is older than 27.3;
- **Show calls as a Live Activity** is off in [Device settings](settings.md#background) (it is on by
  default);
- Live Activities are turned off for Raindrop in System Settings;
- the person dismissed the activity, which then stays away for the rest of that call;
- the request failed.

With no call nothing changes: the menu bar item still follows **Keep running in the menu bar**. During a call
it stays, beside the Live Activity, as a plain icon whose menu still has Mute, Deafen and Leave.

Building it needs Xcode 27.3 (the macOS 27.3 SDK), because the 27.2 SDK marks ActivityKit unavailable on
macOS. Runner's own deployment target stays 12.0.

### How the Mac shell is built

The native side is in `macos/Runner/`, in the Runner target of `macos/Runner.xcodeproj`.

`RaindropShell.swift` is a `@MainActor` singleton attached from `MainFlutterWindow.awakeFromNib`, and the
window's delegate. While `keepRunning` is set, `windowShouldClose` orders the window out instead of closing
it, and `showWindow()` brings it back (from `AppDelegate.applicationShouldHandleReopen`, the menu bar item
and the island's Open button). `AppDelegate.applicationShouldTerminateAfterLastWindowClosed` returns
`!keepRunning`. The shell owns the `NSStatusItem` and its menu, built each time it opens. Settings sends
`command openSettings`, and Quit calls `NSApp.terminate`, which Flutter turns into its exit request.

`RaindropShell.render()` asks `MacCallActivity` first and uses the island or the pill when it reports no
activity. The surface is chosen for the menu bar's screen (`NSScreen.screens.first`), and again on
`didChangeScreenParametersNotification`. A notched screen gets the island. That is one with
`safeAreaInsets.top > 0` and both `auxiliaryTopLeftArea` and `auxiliaryTopRightArea`, and the notch's width
is the screen's width minus those two. Any other screen gets the status item pill, redrawn once a second.

`NotchPanel.swift` holds the island:

- `NotchGeometry`: a wing is 60pt each side. Compact is the notch plus two wings wide and the menu bar's
  height tall. Expanded is at least 380 wide and 86 taller.
- `NotchPanel`: a borderless, non-activating `NSPanel` at the main menu level plus 3, on all Spaces and over
  full-screen apps. It is never key, so keyboard focus stays where the person is typing.
  `NotchHostingView` accepts the first mouse, so a button works with one click.
- `NotchTrackingView`: hover through an `.activeAlways` tracking area, because SwiftUI's hover follows only
  the key window.
- `NotchController`: grows the island after 150ms of hover and shrinks it 350ms after the pointer leaves.
  The panel takes its largest frame first and the island animates inside it. Then the panel shrinks back,
  so the menu bar beside it is clickable again.
- `NotchView`: the SwiftUI. Its compact timer is `Text(connectedAt, style: .timer)`, the system's clock, so
  nothing ticks.

The island is written from scratch. Boring Notch (GPL) was only read for how such panels are configured.

`CallDescription.swift` is the Swift reading of `toMap()` (unknown keys are ignored and missing ones
default), and `CallAction`. The menu bar item's icon is `MenuBarIcon.imageset`, a template image generated
by `tool/icons/gen_icons.sh` ([App icon](app-icon.md)).

To avoid App Nap, `ProcessInfo.beginActivity(.userInitiatedAllowingIdleSystemSleep)` is held while the
window is hidden with keep-running on, or while a call is up, so heartbeats (presence) and call timers are
not throttled. The Mac and its display may still sleep.

### How the Mac Live Activity is built

`macos/Runner/MacCallActivity.swift` is a port of iOS's `CallActivity.swift`. It starts, updates and ends
the activity (`pushType: nil`) behind `#available(macOS 27.3, *)`, and only when `showOutsideApp` is set and
Live Activities are enabled. When the activity is dismissed, or Live Activities are switched on or off in
System Settings, the shell renders again. The file also holds `MacCallActivityLifecycle`, a
`FlutterAppLifecycleDelegate` that receives the `raindrop://call` URL (sending `open` to Dart) and ends
activities on quit.

`macos/RaindropLiveActivity/` is a widget extension target (deployment target 27.3, sandboxed, embedded in
Runner's PlugIns) with its `Info.plist`, `LiveActivity.xcconfig` and entitlements. Its Swift sources are
[the shared ones](#the-shared-extension-sources) in `apple/RaindropLiveActivity/`. Runner's `Info.plist` has
`NSSupportsLiveActivities` and the `raindrop` URL scheme.

### Not yet verified on a Mac

With a real call on a real Mac, these are untested: hover and clicks on the island, close-to-hide, App Nap
behaviour and external displays. What has been checked is that `flutter analyze` is clean, that
`flutter build macos --debug` is clean (Runner's Swift treats warnings as errors), and that the island's
SwiftUI renders correctly off-screen in its compact and expanded states.

For the Live Activity, these are not verified on hardware:

- whether `NSSupportsLiveActivities` is needed on a Mac;
- whether `Button(intent:)` and `Text(timerInterval:)` work in a Mac Live Activity;
- whether an ad-hoc-signed CI release can load the widget extension (if not, the request fails and the pill
  shows);
- the whole flow with a real call.

## On Windows

### What a person sees on Windows

Closing the window hides it while **Keep running in the notification area** is on
([Device settings](settings.md#background), on by default). The close button, Alt+F4 and the taskbar's Close
window all do it. Raindrop stays signed in, online and in any call. With the setting off, closing quits.

The app's own icon is in the notification area while it is kept running, and during a call whatever the
setting says. Windows has nothing like a Live Activity, so the icon is the call's only surface, with no timer
or island:

- Its tooltip is "Raindrop", or during a call "Raindrop — In General (server)" with ", muted" or
  ", deafened" after it, or "Reconnecting…" in place of the title.
- A left click brings the window back.
- A right click opens a menu: Open Raindrop (the default item); during a call the title and server (greyed
  out), Mute / Unmute, Deafen / Undeafen and Leave call; Settings…, which shows the window and opens Device
  settings (only while the app is unlocked); and Quit Raindrop. Quitting leaves the call first.

### One Raindrop at a time

Opening Raindrop again (the Start menu, a pinned taskbar icon, the executable) does not start a second app.
It brings the running one's window back, from the notification area too, and the new launch exits. Each
Windows user signed in to the machine has their own. Two processes would otherwise share one identity and
the same SQLCipher stores, racing each other over MLS epochs and the message cache.

`SingleInstance` (`windows/runner/single_instance.{h,cpp}`) does this. `wWinMain` takes the named mutex
`Local\Raindrop.Client.SingleInstance` before anything else and holds it until the process ends. A launch
that finds it taken:

1. looks for the main window by its class, `RAINDROP_CLIENT_WINDOW` (`kRaindropWindowClass`, Raindrop's own
   and not the one Flutter's template shares), for up to five seconds, since the first instance takes the
   mutex before creating its window;
2. passes on its right to the foreground (`AllowSetForegroundWindow`);
3. posts the registered message `Raindrop.Client.ShowWindow`, and exits.

The shell answers that message like the icon's left click (`ShowWindowAgain`), and lets it through UIPI
(`ChangeWindowMessageFilterEx`) in case one of the two runs as administrator. If the mutex comes free
meanwhile, because the running one quit or crashed, the new launch starts in its place. A launch's
command-line arguments are not forwarded.

### How the Windows shell is built

`RaindropShell` (`windows/runner/raindrop_shell.{h,cpp}`) is owned by `FlutterWindow`, created after the
plugins are registered and destroyed before the Flutter controller. `FlutterWindow::MessageHandler` gives it
every window message before Flutter (`HandleMessage`), and returning a result there keeps Flutter from seeing
the message. It opens both channels, `raindrop/residency` and `raindrop/call_session`, on the engine's
messenger, and reads `toMap()` leniently, like the other platforms.

- `WM_CLOSE` hides the window (`SW_HIDE`) while keep-running is set and the shell is not quitting. Otherwise
  Flutter gets it and turns it into its exit request, so `VoiceCallController.leaveNow` leaves the call.
  Quit Raindrop sets a quitting flag and posts `WM_CLOSE`, so it takes the same road.
- The icon is a `Shell_NotifyIconW` icon (`IDI_APP_ICON` loaded at the small-icon size), added, modified or
  deleted by `Render` whenever keep-running or the call changes. It is added again when Explorer restarts
  (the registered `TaskbarCreated` message). Keep-running starts true until Dart says otherwise.
- The menu is a popup menu built each time it opens. Mute, Deafen and Leave send `action` to Dart. The shell
  ignores `connectedAt`, since there is no timer to draw.

### Not yet done on Windows

The Windows runner has not been built or run. The sources were compiled (syntax only) with MinGW-w64 against
Flutter's C++ client wrapper under `-Wall -Wextra -Werror -Wconversion`, which approximates MSVC's `/W4 /WX`
but is not the same. CI (`.github/workflows/ci.yml`) is where they first really build. Hiding, the icon, the
menu, Quit and adding the icon again after an Explorer restart are untested.

Two follow-ups are not done: Mute and Leave buttons on the taskbar thumbnail (`ITaskbarList3`), and a one-off
"still running" notice the first time the window is closed.

## On Linux

### What a person sees on Linux

Closing the window hides it while **Keep running in the tray** is on (it is by default), if the desktop shows
tray icons. The icon is the app's own. Its menu mirrors Windows': Open Raindrop; during a call the title and
server (greyed out), Mute / Unmute, Deafen / Undeafen and Leave call; Settings…; Quit Raindrop.

During a call the tray shows the elapsed time as a label next to the icon (`4:07`, `1:02:33`, or
"Reconnecting…"), redrawn every second, where the desktop draws labels. KDE Plasma and Ubuntu's extension do.
It is Linux's nearest thing to a Live Activity.

A desktop with no tray (GNOME without its AppIndicator extension, or the tray library not installed) always
has a way to quit. Closing the window during a call only minimises it, and closing with no call quits. GNOME
shows its own microphone-in-use indicator regardless.

### How the Linux shell is built

The shell is `linux/runner/raindrop_shell.{h,cc}`. `raindrop_shell_init(window)` runs in
`my_application_activate`, right after the window is created and before the Flutter view. It connects
`delete-event` first, so a close that only hides never reaches Flutter's own `delete-event` handler, which
requests app exit. `raindrop_shell_attach(messenger)` opens the two channels after the plugins are
registered.

- The tray is a StatusNotifierItem through libayatana-appindicator3, falling back to libappindicator3. The
  library is opened with `dlopen` at runtime and not linked, so it is not needed to build and the app starts
  without it. `linux/runner/CMakeLists.txt` links `${CMAKE_DL_LIBS}` for this.
- On close with keep-running set (and not quitting), the window is hidden if the indicator exists and a tray
  host is registered. The shell asks D-Bus for `IsStatusNotifierHostRegistered` on both
  `org.kde.StatusNotifierWatcher` and `org.freedesktop.StatusNotifierWatcher`, because GNOME's extension
  still uses the org.kde name. Otherwise the window is iconified during a call, and with no call the close
  goes through to Flutter and quits. Quit sets a quitting flag and closes the window, so it reaches Flutter's
  exit request and `leaveNow` leaves the call.
- The icon is shown while keep-running is set or a call is up. The timer is `app_indicator_set_label`,
  redrawn from `connectedAt` by a one-second timeout that runs only during a call.
- The icon file is `packaging/linux/raindrop.png`, installed by `linux/CMakeLists.txt` into the bundle as
  `data/tray/raindrop-tray.png` and passed to the indicator as a full path (from `/proc/self/exe`).
- Packages recommend the library and do not depend on it: `libayatana-appindicator3-1` (.deb) and
  `libayatana-appindicator-gtk3` (.rpm), set in `packaging/linux/build-packages.sh`. The AppImage uses the
  host's library if there is one. No build dependency was added.

### Not yet done on Linux

The Linux runner has not been built or run. Its sources were compiled (syntax only) in an Ubuntu 22.04
container with GTK 3 headers under the runner's own `-Wall -Werror`. CI is where they first really build.
Hiding, the tray, its menu, Quit, GNOME without the extension and the label on KDE are untested.

One follow-up is not done: a resident freedesktop notification with Mute and Leave, for desktops with no
tray.

### Why not tray_manager and window_manager

The approved plan was the `tray_manager` and `window_manager` packages. They are not used. tray_manager 0.8,
the line compatible with this Flutter (3.47), depends on `nativeapi` / `cnativeapi`, whose Dart build hook
compiles a roughly 360-file C++ library for every target the app builds, Android and iOS included. So the
tray is written in the runners, like the Mac's, and no Dart package was added.

## On an iPhone or iPad

### What a person sees on an iPhone

The call is a Live Activity while it lasts:

- On the Lock Screen, and in Notification Center and StandBy, it is a banner with the microphone (green, or
  red when nobody can hear you), the call's title and server, the participant count, screen-share, camera
  and lock icons, the call's timer (a reconnect symbol while reconnecting), and Mute, Deafen and Leave
  buttons.
- In the Dynamic Island, on an iPhone that has one, it is compact, with the microphone on the left and the
  timer, held to a narrow width, on the right. Pressed, it expands to the same things as the banner. When
  another app's activity has the island too, it is the microphone alone.

Tapping it opens Raindrop on the call (`raindrop://call`): its server and voice channel are selected. Muting,
deafening or leaving from it does what the call bar's buttons do. The activity only shows the call. What
keeps it going with the app off screen is the `audio` background mode.

Swiping the app away ends the call and its activity, as quitting does elsewhere.

It can be turned off with **Show calls as a Live Activity** in [Device settings](settings.md#background) (on
by default). The name is Apple's own, and covers the Lock Screen on every iPhone and the island on those with
one. Turning off Live Activities for Raindrop, or for every app, in the system's Settings does the same. The
call then goes on without one.

While the app is locked, the activity says only "In a voice call" and names nothing else.

### Apple's limits

- Buttons need iOS 17. On iOS 16.2 to 16.x the activity is shown without buttons, and a tap opens the app.
- An iPhone without a Dynamic Island shows the Lock Screen, Notification Center and StandBy presentation.
  Nothing can be drawn in the notch itself.
- A Live Activity lasts at most 8 hours active, then ends, and may stay on the Lock Screen for up to 4 more.
- iOS may throttle updates sent while the app is in the background. An unconfirmed developer report says
  local updates stop after about 30 seconds even with background audio. The timer is not affected, because
  the system draws it from `connectedAt`, but a mute or a change in who is in the call made while the app is
  off screen may show late.
- CallKit is not used, so there is no green call pill in the status bar. The system shows its own microphone
  indicator.

iOS starts an activity only for an app in the foreground. Joining happens in the foreground, and
[a rejoin keeps the session open](#a-rejoin-keeps-the-session), so a dropped call never needs a new activity
from the background.

An activity that goes away without the app ending it, because the person swiped it off the Lock Screen or iOS
ended it after its 8 hours, stays away until the next call (`CallActivity.dismissed`). Bringing it back on
the next mute would overrule the person, and from the background iOS would refuse anyway.

### How the iOS app drives it

The native side is in `ios/Runner/`.

`CallActivity.swift` is a `@MainActor` singleton over `raindrop/call_session`. `begin` and `update` start or
update the activity, but only when `showOutsideApp` is set and
`ActivityAuthorizationInfo().areActivitiesEnabled`. With `showOutsideApp` off, an update ends it. It is
requested with `pushType: nil`, so no APNs or push server is involved. `end` ends it immediately.

Updates are chained, each waiting for the one before, so a quick mute and unmute cannot arrive out of order.
Activities left over from a run that was killed are ended when it attaches at launch. `endAllBeforeExit()`
ends every call activity on termination, waiting at most a second. Everything in the file is guarded by iOS
16.2.

`AppDelegate.swift` attaches `CallActivity` from `didInitializeImplicitFlutterEngine`, through a plugin
registrar's messenger, and calls `endAllBeforeExit` from `applicationWillTerminate`. Swiping the app away
reaches Dart's `onDetach`, which calls `leaveNow`, so the call and its activity both end.
`applicationWillTerminate` is not guaranteed when the app is killed from the background, which is why the
leftovers are also ended on the next launch.

`CallActivityLink`, a `FlutterSceneLifeCycleDelegate` in `CallActivity.swift`, receives the `raindrop://call`
URL the activity's `widgetURL` opens and sends `open` to Dart. No other `raindrop://` link is handled, and the
URL names no call.

In `Info.plist`, `NSSupportsLiveActivities` is YES and `CFBundleURLTypes` registers `raindrop`.

### The shared extension sources

`apple/RaindropLiveActivity/` holds the widget extension's sources, shared by the iOS and Mac targets:

- `CallActivityAttributes.swift`, compiled into the apps and the extensions, has the `ContentState`, which
  mirrors the Dart description (less `showOutsideApp`), and the lenient reader of the map. Nothing ticks: the
  timer is `Text(timerInterval:)` from `connectedAt`, so the activity is updated only when the call changes.
- `CallActivityIntents.swift`, in all targets, has `CallActivityRelay` and three iOS 17
  `LiveActivityIntent`s: mute, deafen and leave. An intent runs in the app's process whichever process drew
  its button, so the app sets the relay and sends `action` to Dart. In the extension it is never reached.
- `CallActivityViews.swift` has plain SwiftUI views of the state: the microphone, the timer, the summary, the
  controls, the Lock Screen view, and on macOS `CallMacExpandedView`, under `#if os(macOS)`. They use no
  ActivityKit, so they could be rendered off-screen for checking.
- `RaindropLiveActivity.swift` has the `WidgetBundle` and the `ActivityConfiguration`: the Lock Screen
  banner, the island's expanded regions, the compact microphone and timer, and the minimal microphone. The
  compact timer is held to 44pt, since a running timer otherwise takes as much room as its longest reading.

### The extension target and signing

The iOS target is a widget extension (`com.apple.widgetkit-extension`) embedded in the app.
`ios/RaindropLiveActivity/` holds only its `Info.plist` and `LiveActivity.xcconfig`. The xcconfig has
Flutter's generated variables, for the two version numbers, plus `Flutter/Warnings.xcconfig`. It leaves out
Flutter's `Debug`/`Release.xcconfig`, which would link every plugin into the extension.

The extension's deployment target is 16.2 and the app's stays at 15.0. So Runner weak-links ActivityKit and
AppIntents (`OTHER_LDFLAGS` keeps `$(inherited)`) and still launches on iOS 15.

`tool/ios/add_live_activity_extension.rb` added the target to `Runner.xcodeproj`: the shared files in both
targets, and the extension in the existing *Embed Foundation Extensions* phase, before *Thin Binary*. It is
the record of what the target needed; run it again if the project is regenerated.

The extension is `com.raindrop.raindropClient.RaindropLiveActivity`, under the same team. It needs its own App
ID on the developer account, and no App Group or other capability. Automatic signing registers it. A release
pipeline with explicit profiles needs a profile for it. CI builds `--no-codesign`. See
[Android and iOS](mobile.md#the-ios-extension).

### Not yet verified on iOS

The Live Activity has not been seen on a device or simulator with a real call. Starting, updating and ending
it, the buttons, the island, and swiping the app away are untested. What has been checked is that:

- `flutter build ios --simulator --debug` is clean (Runner and the extension both treat Swift warnings as
  errors);
- the extension is embedded in `Runner.app/PlugIns`;
- the app's AppIntents metadata contains the three intents;
- ActivityKit and AppIntents are weak-linked;
- the Lock Screen view renders correctly off-screen (normal, muted, locked).

## On Android

### What a person sees on Android

The call is a call notification while it lasts. It has the call's title (the channel), the call's running
time, a **Mute** / **Unmute** button, and a text line with the server and, if it applies, "Muted", "Deafened"
or "Reconnecting…". Tapping it comes back to the call. It is ongoing, so it cannot be swiped away, and
**Leave call** ends the call. Deafen is not in it. While the call shares the screen, the text says "Sharing
your screen" and it also has **Stop sharing**.

On Android 12+ the status bar draws it as a call chip with the call's time. On Android 16 it asks to be a Live
Update: the chip, the lock screen, and what makers build on them (Samsung's Now Bar, other makers' islands).
The person can turn promotion off for Raindrop in the system's settings, and then it is the ordinary call
notification.

With **Show calls in the status bar** off in [Device settings](settings.md#background) (it is on by default),
the call is a plain ongoing notification with **Leave call** and Mute as buttons, and no chip or Live Update.
It does not go away: Android lets a call keep running with the app off screen only while a foreground service
shows one.

Swiping the app away from Recents ends the call, as on an iPhone. Before this was handled, the foreground
service outlived the app's Flutter engine and left a microphone notification for a call that had already
stopped.

The notification permission (Android 13+) is asked for when a call begins. Without it the call runs and shows
nothing.

### How the notification is built

The native side is in `android/app/src/main/kotlin/com/raindrop/raindrop_client/`.

`MainActivity.kt` answers `raindrop/call_session`. `begin` and `update` are the same request: `describe` reads
the map leniently into a `CallDescription` data class (title, body, `connectedAt`, `micOn`, `deafened`,
`reconnecting`, and `prominent`) and starts the service with it as intent extras. `prominent` is Dart's
`showOutsideApp`, and true when absent. `begin` also asks for the notification permission.
`CallForegroundService.onAction`, set here, posts `action` with `toggleMute` or `leave` to Dart, which acts as
the call bar would. It and `onCaptureEnded` are cleared in `cleanUpFlutterEngine`.

`CallForegroundService.kt` builds the notification on every start. It always has:

- the call category, low importance, ongoing, and not colorized (a Live Update never is);
- the time, from `setWhen(connectedAt)` with a chronometer, and no time before the call connects;
- the text line;
- a Mute / Unmute action (`ACTION_TOGGLE_MUTE`) and, while sharing, "Stop sharing" (`ACTION_STOP_CAPTURE`).

With `prominent` it is a `NotificationCompat.CallStyle.forOngoingCall` with a `Person` named after the call,
whose hang-up is Leave (`ACTION_LEAVE`), and it sets `setRequestPromotedOngoing(true)`. Without it there is no
style, and Leave call is an ordinary action. Mute and Leave are service intents: the service calls `onAction`,
and the notification follows when Dart describes the call again.

`onTaskRemoved` calls `onAction("leave")` and stops the service 1.5 s later, whether or not Dart managed to
leave.

The manifest declares `POST_PROMOTED_NOTIFICATIONS`, which is not a runtime permission. The service is
`microphone|mediaProjection` and not exported. `androidx.core:core-ktx` is 1.17.0 (was 1.15.0), the first with
`setRequestPromotedOngoing`. The strings (Mute, Unmute, Leave call, Muted, Deafened, Reconnecting…) are in
`res/values/strings.xml`.

### Not yet done on Android

The notification, the chip, the Live Update, its buttons and swiping the app away have not been seen on a
device or emulator with a real call. The local emulator is a Play Store image without root, so the unexported
service cannot be driven without one. What has been checked is that `flutter build apk --debug` is clean
(this app's Kotlin treats warnings as errors), that `flutter analyze` is clean and that the unit tests pass.

Open items:

- Settings does not show when the person has turned promotion off for the app
  (`canPostPromotedNotifications()`, and a way to open `ACTION_MANAGE_APP_PROMOTED_NOTIFICATIONS`).
- Makers' islands are reached only through Android 16's Live Updates. There is no maker SDK, and whether a
  maker shows a given app's Live Updates is up to the maker (allow-lists are unconfirmed), so Samsung's Now
  Bar, Xiaomi's Super Island and OPPO's Fluid Cloud may or may not show Raindrop.
- There is no Telecom / ConnectionService. The service stays type `microphone` (plus `mediaProjection` while
  sharing), and `phoneCall` would need Telecom.

## Related

- [Android and iOS](mobile.md): the call session on phones, in detail.
- [Voice](voice.md): the call controller and its rejoin.
- [Settings](settings.md#background): the Background section.
- [Native feel per platform](native-feel-per-platform.md): the seams.
