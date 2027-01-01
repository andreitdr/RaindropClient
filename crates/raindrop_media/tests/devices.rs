//! The sound devices outlive a call. In older LiveKit versions closing the last connection of the process shut
//! them down for good (livekit/rust-sdks#1468, still open); holding one idle connection is the way around it.

use std::time::Duration;

use livekit::{
    PlatformAudio,
    rtc_engine::lk_runtime::LkRuntime,
    webrtc::peer_connection_factory::{RtcConfiguration, native::PeerConnectionFactoryExt},
};

#[tokio::test(flavor = "multi_thread")]
async fn devices_are_still_there_after_the_last_connection_closes() {
    let Ok(_audio) = PlatformAudio::new() else {
        eprintln!("skipped: no sound devices");
        return;
    };
    let runtime = LkRuntime::instance();
    let before = runtime.pc_factory().playout_devices();
    let connection = runtime.pc_factory().create_peer_connection(RtcConfiguration::default());
    drop(connection.expect("a connection"));
    tokio::time::sleep(Duration::from_millis(500)).await;
    assert_eq!(runtime.pc_factory().playout_devices(), before);
}
