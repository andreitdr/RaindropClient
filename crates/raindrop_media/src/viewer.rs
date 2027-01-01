//! Somebody's video on its way to the screen, for as long as it is drawn there.

use std::sync::Arc;

use futures_util::StreamExt;
use livekit::{
    track::RemoteVideoTrack,
    webrtc::{prelude::VideoRotation, video_stream::native::NativeVideoStream},
};
use raindrop_media_api::FeedId;
use tokio::{sync::watch, task::JoinHandle};

use crate::{
    engine::Report,
    lane::{Drawn, draw},
};

pub struct Viewer {
    drawn: watch::Sender<Drawn>,
    showing: JoinHandle<()>,
}

impl Viewer {
    pub fn open(track: &RemoteVideoTrack, feed: FeedId, drawn: Drawn, report: Arc<dyn Report>) -> Self {
        let mut pictures = NativeVideoStream::new(track.rtc_track());
        let (drawn, now) = watch::channel(drawn);
        let showing = tokio::spawn(async move {
            while let Some(picture) = pictures.next().await {
                let turned = match picture.rotation {
                    VideoRotation::VideoRotation0 => 0,
                    VideoRotation::VideoRotation90 => 90,
                    VideoRotation::VideoRotation180 => 180,
                    VideoRotation::VideoRotation270 => 270,
                };
                let drawn = *now.borrow();
                draw(&*report, feed, &mut picture.buffer.to_i420(), turned, Some(drawn));
            }
        });
        Self { drawn, showing }
    }

    pub fn set(&self, drawn: Drawn) {
        self.drawn.send_replace(drawn);
    }
}

impl Drop for Viewer {
    fn drop(&mut self) {
        self.showing.abort();
    }
}
