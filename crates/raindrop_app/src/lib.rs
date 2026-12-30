//! What every screen shows and does, for the three UIs to draw. See `docs/architecture.md`.

// What a screen waits for is nested deeper than the compiler expects.
#![recursion_limit = "256"]

mod app;
mod chat;
mod home;
mod observe;
mod page;
mod paint;
mod platform;
mod qr;
mod screen;
mod screens;
mod server;
#[cfg(test)]
mod tests;
mod wording;

pub use app::{App, Notice, Stage, Window};
pub use chat::{
    Aim, BodyNote, ChatBody, ChatRow, ChatRows, ChatState, ChatView, Composer, ComposerAbout, ComposerKey, DraftFile,
    Failure, FileLook, FileRow, FileState, HeadTimer, MentionOffer, MessageRow, ReactionChip, ReplyLine, RowMark,
    Viewer, all_reactions, quick_reactions,
};
pub use home::{Content, Home, RailServer};
pub use observe::{Listener, Subscription};
pub use page::*;
pub use paint::Paint;
pub use platform::{Host, LogLevel, PickedFile, Platform, PlatformError, SavePlace, System, VideoStill};
pub use qr::{Qr, read_qr};
pub use screen::Screen;
pub use server::{MainPane, Person, ServerView, Sidebar, SidebarChannel, SidebarList, SidebarSection};

uniffi::setup_scaffolding!();
