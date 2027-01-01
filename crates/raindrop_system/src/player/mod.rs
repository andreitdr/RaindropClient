//! Plays one file: on Windows through the system's own player, elsewhere through libmpv.

#[cfg(windows)]
#[path = "windows.rs"]
mod system;

#[cfg(not(windows))]
#[path = "mpv.rs"]
mod system;

use std::{
    path::{Path, PathBuf},
    sync::{
        Arc, Mutex, MutexGuard, PoisonError,
        mpsc::{Receiver, Sender, channel},
    },
    thread,
    time::{Duration, Instant},
};

/// How a file is doing.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Playing {
    pub is_playing: bool,
    pub position: Duration,
    /// Zero until it is known.
    pub length: Duration,
    /// Across and down, zero for a sound or until it is known.
    pub size: (u32, u32),
    /// It is no file that this computer plays, or there is nothing to play it with.
    pub has_failed: bool,
}

/// One picture of a video, four bytes for each pixel: red, green, blue, and 255, as nothing shows through it.
pub struct Frame {
    pub width: u32,
    pub height: u32,
    pub pixels: Vec<u8>,
}

/// A picture that stands for a video.
pub struct Still {
    pub frame: Frame,
    pub size: (u32, u32),
    pub length: Duration,
}

pub struct Player {
    shared: Arc<Shared>,
    orders: Sender<Order>,
}

enum Order {
    Play,
    Pause,
    Seek(Duration),
    /// How long the longer edge of its pictures may be.
    Edge(u32),
    /// Something may be different from before.
    Look,
    /// There is another picture.
    Draw,
    /// It cannot be played.
    #[cfg(windows)]
    Fail,
    Close,
}

struct Shared {
    playing: Mutex<Playing>,
    frame: Mutex<Option<Frame>>,
    changed: Box<dyn Fn() + Send + Sync>,
}

/// What there is to play, and how.
struct Job {
    path: PathBuf,
    /// `None` when there is nothing to see.
    edge: Option<u32>,
    /// Otherwise it waits at its beginning, without a sound.
    plays: bool,
    shared: Arc<Shared>,
    orders: Receiver<Order>,
    /// For what the player says from threads of its own.
    tell: Sender<Order>,
}

/// Also after a thread of the player's has panicked.
fn hold<T>(kept: &Mutex<T>) -> MutexGuard<'_, T> {
    kept.lock().unwrap_or_else(PoisonError::into_inner)
}

impl Shared {
    /// Tells of it only if something is different.
    fn update(&self, change: impl FnOnce(&mut Playing)) {
        let is_other = {
            let mut playing = hold(&self.playing);
            let before = *playing;
            change(&mut playing);
            *playing != before
        };
        if is_other {
            (self.changed)();
        }
    }

    fn show(&self, frame: Frame) {
        *hold(&self.frame) = Some(frame);
        (self.changed)();
    }
}

impl Player {
    /// Plays it from its beginning. With an `edge` it is also seen, in pictures no longer than that. `changed` is
    /// called from other threads.
    pub fn open(path: &Path, edge: Option<u32>, changed: impl Fn() + Send + Sync + 'static) -> Self {
        Self::start(path, edge, true, changed)
    }

    fn start(path: &Path, edge: Option<u32>, plays: bool, changed: impl Fn() + Send + Sync + 'static) -> Self {
        let shared = Arc::new(Shared {
            playing: Mutex::default(),
            frame: Mutex::default(),
            changed: Box::new(changed),
        });
        let (orders, taken) = channel();
        let job = Job {
            path: path.to_owned(),
            edge,
            plays,
            shared: shared.clone(),
            orders: taken,
            tell: orders.clone(),
        };
        let told = shared.clone();
        thread::spawn(move || {
            if system::play(job).is_err() {
                told.update(|playing| {
                    playing.is_playing = false;
                    playing.has_failed = true;
                });
            }
        });
        Self { shared, orders }
    }

    pub fn now(&self) -> Playing {
        *hold(&self.shared.playing)
    }

    /// The newest picture, if there is another since the last time.
    pub fn frame(&self) -> Option<Frame> {
        hold(&self.shared.frame).take()
    }

    pub fn play(&self) {
        self.order(Order::Play);
    }

    pub fn pause(&self) {
        self.order(Order::Pause);
    }

    pub fn seek(&self, to: Duration) {
        self.order(Order::Seek(to));
    }

    /// Has it draw larger or smaller pictures from here on.
    pub fn draw_up_to(&self, edge: u32) {
        self.order(Order::Edge(edge));
    }

    fn order(&self, order: Order) {
        // It fails when the player has.
        let _ = self.orders.send(order);
    }
}

impl Drop for Player {
    fn drop(&mut self) {
        self.order(Order::Close);
    }
}

/// How large a video of this size is drawn.
fn fitting((width, height): (u32, u32), edge: u32) -> (u32, u32) {
    let longest = width.max(height).max(1);
    if longest <= edge {
        return (width, height);
    }
    let smaller = |side: u32| (u64::from(side) * u64::from(edge) / u64::from(longest)).max(1) as u32;
    (smaller(width), smaller(height))
}

