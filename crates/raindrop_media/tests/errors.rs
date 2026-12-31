//! What WebRTC refuses comes back as an error. On Linux its C++ library is not the system's, and an error that is thrown
//! by one and caught with the other would end the program.

use livekit::webrtc::{
    MediaType,
    audio_source::native::NativeAudioSource,
    peer_connection_factory::RtcConfiguration,
    prelude::{AudioSourceOptions, MediaStreamTrack, RtcAudioSource},
    rtp_transceiver::{RtpTransceiverDirection, RtpTransceiverInit},
};
use livekit::{prelude::LocalAudioTrack, rtc_engine::lk_runtime::LkRuntime};

#[test]
fn a_connection_that_is_closed_refuses_a_track() {
    let runtime = LkRuntime::instance();
    let connection = runtime
        .pc_factory()
        .create_peer_connection(RtcConfiguration::default())
        .expect("a connection");
    connection.close();
    let init = RtpTransceiverInit {
        direction: RtpTransceiverDirection::SendOnly,
        stream_ids: Vec::new(),
        send_encodings: Vec::new(),
    };
    let refused = connection.add_transceiver_for_media(MediaType::Audio, init);
    assert!(refused.is_err());
    let source = NativeAudioSource::new(AudioSourceOptions::default(), 48_000, 1, 100);
    let track = LocalAudioTrack::create_audio_track("mic", RtcAudioSource::Native(source));
    assert!(
        connection
            .add_track(MediaStreamTrack::Audio(track.rtc_track()), &["stream"])
            .is_err()
    );
}
