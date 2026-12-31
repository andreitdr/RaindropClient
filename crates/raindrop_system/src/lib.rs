//! What the desktop app needs of Windows and Linux. On other systems it does little, so that the app can be tried there.

mod instance;
mod keystore;
mod notifications;
mod owner;
mod player;
mod tray;

pub use instance::OnlyOne;
pub use keystore::{read_key, write_key};
pub use notifications::{clear as clear_notifications, notify, on_open};
pub use owner::{can_check_owner, is_owner};
pub use player::{Frame, Player, Playing, Still, video_still};
pub use tray::has_tray;

/// What Linux knows the app by: the name of its desktop file, which its windows and its notifications have their icon
/// from. The packages install it (packaging/linux/build-packages.sh).
pub const DESKTOP_FILE: &str = "com.raindrop.raindrop_client";
