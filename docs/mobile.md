# Android and iOS

RaindropClient runs on phones with the same code that runs on the desktop. This page covers what a phone
needs that a desktop does not: calls in the background, catching up after a suspension, the speaker, screen
sharing, pushes, building and permissions.

## Contents

- [What is different on a phone](#what-is-different-on-a-phone)
- [Background voice](#background-voice)
  - [What each platform needs](#what-each-platform-needs)
  - [Showing the call, and the controls coming back](#showing-the-call-and-the-controls-coming-back)
  - [The setting that hides it](#the-setting-that-hides-it)
  - [The iOS Live Activity](#the-ios-live-activity)
  - [The Android call notification](#the-android-call-notification)
- [Coming back from the background](#coming-back-from-the-background)
- [A call that drops picks itself back up](#a-call-that-drops-picks-itself-back-up)
- [The speaker](#the-speaker)
- [Sharing the screen](#sharing-the-screen)
  - [The iOS extension](#the-ios-extension)
  - [The other iOS extensions](#the-other-ios-extensions)
- [Notifications](#notifications)
  - [Android](#android)
  - [iOS](#ios)
- [Building](#building)
  - [Commands and the Rust toolchain](#commands-and-the-rust-toolchain)
  - [Android](#android-1)
  - [iOS](#ios-1)
  - [On a physical iPhone](#on-a-physical-iphone)
- [Permissions](#permissions)
- [What phones still do not do](#what-phones-still-do-not-do)
- [Related](#related)

## What is different on a phone

There is no mobile fork, no second widget tree and no "mobile mode". The shell is
[responsive by width](native-feel-per-platform.md#the-responsive-shell), the controls
[adapt per platform](native-feel-per-platform.md), and everything in `core/` and `features/` is shared. Five
things could not be:

1. A phone stops an app that leaves the screen. A call has to ask not to be stopped, and the client has to
   catch up on the way back.
2. A phone has two speakers, an earpiece and a loudspeaker, and no device picker.
3. A phone shares its whole screen or nothing, and each system has its own steps for it.
4. A phone is built differently: another toolchain, permissions declared up front and asked for at runtime,
   and packaging for a store.
5. A phone is pushed to. A suspended app hears nothing, so the server sends a push through Firebase or Apple,
   which the phone decrypts and shows without running the app's Dart code.

## Background voice

A call keeps running when you switch apps, lock the phone or open something else.

### What each platform needs

iOS and Android ask for opposite things, so neither the call controller nor the voice engine deals with it
directly. Both go through [`CallSessionHost`](../lib/core/voice/call_session_host.dart).

| Platform | What it takes | Where |
|---|---|---|
| iOS | The `audio` background mode and an active `playAndRecord` audio session | `ios/Runner/Info.plist`, `ios/Runner/CallActivity.swift`, `ios/RaindropLiveActivity/` |
| Android | A foreground service of type `microphone`, with a notification | `android/app/src/main/kotlin/…/CallForegroundService.kt`, `MainActivity.kt` |
| Desktop | Nothing: windows are not suspended for being in the background | |

On iOS, LiveKit holds the audio session for the length of the call, so nothing has to be done at runtime to
keep it running. The host (`IosCallSessionHost`) only shows the call, as a Live Activity. On Android the
service and its notification last as long as the call. The notification is a call notification with Mute and
Leave (`CallStyle`, a status bar chip and, on Android 16, a Live Update), or a plain ongoing one when the
person turns that off.

`VoiceCallController` begins a session once the media connection is up, so a join that failed never leaves a
notification behind. It ends the session in `_teardown`, however the call ended.

Every platform has a real host: `AndroidCallSessionHost`, `IosCallSessionHost`, `MacCallSessionHost` and
`DesktopCallSessionHost` (Windows and Linux). `InactiveCallSessionHost` is for tests and any platform not
listed, so there is no branch at the call site. To announce a call differently, override
`callSessionHostProvider`.

### Showing the call, and the controls coming back

The session is also how a call is shown outside the app (see
[Background and live calls](background-and-live-calls.md)). `CallSessionDescription` therefore carries the
whole call as a glance shows it: the title and body, `connectedAt`, `micOn`, `deafened`, `reconnecting`,
`participants`, `sharingScreen`, `cameraOn`, `encrypted`, `concealed` and `showOutsideApp`. For whoever draws it:

- Nothing ticks. The timer is `connectedAt`, and each surface draws its own clock from it. A rejoined call
  keeps its `connectedAt`, so the timer does not start again.
- `micOn` is what others hear. It is false when the person muted themselves, a moderator muted them, they are
  suppressed, or the microphone failed to open. The call bar's mute button reads muted in the same cases.
- `concealed` means the app lock is engaged. The title is then the generic "In a voice call" and the body is
  empty, and a surface must name nothing else either.

The description is compared by value and sent over the channel with `toMap()` (`connectedAt` as milliseconds
since the epoch). `VoiceCallController` opens the session once the call connects and sends it again only when
it really changed.

Controls pressed outside the app come back on `CallSessionHost.actions`, a stream of `CallSessionAction`
(`toggleMute`, `toggleDeafen`, `leave`, `open`). The controller applies each as the call bar's button would, so
a mute pressed while the microphone has failed retries it. `ChannelCallSessionHost`, which the hosts of
Android, iOS and the desktops extend, relays the channel method `action`, whose argument is the action's name.
A name this build does not know is ignored. Every platform sends it. On iOS a tap on the Live Activity sends
`open`. On Android the notification has Mute and Leave but not deafen.

### The setting that hides it

`CallSessionHost.showsCallOutsideApp` says whether the host shows the call somewhere the person may do without.
That is what puts the setting in [Settings](settings.md#background).

- On iOS it is true, and the setting reads **Show calls as a Live Activity**. A Mac on macOS 27.3 or later has
  the same setting.
- On Android it is true, and the setting reads **Show calls in the status bar**. It turns off the call chip and
  the Live Update but not the notification, which the call needs in order to run at all.
- On Windows, Linux and older Macs it is false: they always show their call.

### The iOS Live Activity

On an iPhone or iPad the call is a Live Activity: on the Lock Screen of every iPhone, and in the Dynamic
Island of those that have one.

- `IosCallSessionHost` sends the description to `ios/Runner/CallActivity.swift`, which starts, updates and ends
  the activity and relays the Mute, Deafen and Leave buttons back as `action`. The activity is local only
  (`pushType: nil`), so no push server is involved.
- The shared `apple/RaindropLiveActivity/` sources draw it. The iOS extension's own folder,
  `ios/RaindropLiveActivity/`, holds only its `Info.plist` and build settings.
- The summary shows a camera icon while the camera is on.
- A tap opens `raindrop://call`, which `CallActivityLink` turns into an `open` action. Dart then selects the
  call's server and voice channel.

Apple's limits:

- iOS starts an activity only for an app in the foreground. Joining happens in the foreground, and a rejoin
  keeps the session open, so this is met.
- Updates made while the app is in the background may be throttled. The system draws the timer, so that is not
  affected.
- An activity lasts at most 8 hours.
- The buttons need iOS 17.
- Swiping the app away ends the call and its activity.

**Not yet seen with a real call on a device or simulator.** What a person sees, how it is built and what it
cannot do are in [Background and live calls](background-and-live-calls.md#on-an-iphone-or-ipad).

### The Android call notification

The call's real state lives in Dart, so the service follows two rules:

- It holds no call state. It is told what to show and when to stop, and nothing more.
- It is `START_NOT_STICKY`. A service the system restarted on its own would show a notification for a call that
  is no longer happening.

`MainActivity.describe` reads the whole description into a `CallDescription`, which is sent to the service as
intent extras, and the service builds the notification from it.

- **With Show calls in the status bar on** (`showOutsideApp`, called `prominent` natively) it is a
  `NotificationCompat.CallStyle.forOngoingCall` notification, with a `Person` named after the call and Leave as
  its hang-up. Android 12+ draws it as a status bar chip with the call's time.
  `setRequestPromotedOngoing(true)` asks Android 16 to show it as a Live Update: the chip and the lock screen,
  which Samsung's Now Bar and other makers' islands build on. `POST_PROMOTED_NOTIFICATIONS` is declared for
  that. It is not a runtime permission, and the person can still turn promotion off for the app. The
  notification is not colorized, since a Live Update never is.
- **With the setting off** it is a plain ongoing notification with **Leave call** as an action.

Either way it has Mute / Unmute, the time (`setWhen(connectedAt)` and a chronometer), and a text line with the
server plus "Muted" or "Deafened", or "Reconnecting…". While the call shares the screen it also has "Stop
sharing".

Mute and Leave go to the service (`ACTION_TOGGLE_MUTE`, `ACTION_LEAVE`), which calls `onAction`. `MainActivity`
sets that to post `action` with `toggleMute` or `leave` to Dart. Dart acts as the call bar would and describes
the call again, which updates the notification.

Swiping the app away from Recents ends the call (`onTaskRemoved`): Dart is asked to leave, and the service stops
itself 1.5 s later whether or not it did. Before this, the service outlived the Flutter engine of the
swiped-away app and left a microphone notification for a call that had already stopped.

The notification itself cannot be swiped away to end a call (`setOngoing`). Leave ends the call, and tapping the
notification comes back to the app.

The notification permission is asked for when a call begins (`MainActivity.askForNotifications`, on the
session's `begin`), if it has not been granted already, because that is when the notification means something.
Denying it does not stop a call: Android 13+ shows nothing and the service still runs. A notification posted
before the answer is dropped by the system, so a yes issues it again (`CallForegroundService.refresh`). Android
stops asking by itself after two refusals.

**Not yet seen on a device or emulator with a real call**: the notification, the chip, the Live Update, its
actions and the swipe-away. See [Background and live calls](background-and-live-calls.md#on-android).

## Coming back from the background

A suspended app receives nothing. Events that arrive in that time are missed, nothing announces it, and the
server replays nothing.

So `serverEventsProvider` listens for the return to the foreground and calls
[`EventStream.resubscribe()`](../lib/core/network/event_stream.dart), which asks the server for a fresh `ready`
on the open stream. Every controller re-reads on `ready`, so the client catches up without tearing the stream
down. See [Live updates](live-updates.md).

Desktop windows are never suspended: the state stays `resumed` and none of this fires.

## A call that drops picks itself back up

Changing network, from Wi-Fi to cellular or in a tunnel, is ordinary on a phone and used to end the call.
`VoiceCallController._rejoinOrEnd` now rejoins, up to five times over about half a minute (`_rejoinBackoff`),
with the call staying on screen as `reconnecting` throughout.

Each try is a fresh join: a new token from the server and, on an end-to-end encrypted server, a fresh media key,
since the group may have moved on. LiveKit has already used up its own reconnects by the time this runs, so
waiting longer would not bring the call back.

Anything somebody decided is not retried: being replaced by another device, being removed, the call ending, or a
server refusal that will come again (the channel is gone, the call filled up, the member may no longer connect).
Those end the call with a notice. See [Voice](voice.md).

The operating-system session stays open across a rejoin. The controller tears the engine down between tries but
keeps the session (`_teardown(keepSession: true)`), describes it as `reconnecting`, and ends it only when the
call settles. Android will not start a microphone foreground service again from the background, and iOS will not
start a Live Activity from there, so a call dropped while the app is off screen could otherwise never be shown
again.

## The speaker

Phones route audio themselves and the voice library cannot pick a device there, so `canChooseAudioDevices` is
false and Settings shows no device pickers. A phone needs a choice the desktop does not have: earpiece or
loudspeaker.

`VoiceSpeakerphoneButton` sits beside mute and deafen. Like them it is a remembered setting
(`VoiceSettings.speakerphone`), not call state, so a call starts on whichever one the last call was left on. It
defaults to the loudspeaker, because a call joined from a channel list is one you are listening to, not holding
to your ear. A wired or Bluetooth headset still wins over either.

The button is in the call bar (`VoiceSelfControls`), which on a phone is the thin strip above the chat whenever
a call is up. It is registered as a [layout](layout.md) button too (`MainButtons.speakerphone`), so it can be put
in a toolbar, but it is deliberately not in the shipped layout: the row of buttons under the name in the user
panel already holds four, and a fifth would not fit the channel list's narrowest width. Off a phone the button
draws nothing, as the members toggle does, so placing it costs the desktop nothing.

## Sharing the screen

A phone or tablet can share its screen into a call. What that means, the order things happen in and why are in
[Voice](voice.md#on-a-phone). This is what each platform needed:

| Platform | What it takes | Where |
|---|---|---|
| Android | The system's capture consent before every share, and the `mediaProjection` service type while the share runs | `CallForegroundService.kt`, `MainActivity.kt`, the manifest |
| iOS, iPadOS | A Broadcast Upload Extension (a separate target) and an App Group shared with the app | `ios/RaindropBroadcast/`, `ios/Runner/Runner.entitlements`, `Info.plist` |
| Desktop | Nothing here: see [Voice](voice.md#screen-sharing) | |

On Android the call's own foreground service takes the `mediaProjection` type for as long as the share runs. It
also watches the capture's virtual display, because nothing reports the system ending a capture. On iOS each
picture is handed to the app through the App Group, to which both the app and the extension are entitled.

Both go through seams that already existed. The consent is `VoiceEngine.prepareScreenCapture`, and Android's
service is told through `CallSessionHost` (`setScreenCapture`, `screenCaptureEnded`), which does nothing
everywhere else.

### The iOS extension

`ios/RaindropBroadcast` is its own target, embedded in the app (`Runner.app/PlugIns`):

- `SampleHandler.swift` is all of its code. It receives the screen from ReplayKit and writes each frame to the
  app over a Unix socket, in the format flutter_webrtc reads on the other side. It never touches the network:
  the app encodes, encrypts and sends.
- `Info.plist` has the extension point (`com.apple.broadcast-services-upload`) and `RTCAppGroupIdentifier`, the
  same value as in the app's.
- `RaindropBroadcast.entitlements` and `Runner/Runner.entitlements` name the App Group
  `group.com.raindrop.raindropClient`. Neither process can reach the shared folder unless both name it.
- `Broadcast.xcconfig` takes Flutter's generated variables, for the two version numbers, since an extension must
  carry the same version as its app. It deliberately does not include Flutter's `Debug`/`Release.xcconfig`,
  which would link every plugin into a process with 50 MB to live in. It does include
  `Flutter/Warnings.xcconfig`, so the extension's code fails on warnings as Runner's does.

`tool/ios/add_broadcast_extension.rb` added the target to `Runner.xcodeproj`. It is kept as the record of what
the target needed, and to run again if the project is ever regenerated. The *Embed Foundation Extensions* phase
sits before Flutter's *Thin Binary*: after it, Xcode reports a cycle in Runner's build.

**Signing.** The extension is `com.raindrop.raindropClient.RaindropBroadcast`, under the app's own id and the
same team. On the Apple Developer account it needs its own App ID, and that App ID and the app's both need the
App Groups capability with `group.com.raindrop.raindropClient`. Xcode's automatic signing registers all of this
the first time the app is built for a device with the team signed in. A release pipeline that signs with
explicit profiles needs a profile for the extension too. CI builds `--no-codesign`, which compiles and embeds the
extension without any of that.

**It does not run in the Simulator.** ReplayKit broadcasts need a real device.

### The other iOS extensions

The app embeds two more extensions in the same *Embed Foundation Extensions* phase, so a release pipeline with
explicit profiles needs four profiles in all: the app and three extensions.

- `ios/RaindropLiveActivity` is the widget extension (`com.apple.widgetkit-extension`) for the call's
  [Live Activity](background-and-live-calls.md#on-an-iphone-or-ipad). It compiles the shared
  `apple/RaindropLiveActivity/` sources and was added by `tool/ios/add_live_activity_extension.rb`. It is
  `com.raindrop.raindropClient.RaindropLiveActivity`, under the same team, and needs its own App ID but no App
  Group or other capability. Its deployment target is 16.2 while the app stays at 15.0 (Runner weak-links
  ActivityKit and AppIntents).
- `ios/RaindropNotificationService` is the notification service extension that decrypts pushes
  ([below](#ios)). It is `com.raindrop.raindropClient.RaindropNotificationService` and is entitled to the App
  Group, so its App ID needs the App Groups capability as well.

Automatic signing registers both, and CI's `--no-codesign` builds compile and embed them like the first.

## Notifications

How notifications work in general is in [Notifications](notifications.md): the unread state, the menus, and the
registration with a push gateway. This section is what each phone adds.

Both phones receive the same thing: a server's sealed `PushPayload` (AES-256-GCM under a key this phone made for
that server), which says who wrote where and never what. Neither platform's handler starts Flutter. Dart hands
over the key and the server's name (`setPushKey`) and they are kept natively, so a push is shown with the app
closed.

### Android

- **FCM comes through the native dependency only**: `com.google.firebase:firebase-messaging:24.1.0` in
  `android/app/build.gradle.kts`. There is no FlutterFire plugin and no `google-services.json`.
- **`RaindropMessagingService`** (a `FirebaseMessagingService`) receives the data-only push, decrypts `rd` with
  the server's key, and posts the notification, or takes a channel's down for a clear push. It runs with no
  Flutter engine. `MessageNotifications.kt` does the posting, for it and for the running app, on the channel
  `raindrop.messages`, and opens the app at the message when tapped.
- **The push keys** are kept in the app's preferences, wrapped by a key that never leaves the Android Keystore.
- **`RaindropApplication`** initialises Firebase itself, from four values given at build time. They are the
  Gradle properties `raindrop.fcm.projectId`, `raindrop.fcm.appId`, `raindrop.fcm.apiKey` and
  `raindrop.fcm.senderId`, or the environment variables `RAINDROP_FCM_PROJECTID`, `RAINDROP_FCM_APPID`,
  `RAINDROP_FCM_APIKEY` and `RAINDROP_FCM_SENDERID` (`fcm()` in the Gradle file upper-cases the name). Without
  them the app builds and runs, and receives no pushes. They are generated as string resources, not
  `BuildConfig` fields, because the generated `BuildConfig.java` fails this module's `-Werror`.
- **`POST_NOTIFICATIONS`** (Android 13+) is asked for once a server supports notifications.

### iOS

- **Pushes are off unless a machine turns them on.** They need the `aps-environment` entitlement, which only a
  team in the paid Apple Developer Program can sign. With a free team Xcode would refuse to install the app at
  all. To turn them on, set `RAINDROP_IOS_PUSH = YES` in `ios/Flutter/Push.local.xcconfig`, which is
  git-ignored. The app then signs with `Runner/RunnerPush.entitlements`, and otherwise with
  `Runner.entitlements` (`ios/Flutter/Push.xcconfig`). Without pushes the app still notifies while it runs, and
  in the background until iOS suspends it.
- **`aps-environment`** is `development` in the file; signing for distribution makes it production.
  `remote-notification` is among `UIBackgroundModes`.
- **The notification service extension** is the `RaindropNotificationService` target
  (`ios/RaindropNotificationService/`). The push arrives saying only "New message", with `mutable-content` set.
  The extension decrypts `rd` with CryptoKit (`AES.GCM`) and replaces the text with who wrote in which channel,
  threaded by channel, carrying what the app needs to open at the message. A push it cannot open is shown as it
  came.
- **Keys are shared with the extension.** Each server's push key is in the keychain under the App Group's access
  group `group.com.raindrop.raindropClient`, readable after first unlock, and the server's name is in that
  group's `UserDefaults`. `ios/Runner/PushPayload.swift` (`PushKeys`) is shared by the app and the extension.
- **Quiet clear pushes** (background pushes, no alert) are handled in `AppDelegate` and take the channel's
  delivered notifications down. iOS delivers background pushes when it chooses and may skip them, so a clear is
  best effort.

## Building

Both build locally, for an Android emulator or device and for an iPhone (see
[On a physical iPhone](#on-a-physical-iphone)). CI builds them on every push to `main` and `internal`:
`.github/workflows/ci.yml` builds `android` on Linux and `ios` on macOS alongside the desktop targets.

### Commands and the Rust toolchain

```bash
flutter run -d ios          # or a device/simulator id from `flutter devices`
flutter run -d android
flutter build apk --release
flutter build ipa
```

Both compile the Rust crypto core ([`../RaindropCrypto`](../../RaindropCrypto/docs/README.md)) through the build
hook in `native/raindrop_crypto_builder`, so `rustup` has to be on `PATH` and the pinned toolchain installed. Run
this once inside the crate folder. It also installs the targets (iOS device and simulator, and every Android
ABI), so no `rustup target add` is needed:

```bash
cd ../RaindropCrypto/crates/raindrop_crypto_ffi && rustup toolchain install
```

### Android

- **Pushes need a Firebase project at build time**, given as the four `raindrop.fcm.*` properties (see
  [Notifications](#notifications)). A build without them is fine for everything else.
- **`minSdk` is 26** (Android 8.0), above Flutter's own default of 24. The call's foreground service needs
  `startForegroundService` and notification channels, both API 26, and guarding those for Android 7 would mean
  branches for a version no longer in use. The plugins' own floors are lower.
- **`compileSdk` is pinned to 37**, above Flutter's 36, because `flutter_secure_storage` requires the app to
  compile against it.
- **ABIs** are `arm64-v8a`, `armeabi-v7a` and `x86_64` (`abiFilters`). Each is another full Rust build, and no
  current device or emulator image needs 32-bit x86.
- **Release signing** reads `android/key.properties` (`storeFile`, `storePassword`, `keyAlias`, `keyPassword`),
  which is not in the repository. Without it a release build falls back to the debug keys, so
  `flutter build apk --release` still works for testing, but such a build cannot be published.
- **Releases** attach `RaindropClient-<version>-android.apk`, built by `.github/workflows/release.yml`. It is
  signed with the release key when the repository has the secrets `ANDROID_KEYSTORE_BASE64` (the `.jks`,
  base64-encoded), `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS` and `ANDROID_KEY_PASSWORD`. Without them it
  carries the runner's throwaway debug key, so a newer release only installs after the old one is uninstalled.
- **The `versionCode`** of a release comes from the tag: 26.11.3 becomes 261103, and a beta has its base
  version's. See [CI and releases](ci-and-releases.md#versions-and-build-numbers).

### iOS

- **The deployment target is 15.0**, which LiveKit requires.
- Every plugin is **Swift Package Manager**. There is no CocoaPods, Podfile or `Pods/`. The Rust core is built by
  a Dart build hook, which passes Rust the app's deployment target; otherwise Rust links for iOS 10 and
  SQLCipher's `___chkstk_darwin` is undefined.
- Video and audio play through `video_player` (AVFoundation), and video thumbnails come from
  `fc_native_video_thumbnail`, so the app bundles no libmpv or ffmpeg. See
  [Attachments](attachments.md#platform-notes).
- CI builds `--no-codesign`, which still compiles the Rust core for arm64 and links every plugin. Those are the
  parts that break.

### On a physical iPhone

- **Signing is automatic**, with the developer's own team (`DEVELOPMENT_TEAM` in `ios/Runner.xcodeproj`; a free
  Personal Team is enough, without [pushes](#ios)). Xcode has to be signed in to that Apple ID (Xcode > Settings >
  Accounts), or `flutter build ios` fails with "No Accounts" / "No profiles for 'com.raindrop.raindropClient'
  were found". The phone must also be paired with the Mac once, by cable or from Xcode's Devices window, so its
  UDID gets into the Xcode-managed profile.
- **Build** with `flutter build ios --release`. The app is `build/ios/iphoneos/Runner.app`.
- **Install wirelessly** with the phone paired, on the same network and unlocked. Find its UDID, then install:

  ```bash
  xcrun devicectl list devices
  xcrun devicectl device install app --device <UDID> build/ios/iphoneos/Runner.app
  ```

- **A free Personal Team** accepts the App Group (`group.com.raindrop.raindropClient`). Its profiles expire after
  7 days, so the app has to be reinstalled then. On the first install, trust the developer profile in Settings >
  General > VPN & Device Management.
- **Decline Xcode's "Update to recommended settings"** when it opens the project, or revert
  `ios/Runner.xcodeproj` if it was accepted. It replaces the targets' fixed `IPHONEOS_DEPLOYMENT_TARGET` values
  (15.0, and 16.2 for `RaindropLiveActivity`) with `$(RECOMMENDED_IPHONEOS_DEPLOYMENT_TARGET)`, and moves
  `DEVELOPMENT_TEAM` to the project level.

## Permissions

These are declared up front and asked for when first used. All are optional except the network.

| Permission | Why | Without it |
|---|---|---|
| Microphone | Talking in a voice channel | Join and listen; you are silent |
| Camera | Showing yourself in a call, and scanning another device's pairing code ([Identity](identity.md)) | No video from you; type the code instead |
| Face ID (iOS), biometrics (Android) | Unlocking the app ([Identity](identity.md#unlocking)) | The device's passcode |
| Photos (iOS) | Attaching a photo to a message | Attach from Files instead |
| Notifications (Android 13+; iOS asks too) | New-message notifications and pushes, and the ongoing-call notification | No notifications for messages; the call still runs, unshown |
| Promoted notifications (Android 16, `POST_PROMOTED_NOTIFICATIONS`; not asked at runtime) | The call as a Live Update | The ordinary call notification; the person can also turn it off per app |
| Screen capture (asked by the system, every share) | Sharing your screen into a call | You can watch shares, not start one |
| Local network (iOS asks) | Copying messages between the person's own devices ([Device sync](device-sync.md)) | The devices cannot find each other; nothing else is affected |
| Bluetooth (Android) | A Bluetooth headset in a call | The phone's own speakers |

The local network is asked for when the first device is paired, not at launch, and the copying goes straight over
the network the devices share. `NSLocalNetworkUsageDescription` and `NSBonjourServices` are in `Info.plist`.
Android needs no permission for it while `targetSdk` is 36, and `ACCESS_LOCAL_NETWORK` from 37.

The iOS usage strings are in `ios/Runner/Info.plist`. They say what Raindrop does with each permission instead of
reciting the API.

## What phones still do not do

- **Pushes need a server that names a push gateway.** Each server's owner chooses whether it pushes and through
  which gateway, and the phone registers with that one. The gateway must hold the credentials of the app the
  phone runs (its Firebase project, its Apple team). A push says who wrote where, never what: it passes through
  Google or Apple, and the server cannot read the message anyway. See [Notifications](notifications.md) and
  [the roadmap](roadmap.md).
- **There is no CallKit or ConnectionService.** A call is started from inside the app and never rings. On an
  iPhone that also means no green call pill in the status bar; the system shows its own microphone indicator.
  On Android there is no Telecom, so the service stays `microphone`.
- **Neither phone's call has been seen with a real call on a device.** On Android no maker's island is guaranteed
  either: they are reached only through Android 16's Live Updates, and Settings does not say when the person has
  turned promotion off for the app. An iPhone's Live Activity buttons need iOS 17. See
  [Background and live calls](background-and-live-calls.md).
- **An iPhone or iPad's screen is not shared at sixty frames a second**, and neither system shares the sound of a
  screen. See [Voice](voice.md#on-a-phone).
- **Device sync needs both apps open on the same network.** Nothing runs in the background on a phone yet; a
  transfer resumes when both are in front again. iOS's local network question, and Android, have not been tried
  on a real device. See [Device sync](device-sync.md#limits).
- **Push-to-talk** is missing on every platform.

## Related

- [Native feel per platform](native-feel-per-platform.md): the responsive shell and the adaptive controls.
- [Notifications](notifications.md): the whole notification feature, of which this page has the phones' half.
- [Members & presence](members-presence.md#rendering): on a phone the member list is the right-hand drawer, opened
  by the top bar's **Members** button or a swipe from the right edge. That is the narrow layout every window under
  680px gets.
- [Voice](voice.md): calls in full.
- [Live updates](live-updates.md): the event stream that `resubscribe()` refreshes.
- [Roadmap](roadmap.md): what is still missing.
