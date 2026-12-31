//! Cameras and screens, drawn as they come.

use std::{
    cell::RefCell,
    collections::{BTreeSet, HashMap},
    sync::{
        Arc,
        atomic::{AtomicBool, Ordering},
    },
};

use parking_lot::Mutex;
use raindrop_app::App;
use raindrop_core::voice::{Canvas, Drawing};
use raindrop_media_api::Size;
use slint::{ComponentHandle, Image, Rgba8Pixel, SharedPixelBuffer, Weak};

use crate::{Feeds, MainWindow};

type Pixels = SharedPixelBuffer<Rgba8Pixel>;

/// Before the window has said how large a feed is drawn.
const USUAL: Size = Size {
    width: 480,
    height: 270,
};

struct Open {
    canvas: Arc<Latest>,
    drawing: Drawing,
    picture: Image,
}

thread_local! {
    static OPEN: RefCell<HashMap<u64, Open>> = RefCell::default();
}

/// Has the window draw again, once for however many pictures came.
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
            OPEN.with_borrow_mut(|open| {
                for feed in open.values_mut() {
                    if let Some(pixels) = feed.canvas.picture.lock().take() {
                        // Nothing shows through it, so its fourth byte is as good multiplied as not.
                        feed.picture = Image::from_rgba8_premultiplied(pixels);
                    }
                }
            });
            let feeds = ui.global::<Feeds<'_>>();
            feeds.set_turn(feeds.get_turn().wrapping_add(1));
        });
    }
}

/// The last picture of a feed. One that was not drawn in time makes room for the next.
struct Latest {
    picture: Mutex<Option<Pixels>>,
    news: Arc<News>,
}

impl Canvas for Latest {
    fn draw(&self, size: Size, turned: u16, bytes: &[u8]) {
        *self.picture.lock() = Some(upright(size, turned, bytes));
        self.news.tell();
    }
}

/// `turned` is how far it has to be turned clockwise.
fn upright(size: Size, turned: u16, bytes: &[u8]) -> Pixels {
    let (width, height) = (size.width as usize, size.height as usize);
    if turned.is_multiple_of(360) {
        return Pixels::clone_from_slice(bytes, size.width, size.height);
    }
    let is_across = !turned.is_multiple_of(180);
    let (columns, rows) = if is_across { (height, width) } else { (width, height) };
    let mut pixels = Pixels::new(columns as u32, rows as u32);
    let (from, _) = bytes.as_chunks::<4>();
    for (at, pixel) in pixels.make_mut_slice().iter_mut().enumerate() {
        let (x, y) = (at % columns, at / columns);
        let (from_x, from_y) = match turned % 360 {
            90 => (y, height - 1 - x),
            180 => (width - 1 - x, height - 1 - y),
            _ => (width - 1 - y, x),
        };
        *pixel = from[from_y * width + from_x].into();
    }
    pixels
}

/// Draws those that are in sight, and no longer any other.
pub struct Drawn {
    app: Arc<App>,
    news: Arc<News>,
    shown: BTreeSet<u64>,
}

impl Drawn {
    pub fn new(ui: &MainWindow, app: Arc<App>) -> Self {
        let news = Arc::new(News {
            ui: ui.as_weak(),
            is_told: AtomicBool::new(false),
        });
        let shown = BTreeSet::new();
        Self { app, news, shown }
    }

    pub fn show(&mut self, feeds: BTreeSet<u64>) {
        if feeds == self.shown {
            return;
        }
        // Dropped outside, as each tells the engine.
        let gone: Vec<_> = OPEN.with_borrow_mut(|open| open.extract_if(|feed, _| !feeds.contains(feed)).collect());
        drop(gone);
        for feed in feeds.difference(&self.shown) {
            let canvas = Arc::new(Latest {
                picture: Mutex::default(),
                news: self.news.clone(),
            });
            let open = Open {
                drawing: self.app.draw_on(*feed, USUAL, canvas.clone()),
                canvas,
                picture: Image::default(),
            };
            OPEN.with_borrow_mut(|all| all.insert(*feed, open));
        }
        self.shown = feeds;
    }
}

pub fn listen(ui: &MainWindow) {
    let feeds = ui.global::<Feeds<'_>>();
    feeds.on_picture(|feed, _| {
        let picture = |id: u64| OPEN.with_borrow(|open| open.get(&id).map(|open| open.picture.clone()));
        feed.parse().ok().and_then(picture).unwrap_or_default()
    });
    let window = ui.as_weak();
    feeds.on_sized(move |feed, width, height| {
        let scale = window.upgrade().map_or(1., |ui| ui.window().scale_factor());
        let pixels = |length: f32| (length * scale).round().max(2.) as u32;
        let size = Size {
            width: pixels(width),
            height: pixels(height),
        };
        // It may be asked for a moment before it is there: then it has the usual size, and is asked for again when its
        // place changes.
        OPEN.with_borrow(|open| {
            if let Some(open) = feed.parse().ok().and_then(|id: u64| open.get(&id)) {
                open.drawing.resize(size);
            }
        });
    });
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_picture_that_lies_on_its_side_is_put_upright() {
        // One and two above three and four, and five and six.
        let bytes: Vec<u8> = (1..=6).flat_map(|shade| [shade; 4]).collect();
        let size = Size { width: 2, height: 3 };
        let shades = |turned| {
            let pixels = upright(size, turned, &bytes);
            let shades: Vec<_> = pixels.as_slice().iter().map(|pixel| pixel.r).collect();
            (pixels.width(), shades)
        };
        assert_eq!(shades(0), (2, vec![1, 2, 3, 4, 5, 6]));
        assert_eq!(shades(90), (3, vec![5, 3, 1, 6, 4, 2]));
        assert_eq!(shades(180), (2, vec![6, 5, 4, 3, 2, 1]));
        assert_eq!(shades(270), (3, vec![2, 4, 6, 1, 3, 5]));
    }
}
