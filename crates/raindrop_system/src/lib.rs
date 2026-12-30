//! What the desktop app needs of Windows and Linux. On other systems it does nothing, so that the app can be tried there.

mod keystore;
mod owner;

pub use keystore::{read_key, write_key};
pub use owner::{can_check_owner, is_owner};
