//! The way of this device's own pictures: from what the app took, through an effect and to the right size, to the call
//! and to the screen. Each lane has a thread, and a picture that comes while the last one is still under way takes the
//! place of whichever waits.

use std::{
    sync::Arc,
    thread,
    time::{Duration, Instant},
};

use livekit::webrtc::{
    prelude::{I420Buffer, VideoFrame, VideoRotation},
    video_source::native::NativeVideoSource,
};
use parking_lot::{Condvar, Mutex};
use raindrop_media_api::{Effect, EffectState, Event, FeedId, Lens, Pixels, Size};

use crate::{effects::Effects, engine::Report, picture};

/// A screen on which nothing changes gives no pictures, and whoever starts to watch would see nothing.
const REPEATED_AFTER: Duration = Duration::from_secs(1);

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Drawn {
    pub size: Size,
    pub pixels: Pixels,
}

/// What becomes of the pictures.
#[derive(Clone, Default)]
pub struct Course {
    /// Into the call.
    pub to: Option<NativeVideoSource>,
    /// They are made to fit this, if it is given.
    pub room: Option<Size>,
    /// A second gets no more of them than this.
    pub frame_rate: Option<u32>,
    pub effect: Effect,
    pub drawn: Option<Drawn>,
}

struct Taken {
    size: Size,
    pixels: Pixels,
    bytes: Vec<u8>,
}

#[derive(Default)]
struct State {
    waiting: Option<Taken>,
    course: Course,
    is_new_course: bool,
    is_over: bool,
}

#[derive(Default)]
struct Shared {
    state: Mutex<State>,
    changed: Condvar,
}

/// Ends when it is dropped.
pub struct Lane(Arc<Shared>);

impl Lane {
    pub fn open(lens: Lens, course: Course, report: Arc<dyn Report>) -> Self {
        let shared = Arc::new(Shared::default());
        shared.state.lock().course = course;
        shared.state.lock().is_new_course = true;
        let run = Run {
            shared: shared.clone(),
            lens,
            report,
            effects: Effects::default(),
            pace: Pace::default(),
            last: None,
        };
        let name = format!("raindrop-{lens:?}").to_lowercase();
        let started = thread::Builder::new().name(name).spawn(move || run.run());
        started.expect("the system starts threads");
        Self(shared)
    }

    pub fn take(&self, size: Size, pixels: Pixels, bytes: &[u8]) {
        let taken = Taken {
            size,
            pixels,
            bytes: bytes.to_vec(),
        };
        self.0.state.lock().waiting = Some(taken);
        self.0.changed.notify_one();
    }

    pub fn set(&self, change: impl FnOnce(&mut Course)) {
        let mut state = self.0.state.lock();
        change(&mut state.course);
        state.is_new_course = true;
        self.0.changed.notify_one();
    }
}

impl Drop for Lane {
    fn drop(&mut self) {
        self.0.state.lock().is_over = true;
        self.0.changed.notify_one();
    }
}

struct Run {
    shared: Arc<Shared>,
    lens: Lens,
    report: Arc<dyn Report>,
    effects: Effects,
    pace: Pace,
    /// What was sent last, and when.
    last: Option<(I420Buffer, Instant)>,
}

impl Run {
    fn run(mut self) {
        loop {
            let (taken, course, is_new) = {
                let mut state = self.shared.state.lock();
                while state.waiting.is_none() && !state.is_new_course && !state.is_over {
                    if self.shared.changed.wait_for(&mut state, REPEATED_AFTER).timed_out() {
                        break;
                    }
                }
                if state.is_over {
                    return;
                }
                let is_new = std::mem::take(&mut state.is_new_course);
                (state.waiting.take(), state.course.clone(), is_new)
            };
            if is_new && let Some(state) = self.effects.set(&course.effect) {
                self.tell(state);
            }
            match taken {
                Some(taken) => self.pass(&taken, &course),
                None => self.repeat(&course, is_new),
            }
        }
    }

    fn pass(&mut self, taken: &Taken, course: &Course) {
        if !self.pace.takes(course.frame_rate, Instant::now()) {
            return;
        }
        let Some(mut picture) = picture::read(taken.size, taken.pixels, &taken.bytes) else {
            log::warn!("{:?}: a picture is shorter than it says", self.lens);
            return;
        };
        if let Some(room) = course.room {
            let size = picture::fitted(taken.size, room);
            if let Some(smaller) = picture::scaled(&mut picture, size) {
                picture = smaller;
            }
        }
        if let Some(state) = self.effects.apply(&mut picture) {
            self.tell(state);
        }
        send(&picture, course);
        draw(&*self.report, self.lens.feed(), &mut picture, 0, course.drawn);
        self.last = Some((picture, Instant::now()));
    }

