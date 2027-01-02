//! How cameras and shares are sent: in several versions at once, of which each viewer gets the largest that their own
//! connection carries. LiveKit's defaults are never relied on, as for some sizes its smaller version is as large as
//! the whole.

use std::collections::HashMap;
use std::time::{Duration, Instant};

use livekit::{
    options::{FecProtection, TrackPublishOptions, VideoCodec, VideoEncoding, VideoPreset},
    prelude::*,
    webrtc::{
        rtp_parameters::DegradationPreference,
        stats::{QualityLimitationReason, RtcStats},
        video_source::VideoResolution,
    },
};
use raindrop_media_api::{Camera, Limit, Sending, ShareQuality, Size};

/// What is sent under one such name is played together: the picture of a share, and its sound.
pub const SHARE: &str = "share";

/// A share starts on its smallest version and works its way up, which its encoder calls being limited too.
const WARMING_UP: Duration = Duration::from_secs(8);

/// Below this LiveKit sends fewer than three versions.
const SMALLEST_LONG_SIDE: u32 = 960;

struct Version {
    /// By how much its sides are smaller than the whole's.
    divided_by: f64,
    frame_rate: u32,
    kilobits: u32,
}

/// What a track is announced as, and how it is sent.
pub struct Plan {
    /// What its source says that it gives.
    pub announced: Size,
    pub options: TrackPublishOptions,
}

/// Its pictures have to fit into the room of `quality`.
pub fn of_share(quality: ShareQuality) -> Plan {
    let middle = quality.frame_rate.min(30);
    let top = share_kilobits(quality);
    let versions = match quality.height {
        1080.. => [(3., 15, 400), (1.5, middle, 1500), (1., quality.frame_rate, top)],
        720.. => [(3., 15, 200), (1.5, middle, 800), (1., quality.frame_rate, top)],
        _ => [(2.25, 15, 200), (1.5, middle, 400), (1., quality.frame_rate, top)],
    };
    let preference = if quality.is_document {
        DegradationPreference::MaintainResolution
    } else {
        // A picture that stutters is worse than a small one.
        DegradationPreference::MaintainFramerate
    };
    let mut plan = plan(TrackSource::Screenshare, quality.room(), &versions, preference);
    plan.options.stream = SHARE.into();
    plan
}

/// The most that goes out of the largest version, in thousands of bits a second.
fn share_kilobits(quality: ShareQuality) -> u32 {
    let at = match quality.frame_rate {
        0..=15 => 0,
        16..=24 => 1,
        25..=30 => 2,
        31.. => 3,
    };
    let of = match quality.height {
        1080.. => [2500, 3200, 4000, 6000],
        720.. => [1200, 1600, 2000, 3000],
        _ => [500, 700, 800, 1200],
    };
    of[at]
}

/// The size is what the camera is asked for; what it gives is close to it.
pub fn of_camera(height: u32) -> Plan {
    let versions: &[_] = match height {
        720.. => &[(4., 15, 120), (2., 20, 450), (1., 30, 1700)],
        540.. => &[(3., 15, 120), (1.5, 20, 450), (1., 25, 800)],
        _ => &[(2., 15, 120), (1., 20, 450)],
    };
    plan(
        TrackSource::Camera,
        Camera::asked(height).0,
        versions,
        DegradationPreference::MaintainFramerate,
    )
}

fn plan(source: TrackSource, room: Size, versions: &[(f64, u32, u32)], preference: DegradationPreference) -> Plan {
    let versions = versions.iter().map(|&(divided_by, frame_rate, kilobits)| Version {
        divided_by,
        frame_rate,
        kilobits,
    });
    let mut versions: Vec<_> = versions.collect();
    let top = versions.pop().expect("there is always one");
    // It has to look large enough for all of its versions. Those are told apart by their share of the whole, which
    // stays what it is.
    let long = room.width.max(if versions.len() > 1 { SMALLEST_LONG_SIDE } else { 0 });
    let announced = Size {
        width: long,
        height: (u64::from(room.height) * u64::from(long)).div_ceil(room.width.into()) as u32,
    };
    let smaller = versions.iter().map(|version| {
        let side = |side: u32| (f64::from(side) / version.divided_by).round() as u32;
        let bits = u64::from(version.kilobits) * 1000;
        VideoPreset::new(
            side(announced.width),
            side(announced.height),
            bits,
            version.frame_rate.into(),
        )
    });
    let options = TrackPublishOptions {
        source,
        // What LiveKit encrypts. The other codecs were not looked at for it.
        video_codec: VideoCodec::VP8,
        simulcast: true,
        simulcast_layers: Some(smaller.collect()),
        video_encoding: Some(VideoEncoding {
            max_bitrate: u64::from(top.kilobits) * 1000,
            max_framerate: top.frame_rate.into(),
        }),
        degradation_preference: Some(preference),
        fec: FecProtection::DISABLED,
        ..Default::default()
    };
    Plan { announced, options }
}

