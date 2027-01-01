# Voice

Voice channels are group calls, with cameras and shared screens. The server decides who may join, speak and show
something. Sound and pictures go over LiveKit, whose address the server gives on joining. The server's side is
[here](../../RaindropServer/docs/voice.md).

| Where | What |
|---|---|
| [`core/voice`](../crates/raindrop_core/src/voice) | The one call this device may be in, who is in every call, and the person's choices |
| [`raindrop_media`](../crates/raindrop_media/src) | The call engine: LiveKit, encryption, what is sent and how well |
| [`app/voice`](../crates/raindrop_app/src/voice) | What the UIs draw: the call's view, its bar and buttons, the camera and share dialogs |
| `apps/*/…/calls` | Cameras, screens and sound, where the system has its own way |

Why the engine is a library of its own, and who takes the pictures on each system, is in
[architecture](architecture.md#the-call-engine-is-a-library-of-its-own).

## Joining, and staying in

One call at a time, whichever server it is on. Opening a voice channel joins nothing. When another of the person's devices
is in the call, the button says *Move the call to this device*.

1. Where calls are encrypted, this device gets the [key](#encryption) first. Without one it does not join.
2. The server is told, with the person's mute, so nobody sees them unmuted for a moment. It answers with a token.
3. The engine connects. LiveKit's signalling goes through the server that is already
   [pinned](network-layer.md#trusting-a-server): the engine opens no connection itself, it asks the core for one.

**When the network drops the call** it is put together again, up to five times over half a minute, each time as a new join
with a new key. It stays on the screen as *Reconnecting…*, and so does what the system shows of it: a phone lets no app
start that again from the background.

LiveKit first tries that by itself, and may begin anew without the app joining again. It then names what the others send
before its new connection is in use, and loses whatever is asked for at once. So the engine asks again when the connection
is there. Otherwise whoever comes back would neither hear nor see those who stayed.

**Sending and receiving have a connection each** (`single_peer_connection` is off). With one for both, LiveKit 0.15 now and
then stops negotiating for good right after somebody has joined, and from then on they get and send nothing new
([livekit/rust-sdks#1748](https://github.com/livekit/rust-sdks/issues/1748)).

**When somebody decided it**, it is not joined again, as they would decide the same: another device of theirs took it over,
they were removed, the channel is gone, it is full. The person is told once. The media server only says that it is over, so
the call waits up to a second for the server to say why.

**Hanging up** lets go of the microphone, the camera and the screen at once, and then tells the server. Quitting the app
does the same first, for a moment at most. A server notices five seconds after an app was killed.

**Each join has a number**, and what the engine says before it begins with that number belongs to the last call. Otherwise
whoever hangs up and joins again would hear that the call had ended.

## Mute and deafen

They belong to the person and not to the call, as a headset's switch does, and stay across restarts. Deafening mutes too,
and undeafening brings the microphone back as it was. Unmuting while deafened undeafens.

A microphone that does not open, because another app has it or there is none, does not end the call. The button says why
and tries again.

A moderator's mute, or a lost right to speak, shows as muted and says why.

## Each member

The menu of a member in a call: their volume up to 200%, a mute, and hiding their camera. All of it is only for this
person, on all of their devices, and nobody is told. *Mute for everyone* is there for whoever may.

A hidden camera is not sent to this device at all, which saves the connection too. It stays hidden when they turn it off
and on.

## Encryption

With `e2ee.voice.v1` nobody but the members hears a call, the media server included.

- **The key** comes from the voice channel's [MLS group](crypto.md#groups), and changes whenever that does. Every ten
  minutes the member with the lowest id moves the group on, so it happens once and not once for everybody.
- **What arrives in the clear** is not played or shown, and neither is anything else of whoever sent it, for as long as they
  are in the call.
- **What cannot be decrypted** is silent until it can.
- **What would go out in the clear** is taken back at once, and the person is told. That is the only thing between it and
  the media server.
- **VP8 and nothing else** for pictures. LiveKit leaves AV1 unencrypted while it says otherwise, so another codec is a
  question of security and not only of quality.

A lock in the call's bar says how it stands: closed when it is encrypted, with a clock while somebody cannot be decrypted,
open where the server has no encrypted calls.

`crates/raindrop_media/tests` runs all this against a media server. To hear for yourself that it holds, join the same room
with LiveKit's own tool and a token of the server's: it gets noise.

## Camera

Turning it on opens a dialog first, with what others would see, which camera, how good (360p, 540p or 720p), and what is
behind the person. **Nothing is sent while it is open.** It can be tried without a call from the settings.

The media server takes no camera before the server allows it. So the server is told first, then its permission is waited
for, then the camera is sent. Turning it off goes the other way round. The server counts how many a call may have.

Whoever turns it off and on again at once, as choosing another camera does, waits a moment longer: until the permission for
the first has been taken back. That would end the second otherwise. A share does the same.

**Effects** blur the background or put a picture in its place, on macOS, iOS and Android. They are
[RaindropCrypto's](../../RaindropCrypto/docs/video-effects.md), and run on each picture before it is encoded. When one
cannot be applied the camera goes on without it, and the person is told.

**On a phone** the camera goes off when the app leaves the screen, as the system stops it and others would see a picture
that stands still.

## Sharing a screen

A screen or a window on a computer, and the whole screen on a phone, which has nothing else to offer (`voice.screen.v1`).

**Sound is never shared without being asked for.** A screen goes without. A window's sound can go along on Windows 11, when
the person ticks the box, each time anew. Windows gives the sound of a program and all it started, so it is refused for a
window whose program started Raindrop, or the call would be heard twice. Other systems do not let an app take the sound of
one window.

### How good it is

The person picks *Automatic*, which is 1080p with 30 pictures a second, or a size and a rate. Either is the most it may be.
The server's owner may set less, which this client keeps to by itself, as the server cannot see an encrypted picture. An
iPhone gives 30 at most.

A share goes out in three versions at once ([`versions.rs`](../crates/raindrop_media/src/versions.rs)). The media server
gives each viewer the best that their own connection carries, and a version that nobody gets is not made. So nothing
measures a connection here.

With 15 pictures a second a share counts as a document: it stays sharp and gives up pictures. Otherwise it gives up a
little of both.

While sharing, a line says what goes out, and why when it is less than wanted: the connection, this device, or that nobody
watches it any larger.

### Watching

**Nobody's share is received before it is watched.** It shows as a card with *Watch*. A watched one takes the stage, with
its own volume, a smaller version for a connection that costs, and a full view. When the sharer leaves the call, it is a
card again if they come back.

### What ends it

The person, the window that closes, the right that is taken away, or the system. Each is told to the server, so nobody
waits for a picture that does not come.

- **Android** asks for each share, and hands the screen over only to an app with a service that says so in a notification.
  *Stop sharing* is there too.
- **iOS** has an extension do it ([`SampleHandler`](../apps/apple/RaindropBroadcast/SampleHandler.swift)), started by its
  own sheet. It hands each picture to the app, which encodes and encrypts it, and never touches the network. What is
  started from Control Centre without a call ends by itself.
- **macOS** wants its Screen Recording permission. The dialog says where to give it.

## Settings

Which microphone, speaker and camera, how loud the call is, and echo cancellation, noise suppression and gain control. On a
phone the system routes the sound, and a button in the call's bar picks the earpiece or the loudspeaker. There is no
volume for the microphone: gain control evens out a quiet one.

*System default* can be chosen again during a call. WebRTC keeps the last device it was given until the app quits, so the
engine asks for the default by name, at the start of every call too. Windows' is looked up, as WebRTC does not list it there,
and is the one it uses for calls.

## Not there

- Push-to-talk.
- A window's sound on macOS and Linux, and any sound of a phone's screen.
- Camera effects on Windows and Linux.
- A hardware encoder for shares: another codec would have to be proven safe first.
- A call in the phone's own list of calls. It never rings.
