//! Everything Raindrop does that is not drawing. See `docs/architecture.md`.

pub mod app;
pub mod error;
pub mod identity;
pub mod layout;
pub mod look;
pub mod messages;
pub mod net;
pub mod person;
mod random;
pub mod servers;
pub mod settings;
pub mod storage;
mod tasks;
#[cfg(test)]
mod testing;
mod time;
pub mod voice;
