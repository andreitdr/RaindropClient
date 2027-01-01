//! Sounds and videos, played where they are in the conversation.

use std::{
    cell::RefCell,
    collections::{HashMap, HashSet},
    path::Path,
    sync::{
        Arc,
        atomic::{AtomicBool, Ordering},
    },
    time::Duration,
};

use raindrop_system::{Frame, Player};
use slint::{ComponentHandle, Image, Rgba8Pixel, SharedPixelBuffer, Weak};

use crate::{MainWindow, Playback, PlayedData};

/// How long the longer edge of a video's pictures is, among the messages and over the whole window.
const SMALL: u32 = 960;
const LARGE: u32 = 1920;

struct Open {
    player: Player,
    picture: Image,
}

#[derive(Default)]
struct Players {
    /// By the file's id.
    open: HashMap<String, Open>,
    /// Those that are to play as soon as they are here.
    wanted: HashSet<String>,
}

thread_local! {
    static PLAYERS: RefCell<Players> = RefCell::default();
}

/// Has the window look at the players again, once for however much happened.
struct News {
    ui: Weak<MainWindow>,
    is_told: AtomicBool,
}

impl News {
    fn tell(self: &Arc<Self>) {
        if self.is_told.swap(true, Ordering::AcqRel) {
            return;
        }
        let it = self.clone();
        // It only fails when the window is gone.
        let _ = self.ui.upgrade_in_event_loop(move |ui| {
            it.is_told.store(false, Ordering::Release);
            PLAYERS.with_borrow_mut(|players| {
                for open in players.open.values_mut() {
                    if let Some(frame) = open.player.frame() {
                        open.picture = picture(&frame);
                    }
                }
            });
            turn(&ui);
        });
    }
}

fn picture(frame: &Frame) -> Image {
    // Nothing shows through a video, so its fourth byte is left out.
    let pixels = SharedPixelBuffer::<Rgba8Pixel>::clone_from_slice(&frame.pixels, frame.width, frame.height);
    Image::from_rgba8_premultiplied(pixels)
}

fn turn(ui: &MainWindow) {
    let playback = ui.global::<Playback<'_>>();
    playback.set_turn(playback.get_turn().wrapping_add(1));
}

fn with<T>(id: &str, act: impl FnOnce(&Open) -> T) -> Option<T> {
    PLAYERS.with_borrow(|players| players.open.get(id).map(act))
}

/// Ends them all, as another conversation is opened.
pub fn end(ui: &MainWindow) {
    PLAYERS.take();
    ui.global::<Playback<'_>>().set_whole("".into());
    turn(ui);
}

pub fn listen(ui: &MainWindow) {
    let news = Arc::new(News {
        ui: ui.as_weak(),
        is_told: AtomicBool::new(false),
    });
    let playback = ui.global::<Playback<'_>>();
    playback.on_want(|id| {
        PLAYERS.with_borrow_mut(|players| players.wanted.insert(id.into()));
    });
    playback.on_here(move |id, path, is_seen| {
        PLAYERS.with_borrow_mut(|players| {
            if !players.wanted.remove(id.as_str()) || players.open.contains_key(id.as_str()) {
                return;
            }
            let news = news.clone();
            let player = Player::open(Path::new(&path), is_seen.then_some(SMALL), move || news.tell());
            let picture = Image::default();
            players.open.insert(id.into(), Open { player, picture });
        });
    });
    playback.on_about(|id, _| with(&id, |open| about(&open.player)).unwrap_or_default());
    playback.on_picture(|id, _| with(&id, |open| open.picture.clone()).unwrap_or_default());
    playback.on_toggle(|id| {
        with(&id, |open| match open.player.now().is_playing {
            true => open.player.pause(),
            false => open.player.play(),
        });
    });
    playback.on_seek(|id, to| {
        with(&id, |open| {
            open.player.seek(open.player.now().length.mul_f32(to.clamp(0., 1.)))
        });
    });
    let window = ui.as_weak();
    playback.on_fill(move |id| {
        let Some(ui) = window.upgrade() else { return };
        let playback = ui.global::<Playback<'_>>();
        with(&playback.get_whole(), |open| open.player.draw_up_to(SMALL));
        with(&id, |open| open.player.draw_up_to(LARGE));
        ui.window().set_fullscreen(!id.is_empty());
        playback.set_whole(id);
    });
}

fn about(player: &Player) -> PlayedData {
    let now = player.now();
    let is_known = !now.length.is_zero();
    PlayedData {
        open: !now.has_failed,
        failed: now.has_failed,
        playing: now.is_playing,
        done: if is_known {
            now.position.div_duration_f32(now.length).min(1.)
        } else {
            0.
        },
        clock: if is_known {
            format!("{} / {}", clock(now.position), clock(now.length)).into()
        } else {
            "".into()
        },
    }
}

fn clock(time: Duration) -> String {
    let seconds = time.as_secs();
    let (hours, minutes, seconds) = (seconds / 3600, seconds / 60 % 60, seconds % 60);
    if hours > 0 {
        format!("{hours}:{minutes:02}:{seconds:02}")
    } else {
        format!("{minutes}:{seconds:02}")
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_clock_has_hours_only_when_there_are_some() {
        assert_eq!(clock(Duration::from_millis(9_900)), "0:09");
        assert_eq!(clock(Duration::from_secs(754)), "12:34");
        assert_eq!(clock(Duration::from_secs(3_725)), "1:02:05");
    }
}