/// A picture from two seconds into a video, or its first if it is short. Waits for it.
pub fn video_still(path: &Path, edge: u32) -> Option<Still> {
    const LONG: Duration = Duration::from_secs(4);
    const INTO_IT: Duration = Duration::from_secs(2);
    const SETTLES: Duration = Duration::from_millis(150);
    let (tell, told) = channel();
    let player = Player::start(path, Some(edge), false, move || {
        let _ = tell.send(());
    });
    // The newest picture once `is_it`, or once the time is up.
    let wait = |time: Duration, is_it: &dyn Fn(Playing) -> bool| {
        let until = Instant::now() + time;
        let mut frame = None;
        loop {
            frame = player.frame().or(frame);
            let now = player.now();
            if now.has_failed {
                return None;
            }
            // Where it is may be known before the picture of there is drawn.
            let is_ready = frame.is_some() && is_it(now);
            let left = until.saturating_duration_since(Instant::now());
            let left = if is_ready { left.min(SETTLES) } else { left };
            if told.recv_timeout(left).is_err() {
                return frame;
            }
        }
    };
    let first = wait(Duration::from_secs(5), &|now| !now.length.is_zero())?;
    let now = player.now();
    let mut frame = None;
    if now.length > LONG {
        player.seek(INTO_IT);
        frame = wait(INTO_IT, &|now| now.position + Duration::from_millis(200) >= INTO_IT);
    }
    Some(Still {
        frame: frame.unwrap_or(first),
        size: now.size,
        length: now.length,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    const VIDEO: &[u8] = include_bytes!("../../../raindrop_company/src/clouds.mp4");

    /// The file, and a player for it that tells of what happens.
    fn open(name: &str, bytes: &[u8]) -> (tempfile::TempDir, Player, Receiver<()>) {
        let folder = tempfile::tempdir().unwrap();
        let path = folder.path().join(name);
        std::fs::write(&path, bytes).unwrap();
        let (tell, told) = channel();
        let player = Player::open(&path, Some(320), move || {
            let _ = tell.send(());
        });
        (folder, player, told)
    }

    fn until(player: &Player, told: &Receiver<()>, what: &str, is_it: impl Fn(Playing) -> bool) {
        let start = Instant::now();
        while !is_it(player.now()) {
            assert!(
                start.elapsed() < Duration::from_secs(20),
                "never {what}: {:?}",
                player.now()
            );
            let _ = told.recv_timeout(Duration::from_millis(100));
        }
    }

    #[test]
    fn a_video_plays_stops_and_goes_elsewhere() {
        let (_folder, player, told) = open("clouds.mp4", VIDEO);
        until(&player, &told, "plays", |now| {
            now.is_playing && now.position > Duration::from_millis(200)
        });
        let now = player.now();
        assert_eq!(now.size, (640, 360));
        assert!(
            now.length.abs_diff(Duration::from_secs(6)) < Duration::from_millis(200),
            "{now:?}"
        );
        let frame = player.frame().expect("a picture");
        assert_eq!((frame.width, frame.height), (320, 180));
        assert_eq!(frame.pixels.len(), 320 * 180 * 4);
        assert!(
            frame.pixels.chunks(4).any(|pixel| pixel != &frame.pixels[..4]),
            "it is all one colour"
        );

        player.pause();
        until(&player, &told, "stops", |now| !now.is_playing);
        player.seek(Duration::from_secs(4));
        until(&player, &told, "is elsewhere", |now| {
            now.position >= Duration::from_millis(3900)
        });
        player.play();
        until(&player, &told, "ends", |now| {
            !now.is_playing && now.position > Duration::from_secs(5)
        });
        player.play();
        until(&player, &told, "begins again", |now| {
            now.is_playing && now.position < Duration::from_secs(3)
        });
    }

    #[test]
    fn what_is_no_video_fails() {
        let (_folder, player, told) = open("clouds.mp4", b"these are only words");
        until(&player, &told, "fails", |now| now.has_failed);
    }

    #[test]
    fn a_video_has_a_still() {
        let folder = tempfile::tempdir().unwrap();
        let path = folder.path().join("clouds.mp4");
        std::fs::write(&path, VIDEO).unwrap();
        let still = video_still(&path, 640).expect("a still");
        assert_eq!((still.frame.width, still.frame.height), (640, 360));
        assert_eq!(still.size, (640, 360));
        assert!(still.length > Duration::from_secs(5));
        assert!(video_still(&folder.path().join("none.mp4"), 640).is_none());
    }

    #[test]
    fn pictures_keep_their_proportions() {
        assert_eq!(fitting((1920, 1080), 960), (960, 540));
        assert_eq!(fitting((1080, 1920), 960), (540, 960));
        assert_eq!(fitting((320, 180), 960), (320, 180));
        assert_eq!(fitting((0, 0), 960), (0, 0));
    }
}