impl Plan {
    pub fn resolution(&self) -> VideoResolution {
        VideoResolution {
            width: self.announced.width,
            height: self.announced.height,
        }
    }
}

/// One version of a running share, as its encoder reports it.
#[derive(Clone, Debug, Default)]
struct Going {
    size: Size,
    frame_rate: f64,
    is_top: bool,
    reason: QualityLimitationReason,
}

/// Measures what goes out of a share.
pub struct Meter {
    since: Option<Instant>,
    before: Option<(u64, Instant)>,
    /// How many pictures each version had made.
    made: HashMap<String, u32>,
}

impl Meter {
    pub fn new() -> Self {
        Self {
            since: None,
            before: None,
            made: HashMap::new(),
        }
    }

    pub async fn read(&mut self, track: &LocalVideoTrack) -> Option<Sending> {
        let stats = track.get_stats().await.ok()?;
        let sends_top = track
            .publishing_layers()
            .iter()
            .any(|layer| layer.rid == "f" && layer.active);
        let mut bytes = 0;
        let mut going = Vec::new();
        for stats in &stats {
            let RtcStats::OutboundRtp(stats) = stats else {
                continue;
            };
            bytes += stats.sent.bytes_sent;
            let made = stats.outbound.frames_encoded;
            let before = self.made.insert(stats.outbound.rid.clone(), made).unwrap_or_default();
            // One that is not sent keeps the size it had, but no picture comes. WebRTC's own rate looks back for less than
            // a second, so it often misses the one that a still screen gives in that time.
            if made != before && stats.outbound.frame_width > 0 {
                going.push(Going {
                    size: Size {
                        width: stats.outbound.frame_width,
                        height: stats.outbound.frame_height,
                    },
                    frame_rate: stats.outbound.frames_per_second.max(1.),
                    is_top: stats.outbound.rid == "f",
                    reason: stats.outbound.quality_limitation_reason,
                });
            }
        }
        Some(self.sum_up(bytes, &going, sends_top, Instant::now()))
    }

    fn sum_up(&mut self, bytes: u64, going: &[Going], sends_top: bool, now: Instant) -> Sending {
        let before = self.before.replace((bytes, now));
        let Some(best) = going.iter().max_by_key(|going| going.size.width * going.size.height) else {
            return Sending::default();
        };
        let since = *self.since.get_or_insert(now);
        let is_settled = now - since >= WARMING_UP;
        let limited_by = match best.reason {
            QualityLimitationReason::Cpu => Some(Limit::Device),
            QualityLimitationReason::Bandwidth => is_settled.then_some(Limit::Connection),
            _ if best.is_top => None,
            // Switched off as nobody receives it, or on, with no room for it.
            _ if !sends_top => Some(Limit::Viewers),
            _ => is_settled.then_some(Limit::Connection),
        };
        let rate = before.and_then(|(before, at)| {
            let elapsed = (now - at).as_secs_f64();
            (elapsed > 0.).then(|| bytes.saturating_sub(before) as f64 * 8. / elapsed)
        });
        Sending {
            size: Some(best.size),
            frame_rate: best.frame_rate.round() as u32,
            bits_per_second: rate.unwrap_or_default() as u64,
            limited_by,
            sound: None,
        }
    }
}

#[cfg(test)]
mod tests {
    use std::slice;

    use livekit::options::compute_video_encodings;

    use super::*;

    fn quality(height: u32, frame_rate: u32) -> ShareQuality {
        ShareQuality {
            height,
            frame_rate,
            is_document: false,
        }
    }

