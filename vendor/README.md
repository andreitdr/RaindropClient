# Changed copies of other people's crates

`[patch.crates-io]` in [`Cargo.toml`](../Cargo.toml) puts these in the place of the published ones.

## livekit

LiveKit's Rust client 0.15.0 (Apache 2.0), as published, without its examples. Each change has *Raindrop:* in a comment beside it:

| Where | What | Why |
|---|---|---|
| `room/participant/local_participant.rs` | A track from a source with two channels is announced as stereo | The media server answers as if it had one otherwise, and that is what WebRTC sends |
| `rtc_engine/peer_transport.rs` | The answer to an offer with `sprop-stereo=1` has `stereo=1` | WebRTC decodes one channel otherwise. LiveKit does it only with a single connection for both ways, which [has to stay off](../docs/voice.md#joining-and-staying-in) |
| `room/track/*_track.rs` | `transceiver()` is public | To change what a share's sound may cost without sending it anew, and how long it waits before it is played |
| `Cargo.toml` | The crate's own warnings are not shown | Cargo does that for every crate it downloads, and they are not ours to fix |

**With a new version of LiveKit** copy it here anew and make the changes again, or drop this when LiveKit has them. The engine's
tests fail when stereo is lost.
