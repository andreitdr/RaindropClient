//! What every screen shows and does, for the three UIs to draw. See `docs/architecture.md`.

mod app;
mod home;
mod observe;
mod page;
mod paint;
mod platform;
mod qr;
mod screen;
mod screens;
#[cfg(test)]
mod tests;
mod wording;

pub use app::{App, Notice, Stage, Window};
pub use home::{Content, Home, RailServer};
pub use observe::{Listener, Subscription};
pub use page::*;
pub use paint::Paint;
pub use platform::{Host, LogLevel, Platform, PlatformError, System};
pub use qr::{Qr, read_qr};
pub use screen::Screen;

uniffi::setup_scaffolding!();