    /// What LiveKit makes of a plan: how much smaller each version is, its pictures a second, and its kilobits.
    fn sent(plan: &Plan) -> Vec<(f64, f64, u64)> {
        let Size { width, height } = plan.announced;
        let encodings = compute_video_encodings(width, height, &plan.options);
        let mut sent: Vec<_> = encodings
            .iter()
            .map(|encoding| {
                (
                    encoding.scale_resolution_down_by.unwrap(),
                    encoding.max_framerate.unwrap(),
                    encoding.max_bitrate.unwrap() / 1000,
                )
            })
            .collect();
        sent.sort_by(|a, b| b.0.total_cmp(&a.0));
        for version in &mut sent {
            version.0 = (version.0 * 100.).round() / 100.;
        }
        sent
    }

    #[test]
    fn a_share_always_goes_out_in_three_versions() {
        assert_eq!(
            sent(&of_share(quality(1080, 30))),
            [(3., 15., 400), (1.5, 30., 1500), (1., 30., 4000)]
        );
        assert_eq!(
            sent(&of_share(quality(720, 60))),
            [(3., 15., 200), (1.5, 30., 800), (1., 60., 3000)]
        );
        assert_eq!(
            sent(&of_share(quality(480, 15))),
            [(2.25, 15., 200), (1.5, 15., 400), (1., 15., 500)]
        );
    }

    #[test]
    fn more_pixels_and_more_pictures_may_cost_more() {
        let heights = [480, 720, 1080];
        let rates = [15, 24, 30, 60];
        for (n, height) in heights.into_iter().enumerate() {
            let costs = rates.map(|rate| share_kilobits(quality(height, rate)));
            assert!(costs.is_sorted());
            if let Some(higher) = heights.get(n + 1) {
                assert!(
                    rates.iter().all(|rate| {
                        share_kilobits(quality(*higher, *rate)) > share_kilobits(quality(height, *rate))
                    })
                );
            }
        }
    }

    #[test]
    fn a_camera_has_smaller_versions_that_really_are() {
        for height in [360, 540, 720] {
            let sent = sent(&of_camera(height));
            assert_eq!(sent.len(), if height == 360 { 2 } else { 3 }, "{height}");
            assert!(
                sent.windows(2)
                    .all(|pair| pair[0].0 > pair[1].0 && pair[0].2 < pair[1].2),
                "{sent:?}"
            );
            assert_eq!(sent.last().unwrap().0, 1.);
        }
    }

    #[test]
    fn the_sharer_is_told_what_holds_it_back() {
        let start = Instant::now();
        let going = |height: u32, is_top, reason| Going {
            size: Size {
                width: height * 16 / 9,
                height,
            },
            frame_rate: 29.7,
            is_top,
            reason,
        };
        let limit = |going: &[Going], sends_top, after: u64| {
            let mut meter = Meter::new();
            meter.sum_up(0, going, sends_top, start);
            meter
                .sum_up(500_000, going, sends_top, start + Duration::from_secs(after))
                .limited_by
        };
        use QualityLimitationReason::{Bandwidth, Cpu, None as Nothing};
        let small = going(360, false, Nothing);
        assert_eq!(limit(&[going(1080, true, Nothing), small.clone()], true, 2), None);
        assert_eq!(limit(&[going(1080, true, Cpu)], true, 2), Some(Limit::Device));
        // Every share starts small, which is no fault of the connection.
        assert_eq!(limit(&[going(720, false, Bandwidth)], true, 2), None);
        assert_eq!(
            limit(&[going(720, false, Bandwidth)], true, 10),
            Some(Limit::Connection)
        );
        assert_eq!(limit(slice::from_ref(&small), true, 10), Some(Limit::Connection));
        assert_eq!(limit(slice::from_ref(&small), false, 10), Some(Limit::Viewers));

        let mut meter = Meter::new();
        meter.sum_up(0, slice::from_ref(&small), true, start);
        let sending = meter.sum_up(500_000, &[small], true, start + Duration::from_secs(2));
        assert_eq!((sending.frame_rate, sending.bits_per_second), (30, 2_000_000));
        assert_eq!(
            meter.sum_up(500_000, &[], true, start),
            Sending::default(),
            "nobody watches"
        );
    }
}