    /// Only a screen stands still.
    fn repeat(&mut self, course: &Course, is_new: bool) {
        let Some((picture, at)) = self.last.as_mut().filter(|_| self.lens == Lens::Screen) else {
            return;
        };
        if is_new || at.elapsed() >= REPEATED_AFTER {
            send(picture, course);
            draw(&*self.report, self.lens.feed(), picture, 0, course.drawn);
            *at = Instant::now();
        }
    }

    fn tell(&self, state: EffectState) {
        self.report.report(Event::Effect { on: self.lens, state }, &[]);
    }
}

fn send(picture: &I420Buffer, course: &Course) {
    if let Some(source) = &course.to {
        source.capture_frame(&VideoFrame::new(VideoRotation::VideoRotation0, picture));
    }
}

/// Hands a picture to the app, no larger than it draws it.
pub fn draw(report: &dyn Report, feed: FeedId, picture: &mut I420Buffer, turned: u16, drawn: Option<Drawn>) {
    let Some(drawn) = drawn else {
        return;
    };
    let whole = picture::size_of(picture);
    let size = picture::fitted(whole, covering(whole, drawn.size, turned));
    // Making it a little smaller costs more than it saves.
    let smaller = (whole.width > size.width + size.width / 4)
        .then(|| picture::scaled(picture, size))
        .flatten();
    let picture = smaller.as_ref().unwrap_or(picture);
    let event = Event::Picture {
        feed,
        size: picture::size_of(picture),
        turned,
    };
    report.report(event, &picture::write(picture, drawn.pixels));
}

/// How large a picture has to be to fill a place of this size, where its shape is another and what is too much is cut
/// off.
fn covering(picture: Size, place: Size, turned: u16) -> Size {
    let place = if turned.is_multiple_of(180) {
        place
    } else {
        Size {
            width: place.height,
            height: place.width,
        }
    };
    let ratio = |place: u32, picture: u32| f64::from(place) / f64::from(picture.max(1));
    let scale = ratio(place.width, picture.width).max(ratio(place.height, picture.height));
    Size {
        width: (f64::from(picture.width) * scale).ceil() as u32,
        height: (f64::from(picture.height) * scale).ceil() as u32,
    }
}

/// Lets through no more pictures in a second than wanted, evenly.
#[derive(Default)]
struct Pace {
    next: Option<Instant>,
}

impl Pace {
    fn takes(&mut self, frame_rate: Option<u32>, now: Instant) -> bool {
        let Some(frame_rate) = frame_rate else {
            return true;
        };
        let step = Duration::from_secs(1) / frame_rate.max(1);
        // Cameras are not exact either: one that comes a little early is not dropped for it.
        let next = self.next.filter(|next| now + step > *next).unwrap_or(now);
        if now + step / 4 < next {
            return false;
        }
        self.next = Some(next.max(now.checked_sub(step).unwrap_or(now)) + step);
        true
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_camera_that_is_faster_than_wanted_is_thinned_out_evenly() {
        let start = Instant::now();
        let count = |camera: f64, wanted: u32| {
            let mut pace = Pace::default();
            let taken = (0..(10. * camera) as u32).map(|n| start + Duration::from_secs_f64(f64::from(n) / camera));
            taken.filter(|at| pace.takes(Some(wanted), *at)).count()
        };
        assert_eq!(count(30., 30), 300);
        assert!((148..=152).contains(&count(30., 15)), "{}", count(30., 15));
        assert!((236..=244).contains(&count(60., 24)), "{}", count(60., 24));
        // It does not make up pictures there are not.
        assert_eq!(count(10., 30), 100);
    }

    #[test]
    fn a_picture_is_as_large_as_its_place_needs() {
        let size = |width, height| Size { width, height };
        assert_eq!(covering(size(1280, 720), size(320, 180), 0), size(320, 180));
        // It fills a square, and its sides are cut off.
        assert_eq!(covering(size(1280, 720), size(90, 90), 0), size(160, 90));
        assert_eq!(covering(size(1280, 720), size(90, 160), 90), size(160, 90));
    }
}
