//! Calls: the bar and the buttons that are there wherever the person is, the view of a voice channel, and all that is
//! chosen on the way.

pub(crate) mod browsers;
pub(crate) mod camera;
mod feed;
pub(crate) mod member;
mod outside;
mod people;
mod share;
mod system;
mod tools;
mod view;

pub use feed::{FeedCanvas, FeedDrawing, FeedPicture};
pub use outside::{Glance, Outside};
pub use people::{CallMark, CallPerson, Speaking};
pub(crate) use system::SystemCapture;
pub use system::{
    CallFilm, CallSystem, CameraWish, PictureFormat, PicturePlane, ScreenBegun, ScreenWish, SoundFormat, SystemBrowser,
    SystemCamera, SystemScreen, WithoutSound,
};
pub(crate) use tools::run;
pub use tools::{Bars, CallBar, CallTone, Tool};
pub use view::{
    FullShare, OwnShare, ShareCard, ShareVolume, SmallShare, StageShare, TileLook, VoiceBanner, VoiceCounter,
    VoiceFoot, VoiceState, VoiceTile, VoiceView,
};
