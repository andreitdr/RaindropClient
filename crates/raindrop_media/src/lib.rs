//! The call engine: LiveKit, media encryption, the microphone, the camera and shared screens.
//!
//! The app reaches it through [`library`] alone, linked in on Apple platforms and loaded from a library of its own
//! everywhere else.

#[cfg(target_os = "android")]
mod android;
mod buffer;
mod call;
#[cfg(not(any(target_os = "ios", target_os = "android")))]
mod capture;
mod effects;
mod engine;
mod journal;
mod lane;
pub mod library;
pub mod network;
mod picture;
mod sound;
mod steady;
mod trust;
mod versions;
mod viewer;
mod volume;
