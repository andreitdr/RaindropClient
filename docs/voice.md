# Voice

Voice channels are group calls: you join one, and everybody in it hears everybody else. This page
covers what the client does to carry a call, its camera video and its screen shares. The server's side
is in the server's [Voice doc](../../RaindropServer/docs/voice.md).

In a call you can mute your microphone, deafen yourself (you stop hearing anyone, which also mutes
you), turn any member up or down, and mute a member just for you. With the `mute_members` permission
you can mute a member for everyone.

## Contents

- [How a call is carried](#how-a-call-is-carried)
  - [The engine](#the-engine)
  - [Signalling and certificate pinning](#signalling-and-certificate-pinning)
- [End-to-end encrypted calls](#end-to-end-encrypted-calls)
  - [Getting the key](#getting-the-key)
  - [The key provider](#the-key-provider)
  - [Key changes and rotation](#key-changes-and-rotation)
  - [Media that is not encrypted](#media-that-is-not-encrypted)
  - [Warnings and the lock](#warnings-and-the-lock)
  - [Codecs and the frame cryptor](#codecs-and-the-frame-cryptor)
  - [Checking it by hand](#checking-it-by-hand)
- [Camera](#camera)
  - [Choosing what to show](#choosing-what-to-show)
  - [Turning it on and off](#turning-it-on-and-off)
  - [Receiving a camera](#receiving-a-camera)
  - [Camera effects](#camera-effects)
  - [Hiding somebody's camera](#hiding-somebodys-camera)
  - [Camera video on the wire](#camera-video-on-the-wire)
- [Screen sharing](#screen-sharing)
  - [Who can share, and with what sound](#who-can-share-and-with-what-sound)
  - [How good a share is](#how-good-a-share-is)
  - [Ceilings](#ceilings)
  - [How a share is sent](#how-a-share-is-sent)
  - [What the sharer is told](#what-the-sharer-is-told)
  - [Starting a share, and what can end it](#starting-a-share-and-what-can-end-it)
  - [Watching a share](#watching-a-share)
  - [On a phone](#on-a-phone)
- [State](#state)
  - [Providers](#providers)
  - [The roster](#the-roster)
  - [Joining and following a call](#joining-and-following-a-call)
  - [Rejoining after a network drop](#rejoining-after-a-network-drop)
  - [A microphone that will not open](#a-microphone-that-will-not-open)
  - [Hanging up and quitting](#hanging-up-and-quitting)
  - [Mute and deafen](#mute-and-deafen)
  - [Volume](#volume)
- [UI](#ui)
  - [Sidebar](#sidebar)
  - [Voice view](#voice-view)
  - [Screen shares in the voice view](#screen-shares-in-the-voice-view)
  - [Share picker](#share-picker)
  - [Member menu](#member-menu)
  - [Voice and video settings](#voice-and-video-settings)
- [Platform setup](#platform-setup)
  - [Native packages](#native-packages)
  - [The macOS network.server entitlement](#the-macos-networkserver-entitlement)
  - [Calls off screen](#calls-off-screen)
- [Not yet](#not-yet)
- [Related](#related)

## How a call is carried

The server decides who may join, speak and moderate. The audio travels over a media transport the
server names when you join (`VoiceJoinResult.transport`), which today is `livekit`. The code is split
the same way.

### The engine

`core/voice/voice_engine.dart` defines `VoiceEngine`, everything the app needs from a call's media:
connecting, microphone on and off, per-member volume and a default volume, devices, audio processing,
the camera, screen shares, and streams for connection state, active speakers, disconnects and
permission changes. `createVoiceEngine(transport)` picks the implementation by name (the controller reaches it
through `voiceEngineFactoryProvider`, which a test overrides). For a transport this build does not speak it
returns null, so a server that later uses a different one gets a clear message instead of a crash.

`core/voice/livekit_voice_engine.dart` is the LiveKit implementation, and the only file that imports
`livekit_client` or `flutter_webrtc`. It sends speech-bitrate Opus with DTX (silence is sent as
nothing).

Adaptive stream and dynacast are on. Video goes only where a tile is visible, at the size it is drawn,
and a layer nobody receives is not encoded, so an unwatched screen share costs its sharer nothing. With
adaptive stream, `publication.enabled` turns false whenever no tile is visible. The feed list therefore
filters on this client's own wishes (a hidden camera, a watched share) and never on `enabled`: a feed
dropped for being invisible would never get a tile to become visible in.

### Signalling and certificate pinning

Joining, leaving, mute and deafen are gRPC calls (`VoiceService`), and call state arrives on the event
stream. The media's signalling is the one connection to the server that is not gRPC. It is LiveKit's own
WebSocket, which its SDK opens and the server relays, so it goes through the server you already pin.

The join response has `path: /api/channels/voice/signal` and no `url`, so `VoiceJoinResult.signalUri`
builds `wss://<host>:<port>/api/channels/voice/signal` from the server profile. LiveKit's SDK opens
`/rtc` under it, and the server relays that to LiveKit.

LiveKit's own sockets have to accept the certificates `RaindropChannel` does, and its pinning does not
reach them. Two classes in `core/network/pin_registry.dart` do:

- `PinRegistry` holds the pinned fingerprint of every server with a session. `ServerSessionController`
  registers it as the session opens, and on `adopt` after a first connection. A server the system trusts
  is in it like any other.
- `PinnedHttpOverrides`, installed as `HttpOverrides.global` in `main.dart`, gives every `HttpClient` in
  the process a `badCertificateCallback` that accepts exactly those fingerprints, and refuses an address
  that has none. It runs only when the platform's own check fails, so a certificate the system trusts is
  accepted, as `CertificatePinner` does.

LiveKit's own `CertificatePinningOptions` is not used. It checks the chain and the hostname before it
looks at any pin, and a self-signed certificate reached by an address it does not name never passes.

The media itself is DTLS-SRTP to the LiveKit server, over UDP 7882 or the TCP 7881 fallback. Inside
that it is end-to-end encrypted on a server that offers it (`e2ee.voice.v1`).

## End-to-end encrypted calls

The server's side is in its
[Voice doc](../../RaindropServer/docs/voice.md#end-to-end-encrypted-calls).

### Getting the key

`VoiceCallController.join` gets the call's media key from the voice channel's MLS group before it tells
the server it is joining. `ChannelGroups.mediaKey` joins the group if needed and exports
`raindrop/voice/v1` for the current epoch into slot `epoch mod 16`. If a server requires a key and the
client cannot get one, the join fails with `VoiceEncryptionUnavailableException` (shown as a snack bar).
The client never joins such a call in the clear.

### The key provider

`LiveKitVoiceEngine.connect(mediaKey:)` hands LiveKit a shared-key `BaseKeyProvider` as
`RoomOptions.encryption`, and moves senders onto the key's slot. Its settings are:

- key ring 16;
- ratchet window 0, so keys are never derived from old ones;
- failure tolerance -1, so failures never switch encryption off.

The provider is `_SharedKeyProvider`, a subclass that remembers the shared key's slot. LiveKit starts
every frame cryptor (one per track, created when the track is published) on `getLatestIndex`. In
shared-key mode the stock `BaseKeyProvider` never records the slot `setSharedKey` was given, so it
always answers 0, and `E2EEManager.setKeyIndex` reaches only cryptors that already exist.

Before the subclass, a camera or screen share started after joining encrypted with an empty slot:
`kMissingKey`, every frame dropped, zero bytes sent. LiveKit announces a track only once its media
arrives, so nobody else saw it, while the sender's own preview looked fine. The symptom to recognise is
a sender whose `TrackE2EEStateEvent` reads `kMissingKey` and whose stats show frames encoded but
`bytesSent` 0. Check this again on any `livekit_client` bump.

### Key changes and rotation

`ChannelGroups.epochChanges` fires whenever the group's epoch moves. The controller then exports the new
key and calls `engine.setMediaKey`, which sets the key and switches this participant's senders to its
slot. Receivers keep the older slots for frames in flight. The key is also refreshed once right after
connecting, in case the epoch moved during the connect.

Every 10 minutes the participant with the lowest member id rotates the group's keys
(`ChannelGroups.rotate`), so a call rekeys once per interval and not once per participant.

### Media that is not encrypted

There are two verdicts, with different scopes:

- A remote track published without encryption marks its participant untrusted for as long as they are in
  the call. Their audio is kept at volume 0 and their camera is never drawn, whatever the keys do
  afterwards. A client that sent one frame in the clear is not using the group's key, and republishing
  does not earn it a second chance.
- A publication whose frames stop decrypting is silenced until a key change or a good frame. This one is
  kept per track sid, because LiveKit has one frame cryptor per track: a participant's microphone can
  decrypt while their camera does not, and neither verdict may reach the other.

`engine.encryptionChanges` reports `active`, `degraded` or `none`.

### Warnings and the lock

`engine.warnings` is how the engine says it refused something without ending the call: media it could
not encrypt, or an effect it had to turn off. It becomes `VoiceCallState.warning`, a dismissible banner
in the voice view. It is separate from `VoiceCallState.notice`, which says why a call ended, so that a
warning in a running call does not read as a hang-up.

`VoiceCallState.encryption` drives a lock in `VoiceConnectionBar`:

- a closed lock: the call is encrypted;
- a clock-lock: somebody is not decrypting and is silenced;
- an open lock: the server does not offer encrypted calls, so its media server can hear.

### Codecs and the frame cryptor

The codec is a security setting here as well as a quality one, so the call states it
(`RoomOptions.defaultVideoPublishOptions`) instead of inheriting the SDK's default. It is VP8 with
simulcast, and the backup codec is pinned to VP8 too, so no negotiation can land elsewhere.

AV1 is refused outright (`blockedVideoCodecs` in `core/voice/voice_engine.dart`). `livekit_client` skips
frame-cryptor setup entirely for AV1 (the `isAV1Codec` early returns in `e2ee_manager.dart`, in both the
publish and the subscribe handler), while the publication still reports its encryption type as AES-GCM.
An AV1 track would travel in the clear, and a check on the publication's own encryption state would not
catch it. So:

- When sending, `LocalTrackPublishedEvent` withdraws any video publication whose codec is blocked or
  whose encryption never came up, and warns the user that the camera was turned off. This is the only
  thing that keeps such a camera from the media server. The receiving side can only keep somebody
  else's mistake quiet.
- When receiving, a blocked codec counts as unencrypted even if the publication claims otherwise. Audio
  is kept silent and stays subscribed, since dropping it would lose the speaking indicator. Video is
  unsubscribed: it will never be drawn, so it should not cost bandwidth.

On a `livekit_client` bump, read those two early returns again before removing anything from
`blockedVideoCodecs`. `test/features/voice/voice_trust_test.dart` guards the list and the two pure rules
(`gatedVolume`, `isBlockedVideoCodec`).

### Checking it by hand

The integration test (`test/integration/e2ee_voice_test.dart`) covers the keys: every member derives the
same one, rotation, and removal. It cannot play audio. To check the audio path:

1. Put two devices in a call and confirm both show the closed lock and hear each other.
2. Join the same LiveKit room from outside Raindrop with a token minted by the server's LiveKit key (for
   example with the LiveKit CLI, `lk room join`). That participant receives only undecodable frames:
   noise or silence, never speech.
3. To prove the codec guard, force `_videoCodec` to `'av1'` in a scratch build and turn a camera on. The
   publication must be withdrawn and the warning banner must appear, with nothing sent. Do this once,
   deliberately: nothing else exercises that path.

## Camera

Camera video is available when the server advertises `voice.video.v1`. Without it the camera button is
disabled, and its tooltip says "This server does not carry camera video in calls". The button is also
disabled outside a call and for somebody who may not turn a camera on there. Camera video is encrypted
with the same key and the same guarantee as the voice.

### Choosing what to show

Turning the camera on opens the camera-and-effects sheet first (`camera_effects_sheet.dart`). It has a
live preview, the camera picker, the quality (360p, 540p or 720p, 540p by default), and the background
effect with its blur strength. It is also reachable from Settings → Voice & video → Camera & effects.
On a phone it is a bottom sheet, and on a desktop or tablet a dialog.

Nothing is published while the sheet is open. The preview is a camera of its own, so the sheet works
with no call in progress, and every change shows in it immediately. The preview is the confirmation.

The sheet opens on the camera and not on the join. Joining a call stays one tap, and somebody who only
wants to listen is not taken through a device check. The choice is remembered in `voiceSettingsProvider`,
so after the first time, turning the camera on is one tap and the sheet.

Changing the effect mid-call costs nothing: it is a processor on the frames, not a property of the
capture. Changing the camera or the quality restarts the track, which other participants see as a brief
freeze. `VoiceCameraOptions.needsRestartFor` tells the two apart.

### Turning it on and off

A call token names the microphone only, whatever the member's permissions say. The server adds the
camera once this client says its camera is on. So `VoiceCallController.setCameraEnabled`:

1. tells the server (`setSelfState(cameraOn: true)`), which checks the `video` permission and the
   per-call camera cap;
2. waits up to five seconds for the media server to hand over the grant, which arrives as
   `VoiceEngine.publishRights` (a grant already in place returns at once);
3. publishes.

If the grant does not come, the controller takes the claim back, so the server never lists a camera
nobody can see. Turning the camera off runs in reverse: stop publishing, then tell the server. That way
the grant is never withdrawn from under a live track.

`VoiceCallState.cameraBusy` covers the round trip. The button shows a spinner and refuses a second tap,
and neither the `voice.state` event nor the engine's `cameraStates` overwrites the state meanwhile.

Publishing is single-flight. The grant wakes two parties at once, the engine's
`ParticipantPermissionsUpdatedEvent` handler and the controller waiting on `publishRights`, and two
overlapping `setCameraEnabled(true)` calls can leave this device showing a camera track nobody else
receives. `LiveKitVoiceEngine._applyCamera` therefore joins a publish already in flight. The handler
also publishes only a camera that was wanted before it announced the new rights (a reconnect, or a grant
given back) and leaves a fresh turn-on to the controller.

Backgrounding the app turns the camera off on iOS and Android, where the OS stops it anyway and everybody
else would be left looking at a frozen frame. On the desktops a hidden window still has a live camera,
and stopping it silently would surprise, so it stays on.

### Receiving a camera

A remote camera becomes a feed once it is subscribed. A `TrackSubscriptionExceptionEvent` is retried
once with `subscribe()` and then shown as a warning, so it is never silently dropped. Every event that
can make a missed feed appear later (subscription permission, stream state, mute and unmute) rebuilds
the feed list. A camera publication that arrives unsubscribed, and is neither hidden nor untrusted, is
subscribed explicitly as a backstop for auto-subscribe.

### Camera effects

Background blur and background replacement are applied to the camera's frames before they reach the
encoder. They are offered in the sheet and can be switched while the camera is on. They run on macOS,
iOS and Android; see [Not yet](#not-yet) for the other two.

The work is Rust, in
[RaindropCrypto's camera-effects core](../../RaindropCrypto/docs/video-effects.md). No frame comes
through Dart, because the media library exposes no way to touch one. Dart opens an effects handle, asks
for the address of the C function that processes a frame, and hands both to the platform's capture
pipeline:

```
camera_effects_sheet / voice settings
        │  VoiceCameraEffect (kind, strength, background path)
        ▼
core/video/camera_effects_engine.dart ── CameraEffects.start()
        │                                 (the only file outside core/crypto/
        │                                  that imports the generated bridge)
        │  handle + process address, both plain integers
        ▼
core/voice/livekit_voice_engine.dart ── _TrackEffects
        │  RaindropCameraEffects.attach(trackId:, processAddress:, context:)
        ▼
native/raindrop_camera_effects  ──►  flutter_webrtc's own processor chain
        │                            (addProcessing: / addProcessor)
        ▼
    per frame, on the capture thread, into Rust
```

Nothing is forked or patched. `flutter_webrtc`'s per-frame hook is already public on Apple
(`LocalVideoTrack addProcessing:`, `ExternalVideoProcessingDelegate`) and on Android
(`LocalVideoTrack.addProcessor`, `ExternalVideoFrameProcessing`); only its Dart layer never uses it.
`native/raindrop_camera_effects` is a small plugin of our own that reaches those APIs and nothing else.
It looks the track up in `flutter_webrtc`'s own public registry by the id Dart already holds as
`MediaStreamTrack.id`. On Apple it resolves to SPM, which is how `livekit_client` already depends on
`flutter_webrtc`'s `WebRTC` product.

Apple can rewrite the buffer it was given, in place. Android cannot be handed a function address, because
a Java method cannot call a function pointer, so there the per-frame call goes through JNI into the same
Rust library, by name. Android also has to convert the frame (`toI420()` is a GPU readback there) and
hand on a new `VideoFrame`.

#### Whether effects are offered

`canUseCameraEffects` (`platform_info.dart`) says whether the platform has anywhere to put a processor.
`cameraEffectsAvailable` (`camera_effects_engine.dart`) is the whole answer and includes whether the
build carries a segmentation model. A build without one offers no effect, because blurring the wrong
shape is worse than a plain camera.

A model is committed (MediaPipe Selfie Segmentation, Apache-2.0, in `raindrop_video/models/`), so effects
are on by default wherever the platform can take a processor. A checkout of RaindropCrypto without that
file still builds, and the sheet then says effects are missing.

#### The picture for a replaced background

The picture is the user's own file, chosen with the same `file_selector` dialog the layout import uses.
Only its path is kept, in voice settings and across the bridge. The native side opens and decodes the
file itself, so a 4K photograph never becomes 24 MB of Dart list.

The dialog offers exactly the formats `raindrop_video` compiles the `image` crate with: JPEG, PNG and
WebP. A file that has since moved, or cannot be decoded, gives a warning and the camera keeps running.
Choosing "Picture" when none has been chosen opens the dialog straight away, since otherwise nothing
visible would change.

#### Starting, degrading and failing

- The sheet waits for the first mask. Segmentation runs well below the frame rate and starts cold, so
  the first frames go through untouched, which looks as if the effect had failed. The preview stays
  behind its indicator until `CameraEffectsLoad.warm`, for up to two seconds.
- The sheet says when something was given up. The degradation ladder lives in Rust; the sheet reads
  `degraded` and says so once.
- An effect that cannot be applied is never fatal. `_TrackEffects.apply` returns a warning instead of
  throwing, the camera carries on without the effect, and the engine puts the warning on `warnings`.

### Hiding somebody's camera

The member menu's **Hide camera** ("Only for you — they are not told") stops the stream for this client.
The engine calls `disable()` on that publication, which tells the media server to stop forwarding the
track to this subscriber, so it saves bandwidth as well as screen space. The subscription and its frame
cryptor stay set up, which makes showing the camera again immediate. `unsubscribe()` is kept for the
untrusted case, where a track must never come back. Everybody else still sees the camera, and its owner
is never told.

Hiding is a wish about a person, not about a publication. The engine remembers it and applies it again
on `TrackPublishedEvent`, so somebody who turns their camera off and on, or who rejoins, stays hidden. It
is stored beside the per-member volume (`memberAudioProvider`, `MemberMedia`) and survives a restart.

A hidden camera shows `VoiceVideoPlaceholder` with a **Show** button, and `VoiceStatusIcons` carries a
`videocam_off` marker. An untrusted camera gets the same box with a different reason and no way to show
it.

### Camera video on the wire

The server carries camera video when it advertises `voice.video.v1`
([server docs](../../RaindropServer/docs/voice.md#camera-video)). The client reads:

- `VoiceParticipant.cameraOn` and `.cameraSuppressed`, on every `voice.state` event and in every roster,
  merged on `(channelId, userId)` like the rest of the state. `cameraSuppressed` means they lack `video`
  or every camera place in the call is taken.
- `VoiceStatus.maximumCameraPublishers`: how many cameras one call carries at once, 0 when this server
  carries none.
- `VoiceParticipant.screenShareOn`, `.screenShareKind` (`VoiceShareKinds.screen` or `.window`),
  `.screenShareAudio` and `.screenShareSuppressed`, and `VoiceStatus.maximumScreenShares`: the same for
  [screen sharing](#screen-sharing) (`voice.screen.v1`).
- `VoiceStatus.maximumScreenShareHeight` and `.maximumScreenShareFrameRate`: the best the server's owner
  lets a share be sent at. 0 for either means none was stated, as from an older server. They become
  `VoiceRoster.shareLimit`; see [Ceilings](#ceilings).

`VoiceApi.setSelfState(cameraOn:, screenShareOn:, …)` sends the whole self-state, not a change. The
server reads every field, so a mute that left out the camera would turn the camera off at the server and
withdraw its grant from under the live track. `cameraOn` and `screenShareOn` are therefore required
parameters, and every report goes through `VoiceCallController._sendSelfState`, which repeats the camera
and the share as last claimed to the server (`_cameraClaimed`, `_shareClaim`). It does not use
`VoiceCallState.cameraOn`, which turns true only once the track is sending, after the server has been
told. A claim the server refuses is put back, so the next mute does not ask for it again.

Mute and deafen only change everybody's icons and are always accepted. Turning the camera on earns the
media server's permission to send one, so it can be refused: `missing_permission` without `video`, and
`camera_limit_reached` when the call is full of cameras. A refusal leaves a mute in the same request
standing, so the two are reported separately.

## Screen sharing

The server carries screen sharing when it advertises `voice.screen.v1`
([server docs](../../RaindropServer/docs/voice.md#screen-sharing)). A member shares a whole screen or one
window. A window can also carry its own sound, if its sharer ticks the box every time they share.

A screen is never shared with sound: the host's sound is never sent. That is held in three places.
`VoiceScreenShareOptions` drops `withAudio` for a screen before anything sees it, the engine asks the
capturer for sound only for a window, and the server never grants a screen's sound.

### Who can share, and with what sound

Every platform Raindrop runs on can share (`canShareScreen`). The desktops choose a screen or a window. A
phone or a tablet shares everything on its screen and nothing less (`sharesWholeDeviceOnly`), because
that is all either system offers; see [On a phone](#on-a-phone).

`windowAudioUnavailableReason(windowId)` in `platform_info.dart` says whether a window's sound can go
with it:

| Platform | A window's sound |
|---|---|
| Windows 11 (build 20348+) | Yes |
| Windows 10 | No: its audio engine cannot separate one app's sound from the rest |
| macOS | Not yet |
| Linux | Not yet |
| Android, iOS | Never: a phone shares its whole screen, which has no sound |

- On Windows 11, flutter_webrtc captures the sound with WASAPI process-tree loopback into a separate
  track, published as `screenShareAudio`.
- On macOS, Apple's WebRTC build has no custom audio source. The only way without a fork is to mix the
  sound into the microphone track, which was decided against.
- On Linux, flutter_webrtc's capture records the whole default output, Raindrop's own call included, and
  ignores which window was chosen. It needs a change in flutter_webrtc itself.

#### The process-tree guard on Windows

The capture takes the window's process and everything it started. That is right for a browser, whose
sound comes from a child process, and wrong for Explorer, which started nearly everything, Raindrop
included. So sound is refused for Raindrop's own windows and for any window whose process is one of
Raindrop's ancestors (`windowAudioRefusal`). `core/platform/windows_processes.dart` answers that over
`dart:ffi`, from the window's owner and a Toolhelp32 walk up from this process.

A UWP app's window belongs to `ApplicationFrameHost`, whose tree does not contain the app, so it shares
silently. If the window has closed by the time sharing starts, flutter_webrtc falls back to all sound
except Raindrop's, so the window is checked again (`isWindowStillOpen`) right before sharing.

### How good a share is

A sharer chooses Auto, or a maximum of 480p, 720p or 1080p at 15, 24, 30 or 60 frames a second
(`VoiceShareQuality`, remembered in `VoiceSettings.shareQuality`). Both are ceilings, not promises.
Auto's ceiling is 1080p at 30 (`autoShareResolution`, `autoShareFrameRate`). A sharer has to ask for 60,
which costs half as much again in upload, and a great deal of processor, for what is usually a document.

A share is sent in three versions at once (`shareLadder`, VP8 simulcast), and that is what makes it
automatic. Nothing in the app measures a connection:

| Ceiling | Smallest | Middle | Top |
|---|---|---|---|
| 1080p | 360p @ 15, 0.4 Mbit/s | 720p @ ≤30, 1.5 Mbit/s | 1080p @ chosen rate |
| 720p | 240p @ 15, 0.2 Mbit/s | 480p @ ≤30, 0.8 Mbit/s | 720p @ chosen rate |
| 480p | 240p @ 15, 0.2 Mbit/s | 360p @ ≤30, 0.4 Mbit/s | 480p @ chosen rate |

- Each viewer is sent the largest version their own connection carries. The media server chooses it and
  changes it as that connection changes, so one viewer on a train does not cost anybody else their
  picture. It also picks by the size the share is drawn at (adaptive stream), so a share in a small
  strip is not sent at 1080p.
- Versions are filled smallest first, so a sharer whose upload cannot afford the top does not send it.
  A version nobody is receiving is not encoded (dynacast).

The top version's ceiling in kbit/s (`shareTopBitrate`) is below. A screen that is not changing costs a
small fraction of it.

| | 15 | 24 | 30 | 60 |
|---|---|---|---|---|
| 480p | 500 | 700 | 800 | 1200 |
| 720p | 1200 | 1600 | 2000 | 3000 |
| 1080p | 2500 | 3200 | 4000 | 6000 |

There are always three versions, whatever the ceiling, because the number is fixed when a share is
published. Moving between a ladder of two and a ladder of three would mean stopping the share, and on a
phone that means asking the system for consent again. With three everywhere, `setScreenShareQuality`
changes a running share's ceiling with nothing unpublished or captured again. There is one exception: a
desktop capture delivers frames at the rate it was opened with, so raising the frame rate above that
reopens the capture. The source is the same, nobody is asked anything, and viewers see a brief freeze.

What a share gives up first depends on `shareKeepsResolution`. When the sharer picked 15 frames, the
share is treated as a document: soft text is unreadable and late text is not, so it keeps its resolution
and drops frames (`maintainResolution`). A faster rate was chosen for motion, and Auto has to serve both,
so those give up a little of each (`balanced`). Auto stays `balanced` even when a ceiling holds it to 15.

1080p at 60 is software VP8 on most machines, and expensive. Nothing refuses it: WebRTC throttles a
device that cannot keep up, and the readout says *limited by this device*. A hardware codec (H.264) would
be far cheaper, but the codec is [a security setting](#codecs-and-the-frame-cryptor).

### Ceilings

Three ceilings apply, and the lowest of each half (size and frame rate) wins:

1. the sharer's own choice;
2. the server owner's (`voice.maximumScreenShareHeight` and `maximumScreenShareFrameRate`, arriving as
   `VoiceRoster.shareLimit`). A number between two steps counts as the step below it, and never as less
   than the smallest step. The client honours this limit and the server does not enforce it: the media
   is end-to-end encrypted, so the server has no frame to measure;
3. the platform's (`maximumShareFrameRate`): iOS is held to 30, see [On a phone](#on-a-phone).

`shareLimitFor` works it out, and `VoiceCallController.startScreenShare` applies it, so no caller can
forget it. Widgets read it as `voiceShareLimitProvider`. The controller computes the same answer itself
(`_shareLimit`), because that provider watches the call, and the call reading it back is a circular
dependency Riverpod refuses.

The picker lists what a ceiling rules out, greyed, and says whose ceiling it is
(`shareLimitExplanation`).

### How a share is sent

`_screenPublishFor` pins VP8 for both codecs, names the three versions outright (LiveKit's default is one
half-size layer), and sets the degradation rule above. A window's sound goes as music (`presetMusic`, no
DTX). The microphone's speech settings would cut a film's quiet passages to nothing.

This client enforces the size and rate on the sender itself, because livekit_client cannot. On desktop it
works out a share's encodings from the size it asked for, not the size it got (`getSettings()` is read on
web and mobile only), and the desktop capturers ignore size constraints, so a 4K screen would go out at
4K. On a phone it does read the real size and scales the lower versions from it, so a correction of ours
on top would scale them twice.

`_ShareSendGuard` therefore owns every encoder's settings outright. It reads the size being captured from
the sender's `media-source` statistic, or from the largest encoded layer scaled back up if that is
missing. It then sets each encoder's `scaleResolutionDownBy`, `maxFramerate` and `maxBitrate` from its
version of the ladder (`shareLayerScales`). The picture is fitted inside that version's box, turned for a
portrait source, and never scaled up. The guard looks every 250 ms until it has a size and every 2 s
after, since windows are resized and phones are turned. For the first quarter-second a share can go out
unscaled, with its bandwidth still bounded by the top version's bitrate.

- A small source is still sent in three sizes. A 900×600 window already fits both the 720p and the 1080p
  box and would be sent twice at the same size, so each version is also at least 1.5× smaller than the
  one above it (`shareLayerStep`).
- The capture is always opened asking for 1920×1080, whatever the ceiling. No capturer honours the size,
  and LiveKit opens a third encoder only for a source it believes is at least 960 across, which a 480p
  box would not be.

### What the sharer is told

`voiceShareSendStatsProvider`, shown in `VoiceOwnShareBar`, comes from the same 2 s look. It has the
largest version being sent, its frame rate and the bits all versions cost together. When that is less
than the ceiling it also has the reason (`VoiceShareLimitedBy`):

- *your connection*, when the encoder's own `qualityLimitationReason` is `bandwidth`;
- *this device*, when it is `cpu`;
- nobody is watching it any larger, when the media server has switched the top version off. The bar says
  so, so that nobody goes looking for a fault.

For the first 8 seconds nothing is blamed on the connection. Every share starts on its smallest version
and works up as the connection is measured, and the encoder reports that as a bandwidth limit too. With
no viewers nothing is encoded, and the bar says that.

It is a provider of its own, not a field of the call state, because it changes every two seconds and
nearly everything on screen watches the call state.

### Starting a share, and what can end it

`VoiceCallController.startScreenShare` uses the [camera's handshake](#turning-it-on-and-off). It tells
the server (`_sendSelfState(share: …)`), waits for the media server's grant, and the sound's too when
asked for (`_awaitShareGrant`), and only then has the engine capture and publish. Nothing is captured for
a share the server refused, and a grant that never comes takes the claim back. `stopScreenShare` stops
the engine first and then tells the server. A share already running is switched by starting another.

The engine can end or trim a share itself, and the controller then tells the server, so the roster stays
true (`_onEngineShare`). It does so when:

- the shared window closed. `_ShareEndWatch` checks the window list every 5 s, because the desktop
  capturers report nothing (their stop and error callbacks only log). Waiting for frames to stop would
  be wrong for a screen, which on macOS sends none while nothing on it changes;
- the grant was withdrawn (the permission went, or a mute for everyone took the sound);
- it could not be encrypted. The send-side check covers both screen tracks and withdraws both;
- the window's sound could not be captured. The picture carries on and the user is told;
- on iOS, the broadcast behind it ended (`_watchBroadcast`).

On Android the service notices a capture the system ended, and the controller stops the share
(`CallSessionHost.screenCaptureEnded`); see [On a phone](#on-a-phone). Whichever way a share ends,
`_shareEnded` drops the service's `mediaProjection` type and clears the readout.

Claims follow the engine and never `voice.state` events, for the camera as well. An event can arrive
after a newer report has gone out, and a claim moved back by a stale one would have the next mute end the
camera or the share at the server. Whatever the server takes away on its own it also takes from the media
server's grant. The engine then stops what it must, and the controller corrects the claim from that
(`_onEngineShare`, and the camera's listener, which also reports a camera the engine stopped for failing
to encrypt). When switching what is shared, the old share stops before the new one is claimed, so the
sound grant a screen withdraws is never read as the server silencing a live window.

A share stopped while its publishing is still in flight is withdrawn by publication, never by source, so
nothing is left published or capturing.

### Watching a share

Nobody's share is received until it is watched (`setScreenShareWatched`). It is `disable()`d the moment
it is published, picture and sound, so the media server forwards nothing from it.

The wish to watch outlives the share, as a hidden camera's does, but not the sharer leaving the call.
`voice.left` for them drops them from `watching` (`_stopWatchingLeaver`), so a share they start after
coming back is a Watch card again. LiveKit reporting them gone is not enough on its own, because it does
that too while they rejoin after a network drop, and a share that comes straight back should keep
playing.

`screenShares` names everybody sharing something this client trusts, watched or not, so a share can be
offered before it is received. An untrusted one (`untrustedScreenShares`) is never drawn or played.

A share's sound has its own volume (`setScreenShareVolume`), separate from the member's voice. Until one
is set it follows the default volume. It goes silent with deafen, but muting a member for yourself does
not silence their shared window. Hiding somebody's camera only touches their camera.

A viewer can hold a share to a smaller version (`setScreenShareReceiveQuality`: Auto, High, Medium or
Low, which are the three versions). Auto, the media server choosing, is right nearly always. The others
are for a metered connection, where what it can carry and what its owner wants to pay for differ. The
choice is a ceiling on top of the automatic one (LiveKit takes the smaller of the two), so it never asks
for more than the connection carries. It is local, kept per sharer for the call, and dropped with
`watching` when they leave.

### On a phone

A phone or a tablet shares its whole screen: other apps, the home screen, notifications. Neither system
lets an app capture one other app, so there is no picker. `showScreenSharePicker` shows a sheet (a dialog
on a tablet) that says what will be seen and offers the quality. The source is always
`deviceScreenSource`, shared as a screen, so never with sound and with no change to the protocol.

The system's consent comes before the server is told anything, so somebody who backs out at the system's
sheet was never announced as sharing. The order is:

1. `VoiceEngine.prepareScreenCapture`, the system's own sheet;
2. the server claim, and the wait for the media server's grant;
3. `CallSessionHost.setScreenCapture(true)`;
4. capture and publish.

If the share then does not start, `cancelScreenCapture` hands back whatever the consent obtained.

Backgrounding turns the camera off on a phone but never touches a share: being behind another app is what
a share is for.

#### Android

Android captures through MediaProjection, by way of flutter_webrtc.

- Consent is `Helper.requestCapturePermission()`, Android's "share your screen with Raindrop?" sheet.
  Since Android 14 an answer is good for one capture, so it is asked before every share and never
  remembered. Recent Android also offers one app there instead of the whole screen. The app is not told
  which was chosen, so the share is announced as a screen either way, and Raindrop's own sheet says both
  are possible.
- Android hands over the screen only to an app running a foreground service of type `mediaProjection`,
  and from Android 14 a service can take that type only once the user has agreed. The call's own service
  (`CallForegroundService`) adds the type after the consent and before the capture, and drops it when the
  share ends. Step 3 answers whether the service took the type, because the system refuses a capture
  started without it.
- The call's notification says **Sharing your screen** and gains **Stop sharing**, since the sharer is
  usually in some other app. It is visible only if notifications are allowed, which `MainActivity` asks
  for the first time a call begins (see [Android and iOS](mobile.md#permissions)).

Nothing reports a capture the system ended, whether by its own stop control in the status bar or, on
Android 14+, by the screen locking. flutter_webrtc's `MediaProjection.Callback.onStop` does nothing, and
a track that stops receiving frames looks like a screen that is not changing. What does change is the
virtual display the capture draws into (`WebRTC_ScreenCapture`): it is switched off when the projection
stops and gone when it is released. The service watches that display. After 1.5 s without a live one
(turning the phone replaces it, so a moment without one is a rotation) it tells Dart through
`CallSessionHost.screenCaptureEnded`, which the notification's Stop sharing uses too, and the controller
ends the share as if from the app.

#### iOS and iPadOS

iOS captures through a Broadcast Upload Extension (`ios/RaindropBroadcast`), the only way iOS gives an app
anything but its own screen. [Android and iOS](mobile.md#the-ios-extension) covers its target and signing.

- The extension is a separate process the system starts when the user taps *Start Broadcast*. It knows
  nothing about the call. It passes each picture of the screen to the app through a Unix socket in the
  folder the two share (the App Group `group.com.raindrop.raindropClient`), in the format
  flutter_webrtc's `FlutterSocketConnectionFrameReader` already reads. The app encodes, encrypts and
  sends, so encryption is the same as for any other share and nothing leaves the device from the
  extension.
- Consent is the system's broadcast sheet, which does not report being shown or dismissed.
  `prepareScreenCapture` waits up to 45 s for the extension to say it is running, and that is the answer.
- `BroadcastManager().shouldPublishTrack` is set to false at startup. Left on, LiveKit publishes a share
  of its own the moment a broadcast starts, around the handshake and with none of the settings above.
  livekit_client 2.13.0 does not export the class, so it is imported by path; check it again on a bump.
- A broadcast the user stops from the status bar or Control Centre ends the share (`_watchBroadcast`).
  Stopping in the app asks the extension to finish (`requestStop`). iOS then shows its own short alert
  that the broadcast ended, which cannot be suppressed.
- A broadcast started from Control Centre with no call behind it gets no answer from the app, and ends
  itself after 20 s.
- A share is held to 30 frames a second (`maximumShareFrameRate`). The system holds an extension to about
  50 MB, and each frame crosses to the app as a JPEG, which does not keep up with 60. The extension takes
  at most 30 a second, never queues one while another is in hand, and fits each inside the 1080p box
  before compressing it. The encoder in the app applies a lower ceiling the sharer picks.
- The app stays alive behind another app through the `audio` background mode a call already has.

## State

### Providers

| Provider | What | Lifetime |
|---|---|---|
| `voiceCallProvider` | The one call this client is in, across all servers | global, kept alive |
| `voiceRosterProvider(serverId)` | Who is in every call on a server, and its limits | per server |
| `voiceSettingsProvider` | Your own voice and camera preferences | global, persisted |
| `voiceShareLimitProvider` | The most a share may be sent at in this call | derived |
| `voiceShareSendStatsProvider` | What this client's share is really going out at | global |
| `memberAudioProvider` | What you set for each member | global, persisted |

They live in `features/voice/controllers/`:

- `voiceCallProvider` (`voice_call_controller.dart`) holds the server and channel,
  `joining`/`connected`/`reconnecting`, who is speaking, whether you are muted for everyone or
  suppressed, `microphoneFailed` and `encryption`. For the camera it has `cameraOn`, `cameraSuppressed`,
  `cameraBusy`, `videoFeeds` and `untrustedVideo`, and for shares `screenShare`, `screenShareSuppressed`,
  `screenShareBusy`, `screenShares`, `untrustedScreenShares`, `watching` and `shareReceiveQuality`. A
  one-shot `notice` says why a call ended, and a dismissible `warning` names something the engine refused
  mid-call.
- `voiceRosterProvider` (`voice_roster_controller.dart`) also has `available`, `maximumParticipants`,
  `maximumCameraPublishers`, `maximumScreenShares` and `shareLimit`. It drives the sidebar and the voice
  view.
- `voiceSettingsProvider` (`voice_settings_controller.dart`) holds mute and deafen, output volume,
  devices, the phone's loudspeaker choice (`speakerphone`, on by default), echo cancellation, noise
  suppression, auto gain, the camera with its quality and effect, and the share quality last chosen
  (`shareQuality`).
- `voiceShareLimitProvider` (`voice_call_controller.dart`) is the server owner's ceiling or the
  platform's, whichever is lower.
- `voiceShareSendStatsProvider` (`voice_call_controller.dart`) updates every 2 s while a share runs and is
  null otherwise.
- `memberAudioProvider` (`member_media_controller.dart`) holds per-member volume, local mute, hidden
  camera and share volume (`MemberMedia.screenVolume`), keyed `serverId/userId`. Only members who differ
  from the default are stored. It is the same on all the person's devices
  ([Device sync](device-sync.md#settings-that-follow)).

### The roster

The roster follows the event stream through `LiveSync`, like every other list. It applies:

- `voice.state` as an upsert (a member is in one call at a time, so this also moves them);
- `voice.left` as a removal;
- `channel.deleted` as dropping that call.

It re-reads after `ready` and after any role event, and polls every 15 s while the stream is down. A
server without the voice service (`unimplemented` on `VoiceService.GetVoiceStatus`) reads as an empty,
unavailable roster.

### Joining and following a call

The call controller joins with `VoiceApi.join`, sending your current mute and deafen so nobody sees you
unmuted for a moment. It then creates the engine and connects.

It follows the session with `ref.listen` and not `watch`. Renaming a server rebuilds its session, and a
watch would tear the call down. The controller ends the call only when the session is really gone or its
token changed, and otherwise switches to the rebuilt session's live client.

A mute for everyone, or losing `speak`, arrives as `voice.state` for you: the controls show you as muted
and explain why. When `canPublish` comes back, the engine republishes your microphone if you had it on.

### Rejoining after a network drop

A call the network took away (Wi-Fi to cellular, a tunnel, a phone that went to sleep) is put back
together by `_rejoinOrEnd`: five tries over about half a minute (`_rejoinBackoff`, waiting 1, 3, 6, 10
and 10 s). The call stays on screen as `reconnecting` the whole time. It first tells the server this
device left, so the roster does not show it twice. Each try is a fresh join, so it gets a new token and,
on an end-to-end encrypted server, a fresh media key. LiveKit has already used up its own reconnects by
then. A try that cannot reach the server (`network_error`) or cannot connect the media is silent, and the next one
follows; the rejoin reports once, when it gives up.

The operating system's call session stays open through the tries, saying "reconnecting", and ends only
when the call settles ([why](background-and-live-calls.md#a-rejoin-keeps-the-session),
[on phones](mobile.md#a-call-that-drops-picks-itself-back-up)). `test/features/voice/voice_rejoin_test.dart` drives a
drop and its rejoin with a fake server and engine.

The controller does not rejoin after anything somebody decided, because they would decide the same way
again. It ends the call with a notice when:

- the engine reports the same account joining from another device;
- the server removed this participant, or the call itself ended;
- `voice.left` arrives for this client, with its reason (`permission_lost`, `channel_deleted`,
  `session_ended`, …);
- the server refuses a rejoin (`channel_full`, `missing_permission`).

The shell shows each notice once, as a snackbar.

The join button is the other side of the first case. When the roster lists this person in a call this
device is not in, another of their devices is. The button then reads **Move the call to this device** and
says that joining here ends it there, because the server keeps one call record per member and hands it to
the newest join.

### A microphone that will not open

Capture can fail for reasons that have nothing to do with the call: another app holds the microphone (on
a phone, usually a cellular call), or there is no input device. The connect, a settings change and a
permissions event can all reach it. So `_applyMic` never throws. It reports on
`VoiceEngine.microphoneFailures`, the call carries on, and `VoiceCallState.microphoneFailed` is set. The
mute button then shows muted, explains why, and retries when tapped (`retryMicrophone`), since muting
would change nothing anybody can hear.

### Hanging up and quitting

Hanging up releases every device at once. The engine does not use `Room.disconnect()`: livekit_client
2.13 sends the leave, waits up to a fixed 10 s for LiveKit to answer with a leave of its own (which a
client-initiated leave does not reliably get), and stops the local tracks only after that. That kept the
microphone, and any camera or shared screen, capturing for ten seconds after the call had ended on
screen, and then threw a `TimeoutException`.

Instead, `_closeRoom` stops every local track (microphone, camera, the shared screen and its sound),
sends the leave through the room's engine without waiting, and disposes the room, which closes both peer
connections and the signalling socket. Raindrop's own `LeaveVoice` is what removes the member for
everybody else. Hanging up never waits on the network and never throws.

Quitting the app leaves the call first. The controller's `AppLifecycleListener` answers `onExitRequested`
(Cmd+Q, or a window close that quits the app) with `leaveNow()`, which sends `LeaveVoice` and waits for
the media to be released. It waits at most 1.5 s, so an unreachable server never holds up the quit.
`onDetach` tries the same without waiting. A client that crashes or is killed cannot do this. The server
notices its signalling connection close and drops it after `SignalLossGrace` (5 s); see the server's
[Voice doc](../../RaindropServer/docs/voice.md). Whether closing the window quits or only hides it is in
[Background and live calls](background-and-live-calls.md#staying-running-with-the-window-closed).

### Mute and deafen

Mute and deafen are settings, not call state. They persist between calls and across restarts, as a
headset's mute switch would.

- Deafening mutes. Undeafening restores the microphone to how it was before (`mutedBeforeDeafen`).
- Unmuting while deafened undeafens too.
- Every change is applied to the engine straight away and reported with `VoiceApi.setSelfState`, so
  everybody's icons follow.

### Volume

Each remote member plays at `effectiveVolume` (`features/voice/models/member_media.dart`): their own
volume times the output volume, capped at `maximumVolume` (2.0, i.e. 200%), or 0 while deafened or
locally muted. The controller applies it again whenever the settings, member audio or the roster change.
Somebody whose audio arrives before the roster names them plays at the default volume.

A watched share plays at `effectiveScreenVolume`, the output volume times the share's own, or 0 while
deafened.

Volume is applied with flutter_webrtc's `Helper.setVolume` on each remote track, which sets the libwebrtc
source gain: 0 silent, 1 as sent, up to 10. That range is why a report of distortion "at 80" was a units
mistake, and why the cap is 2.

## UI

Selecting a voice channel never joins it. Joining is its own button.

### Sidebar

The sidebar is `features/channels/widgets/channel_sidebar.dart`.

- Voice channels have their own "+". The Voice heading shows even when empty if you may create channels,
  and the empty-server state offers both kinds.
- Each voice channel lists who is in its call underneath (`VoiceParticipantRow`), for everybody who can
  see the channel, with mute, deafen, "muted for everyone" and screen-share icons. For the call you are
  in, ripples spread around whoever speaks.
- Above your name, `VoiceConnectionBar` shows "Voice connected · channel / server" with the lock and a
  hang-up button, whichever server the call is on.
- Your panel has mic, headset and camera buttons (`VoiceMuteButton`, `VoiceDeafenButton`,
  `VoiceCameraButton`). The first two work in or out of a call.

In the narrow layout the sidebar lives in a drawer, so a call in progress gets a thin
`VoiceConnectionBar(compact: true)` above the pane. It has mute, deafen and, on a phone, the speaker
button (`VoiceSelfControls`), and hang-up.

### Voice view

`features/voice/widgets/voice_channel_view.dart` replaces the chat pane when a voice channel is selected
(`HomeShell` switches on `ChannelType.voice`). It shows the participants as tiles
(`VoiceParticipantTile`), with ripples spreading from whoever is speaking (`Ripple`), and a member count
against the call's capacity. The camera and share counts sit beside it in the top bar, since those limits
are separate and much smaller.

The **Join voice** button reads "Switch to this call" if you are in another one. It is disabled, with the
reason, without `connect`, when voice is unavailable, or when the call is full.

Once you are in the call there are mute, deafen, camera, share screen and **Disconnect** controls.
Disconnect is labelled when the view is at least 460 wide. On a phone it is an icon-only red hang-up
button, because the labelled one pushed the row 31px past the edge. The row also scales down on anything
narrower.

Two kinds of banner can show. One says a moderator muted you or you can only listen, and has no dismiss,
because it would still be true afterwards. The other says the engine refused something, and can be
dismissed.

A participant with their camera on gets a 16:9 `VoiceVideoTile` instead of the avatar tile, or a
`VoiceVideoPlaceholder` when it is hidden here or not trusted. Until the camera's feed arrives they keep
the avatar tile.

The camera button is in the layout's button registry (`MainButtons.camera`) and also hard-wired into the
in-call controls. `LayoutConfig.normalize` keeps unknown button ids but never adds new ones, so an
existing user's saved `layout.json` will not gain it, and the in-call controls are where it is always
reachable. See [Layout](layout.md).

The share button (`MainButtons.screenShare`, `VoiceScreenShareButton`) is in the registry too, so the
layout editor can place it in a toolbar. It is not in the default layout: the user panel's row under your
name already holds four buttons, and a fifth would not fit the channel list's narrowest width. It is
always in the in-call controls. It is disabled, with the reason as its tooltip, when the server carries no
screen sharing, when you may not share in this call, and when every sharing place is taken.

Speaking and "connected" colours reuse `AppSurfaces.onlineIndicator`, so no theme JSON had to change.

### Screen shares in the voice view

Shares (`voice_screen_share_tile.dart`) show only once you are in the call.

A share you are not watching is a `VoiceScreenShareCard` among the participants, "*name* is sharing a
window, with its sound", with **Watch**. It says "Starting…" until the engine reports the publication, and
"not encrypted, so it is not shown" for an untrusted one.

A watched share takes the stage, drawn large and whole (`BoxFit.contain`, never mirrored) above a
horizontal strip of every other watched share, the cards and the participants. Tapping another share in
the strip brings it forward. Its bar has:

- the sharer's name and what they share;
- a volume slider when it carries sound, separate from their voice;
- **Quality, only for you**: Auto, or a smaller version;
- **Full view**, a full-window route that Esc closes. It closes itself once the share ends, the sharer
  leaves, or this client leaves the call;
- **Stop watching**.

While you share, `VoiceOwnShareBar` sits above the participants. It has:

- what you share: "You're sharing “Notes”, with its sound";
- what is really going out: "Auto · sending 1080p · 30 fps · 2.1 Mbit/s", or "…720p · 24 fps, limited by
  your connection";
- a quality button that changes the ceiling without stopping the share;
- a small preview of what everybody sees. It folds, and is not drawn while folded, because a local
  preview of a large screen costs a texture upload every frame. On a phone it starts folded, since it
  would be a picture of the screen it is on;
- **Stop sharing**.

### Share picker

The share button opens `showScreenSharePicker` (`screen_share_picker.dart`). It has **Screens** and
**Windows**, each a grid of live thumbnails from `openScreenSources()`, with Raindrop's own windows left
out on Windows. A double-click shares at once.

Under Windows is the checkbox **"Also share this window's sound"**. It is the sharer's agreement, so it is
unticked every time the picker opens and whenever another window is chosen. It is disabled with the
reason from `windowAudioUnavailableReason`: not available on macOS or Linux yet, needs Windows 11, or the
window's process tree contains Raindrop. Under Screens the picker says "A whole screen is shared without
sound."

Below both is the quality (`ShareQualityField`): Auto or a size and a frame rate, a line saying what that
comes to, and whose cap it is when the server or the platform caps it. The quality is remembered, because
it is a preference about this device and its connection and not an agreement about what is on screen.

On Share, a chosen window is checked again (`isWindowStillOpen`).

macOS asks for the Screen Recording permission when the picker opens (`needsScreenCapturePermission`).
Refused once, it can be granted only in System Settings → Privacy & Security → Screen & System Audio
Recording. `VoiceScreenSources.captureAllowed` tells the picker, which then shows where to allow it
instead of an empty grid.

On a phone the same call opens a sheet instead, with what will be seen (everything), what the system asks
next, the quality, and Continue.

### Member menu

`voice_member_menu.dart` opens on right-click on desktop and long press on touch, from a participant tile
or a sidebar row. On a tablet it is a menu where it was pressed, and on a phone a bottom sheet
(`prefersBottomSheet`). Your own entry has none. It has:

- **Volume** (0–200%, 5% steps) of their voice. A shared window's sound has its own slider on the share;
- **Mute** ("only for you");
- **Hide camera**, while their camera is on; see [Hiding somebody's camera](#hiding-somebodys-camera);
- **Mute / Unmute for everyone**, shown only with server-wide `mute_members` (from
  `serverPermissionsProvider`).

The menu entry is a custom `PopupMenuEntry` and not a `PopupMenuItem`, so dragging the slider does not
close the menu.

### Voice and video settings

Settings → Voice & video (`voice_settings_section.dart`) has:

- **Camera & effects**, which opens the camera sheet;
- microphone and speakers, on desktop only. On phones the OS routes audio, and the choice between
  earpiece and loudspeaker is a button in the call bar (see [Android and iOS](mobile.md#the-speaker));
- output volume (0–200%, 5% steps);
- echo cancellation, noise suppression and automatic gain.

There is no microphone volume. Neither LiveKit's SDK nor flutter_webrtc offers an input gain on desktop,
so automatic gain control is what evens out a quiet microphone.

## Platform setup

| Platform | What calls needed |
|---|---|
| macOS | Entitlements for the microphone, the camera and the network; two usage strings |
| iOS | Two usage strings, the `audio` background mode, and the broadcast extension for sharing |
| Android | Permissions in the main manifest, and a typed foreground service |
| Windows, Linux | Nothing. Sharing a window's sound needs Windows 11 |

On macOS, both entitlements files have `com.apple.security.device.audio-input`,
`com.apple.security.device.camera`, `com.apple.security.network.client` and
`com.apple.security.network.server`. `Info.plist` has `NSMicrophoneUsageDescription` and
`NSCameraUsageDescription`. Screen sharing needs no entitlement or usage string, because the system asks
for Screen Recording itself.

On iOS, `Info.plist` has the same two usage strings and the `audio` background mode, so a call survives
leaving the screen. Screen sharing needs the `RaindropBroadcast` extension target, the App Group in both
targets' entitlements, and `RTCAppGroupIdentifier` and `RTCScreenSharingExtension` in `Info.plist`; see
[Android and iOS](mobile.md#sharing-the-screen).

On Android, the main manifest has:

- `RECORD_AUDIO`, `MODIFY_AUDIO_SETTINGS`, `CAMERA` and `BLUETOOTH_CONNECT` (plus the legacy `BLUETOOTH`
  up to API 30);
- `INTERNET` and `ACCESS_NETWORK_STATE`. Release builds had no network access before these were in the
  main manifest;
- `FOREGROUND_SERVICE`, `FOREGROUND_SERVICE_MICROPHONE` and `POST_NOTIFICATIONS` for the ongoing-call
  service, and `POST_PROMOTED_NOTIFICATIONS` for showing it as an Android 16 Live Update;
- `FOREGROUND_SERVICE_MEDIA_PROJECTION`, with the service typed `microphone|mediaProjection`, for screen
  sharing.

### Native packages

flutter_webrtc and livekit_client ship Swift Package Manager manifests, so the Apple builds stay on SPM,
as does every iOS and macOS plugin in the app. There is no CocoaPods.

`native/raindrop_camera_effects` is an SPM package too, and depends on flutter_webrtc's own
`flutter-webrtc` and `WebRTC` products, the same cross-plugin dependency `livekit_client` already
declares. That is what lets our Objective-C include flutter_webrtc's public headers without vendoring or
forking anything. On Android it is a plain `com.android.library` with
`compileOnly project(':flutter_webrtc')` and `compileOnly` on the WebRTC AAR. Both are already in the app,
and a second copy of the AAR would be tens of megabytes of duplicate classes.

### The macOS network.server entitlement

`com.apple.security.network.server` is easy to miss, because nothing about it says "voice". Under the App
Sandbox it is what permits `bind()`, and WebRTC binds UDP and TCP sockets both to gather ICE candidates
and to receive audio. `network.client` covers only outgoing connections.

Without it a call almost works. The signalling WebSocket connects, since it is outgoing, and the server
admits the participant, but no media connection is ever established. The only ICE candidates the client
can offer are `tcp … typ host tcptype active` ones on port 9, and no connectivity check can succeed.
LiveKit logs the participant joining and being removed again without a connection, and the client retries
the whole join in a loop. Release builds carried `network.client` alone until this was found, so voice
worked from `flutter run` and failed only in release builds, as Android's missing network permissions did.

### Calls off screen

Keeping a call running on a phone that is not on screen needs opposite things on the two platforms. iOS
needs only the background mode above, and Android a foreground service of type `microphone`. Both go
through `CallSessionHost` (`core/voice/call_session_host.dart`), so the call site does not branch.

The media stack is initialized once at startup (`initializeVoice()` from `main`), because on a phone the
kind of audio session a call needs is fixed when the media library first initializes, not when a call
starts.

`CallSessionHost` also shows the call outside the app and brings its mute, deafen and leave controls back.
`describeCall` builds the description it carries, in generic words only while the app is locked. See
[Background and live calls](background-and-live-calls.md) for that, and [Android and iOS](mobile.md) for
phones.

## Not yet

- Push-to-talk.
- Sixty frames a second from iOS. Its screen comes through a broadcast extension, which does not keep
  up; see [On a phone](#on-a-phone).
- A hardware video codec for shares. H.264 would be cheap on most devices, but the frame cryptor would
  have to be read again for it first; see [Codecs](#codecs-and-the-frame-cryptor).
- Sound from a phone's screen. A whole screen is shared without sound everywhere.
- A window's sound on macOS and Linux ([why](#who-can-share-and-with-what-sound)).
- [Camera effects](#camera-effects) on Windows and Linux. Those two have no chain between the capturer
  and the video source to put a processor into, so `canUseCameraEffects` is false there and the sheet
  says so.
- Microphone volume, which has no API; see [Voice and video settings](#voice-and-video-settings).
- CallKit and ConnectionService. A call never rings, and does not show in the phone's own call UI.

## Related

- The server's [Voice doc](../../RaindropServer/docs/voice.md): permissions, reconciliation, the relay,
  the Voice API.
- [Channels](channels.md): the sidebar the calls are listed in.
- [Live updates](live-updates.md): how `voice.*` events arrive.
- [Android and iOS](mobile.md): background calls, the speaker, and what phones still cannot do.
- [Settings](settings.md) and [Storage](storage.md): where voice preferences live.
