# raindrop_camera_effects

Attaches a native per-frame processor to a camera track that `flutter_webrtc` is already capturing. It runs on iOS,
macOS and Android.

## Contents

- [Why this plugin exists](#why-this-plugin-exists)
- [What it does](#what-it-does)
- [The Android difference](#the-android-difference)
- [What it depends on](#what-it-depends-on)
- [Platforms](#platforms)

## Why this plugin exists

Raindrop's camera effects run in Rust (`../../../RaindropCrypto/crates/raindrop_video`). To reach a camera frame at
all, something native has to sit in the capture pipeline, because the Flutter media library exposes no way to touch a
frame from Dart.

`flutter_webrtc` already has that hook and already makes it public. Only its own Dart layer does not use it:

| | iOS / macOS | Android |
|---|---|---|
| Plugin instance | `+[FlutterWebRTCPlugin sharedSingleton]` (public header) | `public static FlutterWebRTCPlugin sharedSingleton` |
| Track by id | `.localTracks`, a public property (`trackId → id<LocalTrack>`) | `public LocalTrack getLocalTrack(String trackId)` |
| Frame hook | `-[LocalVideoTrack addProcessing:]` with the `ExternalVideoProcessingDelegate` protocol, both in public headers | `LocalVideoTrack.addProcessor(ExternalVideoFrameProcessing)`; every captured frame already flows through it |

So nothing of `flutter_webrtc` is forked or patched: no `dependency_overrides`, no sha pin, no rebasing onto upstream.

## What it does

`attach` looks the track up by the id Dart already holds, wraps it in a processor, and hands that processor a function
address plus an opaque context. Both are plain integers that came from Rust by way of Dart. Attaching twice replaces the
first processor. `detach` removes it, and is safe for a track that has none. `isSupported` says whether this platform
can attach one at all.

On Apple the plugin links against nothing of Raindrop's and holds no Raindrop symbol. It moves pixels to an address it
is told about, and would work as well against any other processor.

## The Android difference

A Java method cannot call a function pointer. So on Android the per-frame call goes through JNI into the same Rust
library, bound by name: `com.raindrop.video.NativeFrameProcessor.processI420`, declared here and exported by
`libraindrop_crypto_ffi.so`. The Dart bridge already loads that library for the encryption core, so this plugin has no
CMake block, no NDK toolchain of its own and no second `.so`. The class sits in `com.raindrop.video` because that name
is RaindropCrypto's contract, not this plugin's; see its
[`docs/video-effects.md`](../../../RaindropCrypto/docs/video-effects.md). `processAddress` is still accepted and
ignored, so Dart has one API for every platform.

Two more things differ, both because of how Android delivers frames:

- **A camera frame here is usually a GPU texture.** `toI420()` is a readback that produces a *new* buffer, so the frame
  cannot be rewritten in place as it can on Apple, and the processed frame has to be a new `VideoFrame`.
- **Somebody has to release that buffer.** `new VideoFrame(buffer, …)` takes over the caller's reference and nothing
  downstream releases it, and it cannot be released before the sink has seen it. So it is released one frame later. By
  then the sink has returned, and if it needed the buffer for longer it took its own reference, so whichever release
  comes last is the one that frees it.

## What it depends on

It uses flutter_webrtc's public API: the three rows in the table above. A version bump needs those three checked, which
is far less than a patch would need. The client's [`docs/voice.md`](../../docs/voice.md#camera-effects) says the same.

Nothing of flutter_webrtc ships inside this plugin. On Apple it is an SPM package depending on flutter_webrtc's own
`flutter-webrtc` and `WebRTC` products, the same cross-plugin dependency `livekit_client` already declares. On Android
it is `compileOnly project(':flutter_webrtc')` plus `compileOnly` on the WebRTC AAR, because both are already in the app
and a second copy of the AAR would be tens of megabytes of duplicate classes.

## Platforms

iOS, macOS and Android. Windows and Linux report unsupported: there `flutter_webrtc`'s C++ keeps its track registry
`protected` and has no processing chain between capturer and source at all, so they need a different approach. The camera
itself works on every platform. Only the effects are gated, by `canUseCameraEffects`.
