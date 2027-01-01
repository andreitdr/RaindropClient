// How loud one member plays. WebRTC has it for each track, and LiveKit's Rust interface does not pass it on.

#include "api/media_stream_interface.h"

namespace {

// `livekit_ffi::MediaStreamTrack` as webrtc-sys 0.4 lays it out: a shared pointer to what keeps WebRTC's threads, and
// then a reference to the track, which is one pointer.
struct Track {
  const void* runtime[2];
  webrtc::MediaStreamTrackInterface* track;
};

}  // namespace

// `handle` is such a track, and one with sound.
extern "C" void raindrop_set_volume(const void* handle, double volume) {
  auto* track = static_cast<const Track*>(handle)->track;
  if (auto* source = static_cast<webrtc::AudioTrackInterface*>(track)->GetSource()) {
    source->SetVolume(volume);
  }
}
