//! How long what arrives waits before it is played. Whoever talks is answered, so a voice waits as little as it can. A
//! share is only watched, and with a little time in hand what was lost is there again before it is missed.

use std::time::Duration;

use livekit::webrtc::rtp_receiver::RtpReceiver;
use webrtc_sys::rtp_receiver::ffi;

/// Of a share, its picture and its sound alike, so that they stay together.
pub const USUAL: Duration = Duration::from_millis(200);

/// The same where it has broken up.
pub const IN_TROUBLE: Duration = Duration::from_millis(500);

type Handle = cxx::SharedPtr<ffi::RtpReceiver>;

// A struct that is no larger than its one field begins with it. `Cargo.toml` names the exact version this is true of.
const _: () =
    assert!(size_of::<RtpReceiver>() == size_of::<Handle>() && align_of::<RtpReceiver>() == align_of::<Handle>());

pub fn hold(receiver: &RtpReceiver, least: Duration) {
    // SAFETY: an `RtpReceiver` is nothing but the handle, as said above. It is only borrowed.
    let handle = unsafe { &*std::ptr::from_ref(receiver).cast::<Handle>() };
    if let Some(receiver) = handle.as_ref() {
        receiver.set_jitter_buffer_minimum_delay(true, least.as_secs_f64());
    }
}
