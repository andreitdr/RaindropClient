//! What the app looks like: themes, and the colours drawn from them.

mod color;
mod theme;
mod themes;

pub use color::{Color, person_tone, readable_on};
pub use theme::{Palette, Surfaces, Theme};
pub use themes::{SYSTEM, Themes, is_built_in, shipped};

#[cfg(test)]
mod tests;
