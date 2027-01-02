//! Keeps the sound of a share from breaking up: less of it is sent, or taken, when a connection is short.
//!
//! Pictures come in versions of which LiveKit gives everybody the best that arrives. It knows nothing of the kind for
//! sound, so each end does it by itself. Whoever shares sends less when their own connection is short, and whoever listens
//! takes the small version when theirs is.

use std::time::{Duration, Instant};

use livekit::webrtc::stats::RtcStats;

/// How many measurements in a row have to be bad. One may be a lift, or a door.
const IN_A_ROW: u32 = 2;

/// How long all has to be well before more is tried again. Each time that was too early it doubles.
const PATIENCE: Duration = Duration::from_secs(30);
const MOST_PATIENCE: Duration = Duration::from_secs(300);

/// From which part of the sound on that was made up, or of its packets that were lost, it can be heard.
const MADE_UP: f64 = 0.02;
const LOST: f64 = 0.05;

/// What a connection carries at least when sound is not what has to give way.
const ENOUGH: f64 = 300_000.;

/// Steps from the best to the least, down quickly and up slowly.
pub struct Ladder {
    step: usize,
    lowest: usize,
    bad: u32,
    good_since: Option<Instant>,
    patience: Duration,
    rose: Option<Instant>,
}

impl Ladder {
    pub fn new(lowest: usize) -> Self {
        Self {
            step: 0,
            lowest,
            bad: 0,
            good_since: None,
            patience: PATIENCE,
            rose: None,
        }
    }

    /// 0 is the best.
    pub fn step(&self) -> usize {
        self.step
    }

    /// Takes a measurement, and returns whether it is another step now.
    pub fn note(&mut self, is_bad: bool, now: Instant) -> bool {
        if is_bad {
            self.good_since = None;
            self.bad += 1;
            if self.bad < IN_A_ROW || self.step == self.lowest {
                return false;
            }
            self.bad = 0;
            if self.rose.take().is_some_and(|rose| now - rose < self.patience) {
                self.patience = (self.patience * 2).min(MOST_PATIENCE);
            }
            self.step += 1;
            return true;
        }
        self.bad = 0;
        let good_for = now - *self.good_since.get_or_insert(now);
        if self.step == 0 {
            if good_for >= MOST_PATIENCE {
                self.patience = PATIENCE;
            }
            return false;
        }
        if good_for < self.patience {
            return false;
        }
        (self.good_since, self.rose) = (None, Some(now));
        self.step -= 1;
        true
    }
}

/// How the sound that arrives is doing, from one look to the next.
#[derive(Default)]
pub struct Gauge(Option<Arrived>);

#[derive(Clone, Copy)]
struct Arrived {
    samples: u64,
    /// Those that were made up as nothing was there in time, but for silence.
    made_up: u64,
    packets: u64,
    lost: i64,
}

impl Gauge {
    /// Whether it breaks up. `None` while there is nothing to tell it from.
    pub fn read(&mut self, stats: &[RtcStats]) -> Option<bool> {
        let now = stats.iter().find_map(|stats| match stats {
            RtcStats::InboundRtp(stats) => Some(Arrived {
                samples: stats.inbound.total_samples_received,
                made_up: stats
                    .inbound
                    .concealed_samples
                    .saturating_sub(stats.inbound.silent_concealed_samples),
                packets: stats.received.packets_received,
                lost: stats.received.packets_lost,
            }),
            _ => None,
        })?;
        let before = self.0.replace(now)?;
        now.is_bad_since(before)
    }
}

impl Arrived {
    fn is_bad_since(self, before: Self) -> Option<bool> {
        let packets = self.packets.saturating_sub(before.packets);
        // Whoever shares has gone for a moment. Less of nothing would not help.
        if packets == 0 {
            return None;
        }
        let part = |some: u64, all: u64| if all == 0 { 0. } else { some as f64 / all as f64 };
        let samples = self.samples.saturating_sub(before.samples);
        let made_up = self.made_up.saturating_sub(before.made_up);
        // Packets that come late after all are taken off again.
        let lost = u64::try_from(self.lost - before.lost).unwrap_or_default();
        let (made_up, lost) = (part(made_up, samples), part(lost, packets + lost));
        log::debug!(
            "of a share's sound {:.1}% was made up, and {:.1}% lost",
            made_up * 100.,
            lost * 100.
        );
        Some(made_up > MADE_UP || lost > LOST)
    }
}

/// Whether the connection is too short for sound that is sent, going by what the other end says of it.
pub fn is_short(stats: &[RtcStats]) -> bool {
    stats.iter().any(|stats| match stats {
        RtcStats::RemoteInboundRtp(stats) => stats.remote_inbound.fraction_lost > LOST,
        RtcStats::CandidatePair(stats) => {
            let carries = stats.candidate_pair.available_outgoing_bitrate;
            stats.candidate_pair.nominated && carries > 0. && carries < ENOUGH
        }
        _ => false,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn it_goes_down_at_once_and_up_when_it_was_well_for_long() {
        let start = Instant::now();
        let at = |seconds| start + Duration::from_secs(seconds);
        let mut ladder = Ladder::new(2);
        assert!(!ladder.note(true, at(0)), "once says nothing");
        assert!(!ladder.note(false, at(1)));
        assert!(!ladder.note(true, at(2)));
        assert!(ladder.note(true, at(3)) && ladder.step() == 1);
        assert!(!ladder.note(true, at(4)));
        assert!(ladder.note(true, at(5)) && ladder.step() == 2);
        assert!(
            (6..20).all(|second| !ladder.note(true, at(second))),
            "there is nothing less"
        );

        assert!((20..50).all(|second| !ladder.note(false, at(second))));
        assert!(ladder.note(false, at(50)) && ladder.step() == 1);
        assert!((51..81).all(|second| !ladder.note(false, at(second))));
        assert!(ladder.note(false, at(81)) && ladder.step() == 0);
    }

    #[test]
    fn what_was_tried_too_early_is_tried_later_the_next_time() {
        let start = Instant::now();
        let mut ladder = Ladder::new(1);
        let mut now = start;
        // A connection that never carries more than the least.
        let mut waited = Vec::new();
        let mut since = start;
        while waited.len() < 6 {
            now += Duration::from_secs(1);
            let was = ladder.step();
            if ladder.note(was == 0, now) {
                if was == 1 {
                    waited.push((now - since).as_secs());
                }
                since = now;
            }
        }
        assert_eq!(waited, [31, 61, 121, 241, 301, 301]);
        // Then it is a good one, for long enough to forget that.
        for _ in 0..=300 {
            now += Duration::from_secs(1);
            ladder.note(false, now);
        }
        assert_eq!(ladder.patience, PATIENCE);
    }

    #[test]
    fn sound_breaks_up_when_it_is_made_up_or_lost_and_not_when_nobody_sends_any() {
        let before = Arrived {
            samples: 48_000,
            made_up: 500,
            packets: 50,
            lost: 3,
        };
        let after = |made_up: u64, packets: u64, lost: i64| {
            Arrived {
                samples: 96_000,
                made_up: 500 + made_up,
                packets: 50 + packets,
                lost: 3 + lost,
            }
            .is_bad_since(before)
        };
        assert_eq!(after(0, 50, 0), Some(false));
        assert_eq!(after(900, 50, 1), Some(false));
        assert_eq!(after(1_000, 50, 0), Some(true));
        assert_eq!(after(0, 45, 5), Some(true));
        assert_eq!(after(0, 50, -2), Some(false), "they came after all");
        assert_eq!(after(20_000, 0, 0), None);
    }
}
