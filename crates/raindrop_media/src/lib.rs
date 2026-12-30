//! The call engine: LiveKit, media encryption, the microphone, the camera and shared screens.
//!
//! The app reaches it through [`library`] alone, linked in on Apple platforms and loaded from a library of its own
//! everywhere else.

#[cfg(target_os = "android")]
mod android;
mod call;
mod engine;
pub mod library;
pub mod network;
