//! What the tests of several crates need. Never part of the app.

use std::time::Duration;

/// Long enough for a busy computer, and those that CI runs on are very busy. Nothing waits for it unless something is
/// wrong.
pub const SOON: Duration = Duration::from_secs(if option_env!("CI").is_some() { 60 } else { 15 });

mod base32;
mod log;
mod media_server;
mod raindrop_server;
mod tls;

pub use base32::secret_of;
pub use log::print_log;
pub use media_server::MediaServer;
pub use raindrop_server::RaindropServer;
pub use tls::TlsServer;
