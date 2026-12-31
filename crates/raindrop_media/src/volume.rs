//! How loud one member plays (see `volume.cc`).

use livekit::webrtc::audio_track::RtcAudioTrack;
use webrtc_sys::audio_track::ffi::{AudioTrack, audio_to_media};

type Handle = cxx::SharedPtr<AudioTrack>;

unsafe extern "C" {
    fn raindrop_set_volume(handle: *const std::ffi::c_void, volume: f64);
}

// A struct that is no larger than its one field begins with it. `Cargo.toml` names the exact version this is true of.
const _: () =
    assert!(size_of::<RtcAudioTrack>() == size_of::<Handle>() && align_of::<RtcAudioTrack>() == align_of::<Handle>());

/// 0 is silent, 1 as sent, and up to 10 is louder.
pub fn set(track: &RtcAudioTrack, volume: f64) {
    // SAFETY: an `RtcAudioTrack` is nothing but the handle, as said above. It is only borrowed.
    let handle = unsafe { &*std::ptr::from_ref(track).cast::<Handle>() };
    let media = audio_to_media(handle.clone());
    if let Some(media) = media.as_ref() {
        // SAFETY: the track lives as long as `media`, and it is one with sound.
        unsafe { raindrop_set_volume(std::ptr::from_ref(media).cast(), volume.clamp(0., 10.)) }
    }
}
