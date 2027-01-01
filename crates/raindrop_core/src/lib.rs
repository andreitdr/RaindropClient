//! Everything Raindrop does that is not drawing. See `docs/architecture.md`.

pub mod app;
pub mod channels;
pub mod chat;
pub mod device_sync;
pub mod error;
pub mod files;
pub mod identity;
pub mod layout;
pub mod look;
pub mod members;
pub mod messages;
pub mod net;
pub mod notifications;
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
