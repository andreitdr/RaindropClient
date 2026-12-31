//! Pictures that move, on their way to the screen.

use std::sync::Arc;

use raindrop_core::voice::{Canvas, Drawing};
use raindrop_media_api::Size;

use crate::app::App;

/// Implemented by the UI.
#[uniffi::export(with_foreign)]
pub trait FeedCanvas: Send + Sync {
    /// Called on the engine's own threads, which wait for it.
    fn draw(&self, picture: FeedPicture);
}

/// Its bytes are only there during the call that brings it: on Apple's systems the brightness, then both colours in turns
/// at half the size, and elsewhere red, green, blue and opacity. Its rows have no gaps between them.
#[derive(Clone, Copy, Debug, uniffi::Record)]
pub struct FeedPicture {
    pub width: u32,
    pub height: u32,
    /// Clockwise, in degrees: how it has to be turned to be upright.
    pub turned: u16,
    pub address: u64,
    pub length: u64,
}

/// Goes on until it is let go.
#[derive(uniffi::Object)]
pub struct FeedDrawing(Drawing);

#[uniffi::export]
impl FeedDrawing {
    /// The place is this large now, in pixels.
    pub fn resize(&self, width: u32, height: u32) {
        self.0.resize(Size { width, height });
    }
}

struct Foreign(Arc<dyn FeedCanvas>);

impl Canvas for Foreign {
    fn draw(&self, size: Size, turned: u16, bytes: &[u8]) {
        self.0.draw(FeedPicture {
            width: size.width,
            height: size.height,
            turned,
            address: bytes.as_ptr() as u64,
            length: bytes.len() as u64,
        });
    }
}

#[uniffi::export(name = "Client")]
impl App {
    /// Draws a feed in a place of this size, in pixels: somebody's camera, a share, or the person's own.
    pub fn draw_feed(&self, feed: u64, width: u32, height: u32, canvas: Arc<dyn FeedCanvas>) -> Arc<FeedDrawing> {
        let drawing = self.draw_on(feed, Size { width, height }, Arc::new(Foreign(canvas)));
        Arc::new(FeedDrawing(drawing))
    }
}

impl App {
    /// The same for a UI in Rust.
    pub fn draw_on(&self, feed: u64, size: Size, canvas: Arc<dyn Canvas>) -> Drawing {
        self.core().calls.draw(feed, size, canvas)
    }
}
