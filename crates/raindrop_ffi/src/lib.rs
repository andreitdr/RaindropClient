//! The core for Swift and Kotlin.

mod prototype;

pub use prototype::{TrialMessage, trial_page};

uniffi::setup_scaffolding!();
