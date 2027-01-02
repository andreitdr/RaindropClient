//! What every screen shows and does, for the three UIs to draw. See `docs/architecture.md`.

mod app;
mod chat;
mod discovery;
mod home;
mod kit;
mod notifications;
mod observe;
mod page;
mod paint;
mod platform;
mod qr;
mod screen;
mod screens;
mod server;
mod shelf;
#[cfg(test)]
mod tests;
mod voice;
mod wording;

pub use app::{App, Notice, Stage, Window};
pub use chat::{
    Aim, BodyNote, ChatBody, ChatRow, ChatRows, ChatState, ChatView, Composer, ComposerAbout, ComposerKey, DraftFile,
    Failure, HeadTimer, MentionOffer, MessageRow, ReactionChip, ReplyLine, RowMark, all_reactions, quick_reactions,
};
pub use discovery::LanDiscovery;
pub use home::{Content, Home, HomeLayout, HomePane, PaneKind, RailServer};
pub use observe::{Listener, Subscription};
pub use page::*;
pub use paint::{Avatar, Paint};
pub use platform::{
    HeardServices, Host, LogLevel, NetworkService, Notification, PickedFile, Platform, PlatformError, PushKey,
    PushService, PushToken, SavePlace, System, VideoStill,
};
pub use qr::{Qr, read_qr};
pub use screen::Screen;
pub use screens::{
    DraftButton, DraftPane, DraftSlot, LayoutDraft, LayoutDrop, LayoutGrip, LayoutHint, LayoutRules, button_room,
};
pub use server::{
    Badge, MainPane, MemberGroup, MemberList, MemberRow, Person, ServerView, Sidebar, SidebarChannel, SidebarList,
    SidebarSection,
};
pub use shelf::{FileLook, FileRow, FileShelf, FileState, Viewer};
pub use voice::{
    Bars, CallBar, CallFilm, CallMark, CallPerson, CallSystem, CallTone, CameraWish, FeedCanvas, FeedDrawing,
    FeedPicture, FullShare, Glance, Outside, OwnShare, PictureFormat, PicturePlane, ScreenBegun, ScreenWish, ShareCard,
    ShareVolume, SmallShare, SoundFormat, Speaking, StageShare, SystemBrowser, SystemCamera, SystemScreen, TileLook,
    Tool, VoiceBanner, VoiceCounter, VoiceFoot, VoiceState, VoiceTile, VoiceView, WithoutSound,
};

uniffi::setup_scaffolding!();
