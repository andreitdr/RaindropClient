//! How the call is doing, as every screen shows it.

use std::{
    collections::{BTreeMap, BTreeSet},
    time::SystemTime,
};

use raindrop_media_api::{Encryption, Feed, Feeds, Lens, NoSound, Rights, Stopped, Version};

use super::engine::EngineError;
use crate::error::ApiError;

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Place {
    pub server: String,
    pub channel: String,
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum Status {
    #[default]
    Joining,
    Connected,
    /// The connection went, and is being put back.
    Reconnecting,
}

/// The one call that this device is in, across all servers: the person has one pair of ears.
#[derive(Clone, Debug, PartialEq)]
pub struct Call {
    pub place: Place,
    pub status: Status,
    /// From when it was first connected, whatever happened since.
    pub connected_at: Option<SystemTime>,
    /// Members who are speaking, the person included.
    pub speaking: BTreeSet<String>,
    /// By a moderator, for everybody.
    pub is_server_muted: bool,
    /// The person may only listen.
    pub is_suppressed: bool,
    /// Nobody hears the person, though it is nobody's decision: something else has the microphone, or there is none.
    /// It may work another time.
    pub has_no_microphone: bool,
    pub encryption: Encryption,
    pub rights: Rights,
    pub camera: Sent,
    pub share: Sent,
    /// Whether the server lets a whole screen carry sound.
    pub takes_screen_sound: bool,
    /// What is shared, while something is.
    pub shared: Option<Shared>,
    pub feeds: Feeds,
    /// Whose shares the person watches, and at what size at most.
    pub watching: BTreeMap<String, Version>,
    /// Something was refused, and the call goes on without it.
    pub warning: Option<Warning>,
}

/// The person's camera, or what they share.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct Sent {
    /// Whether the server carries such a thing at all.
    pub is_offered: bool,
    /// Whether the person may not: they lack the permission, or every place for it is taken.
    pub is_suppressed: bool,
    pub is_on: bool,
    /// It is being turned on or off right now.
    pub is_busy: bool,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Shared {
    /// What the system calls the screen or window. Empty on a phone.
    pub name: String,
    pub is_window: bool,
    pub has_sound: bool,
    /// Why it has none, and cannot be given any.
    pub no_sound: Option<NoSound>,
}

impl Call {
    pub(super) fn new(place: Place, status: Status) -> Self {
        Self {
            place,
            status,
            connected_at: None,
            speaking: BTreeSet::new(),
            is_server_muted: false,
            is_suppressed: false,
            has_no_microphone: false,
            encryption: Encryption::None,
            rights: Rights::default(),
            camera: Sent::default(),
            share: Sent::default(),
            takes_screen_sound: false,
            shared: None,
            feeds: Feeds::default(),
            watching: BTreeMap::new(),
            warning: None,
        }
    }

    /// The camera or the share of `member`, or this device's own. `None` as long as there is nothing to draw.
    pub fn feed(&self, member: Option<&str>, of: Lens) -> Option<&Feed> {
        self.feeds
            .feeds
            .iter()
            .find(|feed| feed.of == of && feed.member.as_deref() == member)
    }
}

/// Why a call could not be joined.
#[derive(Clone, Debug, thiserror::Error)]
pub enum JoinError {
    #[error("Not signed in to this server.")]
    NotSignedIn,
    #[error("This call could not be end-to-end encrypted: {0}")]
    NotEncrypted(String),
    #[error(transparent)]
    Refused(#[from] ApiError),
    #[error(
        "This server carries calls over \"{0}\", which this version of Raindrop does not support. Updating the app may \
         help."
    )]
    OtherTransport(String),
    #[error(transparent)]
    Engine(#[from] EngineError),
    #[error("Could not connect to the call.")]
    NotConnected,
    /// The person left it, or joined another, while it was being joined.
    #[error("You left the call.")]
    GivenUp,
}

/// Why a call ended, when that was not the person's own doing on this device.
#[derive(Clone, Copy, Debug, PartialEq, Eq, thiserror::Error)]
pub enum Ended {
    #[error("You joined this call from another device.")]
    Replaced,
    #[error("You joined another call from another device.")]
    Moved,
    #[error("You were removed from the call.")]
    Removed,
    #[error("The call ended.")]
    Over,
    #[error("The server ended the call.")]
    ByServer,
    #[error("You can no longer join that channel, so you left the call.")]
    NotAllowed,
    #[error("The channel was deleted.")]
    ChannelDeleted,
    #[error("You were signed out of this server.")]
    SignedOut,
    #[error("The call filled up while you were reconnecting.")]
    Full,
    #[error("You can no longer join that call.")]
    NotAllowedBack,
    #[error("Lost the connection to the call.")]
    Lost,
    #[error("You left the call.")]
    Left,
}

impl Ended {
    /// From what the server says of somebody who left. `None` when they did it themselves.
    pub(super) fn of(reason: &str) -> Option<Self> {
        Some(match reason {
            "left" => return None,
            "moved" => Self::Moved,
            "permission_lost" => Self::NotAllowed,
            "session_ended" => Self::SignedOut,
            "channel_deleted" => Self::ChannelDeleted,
            "server_ended" => Self::ByServer,
            "disconnected" => Self::Lost,
            _ => Self::Left,
        })
    }
}

/// Something that was refused, or gave up, in a call that goes on.
#[derive(Clone, Debug, PartialEq, thiserror::Error)]
pub enum Warning {
    #[error("Your camera could not be started. Please try again.")]
    CameraNotStarted,
    #[error("Your camera could not be opened ({0}).")]
    CameraNotOpened(String),
    #[error("Your camera could not be encrypted, so it was turned off.")]
    CameraNotEncrypted,
    #[error("Your camera effect could not be applied ({0}).")]
    EffectFailed(String),
    #[error("Your screen could not be shared. Please try again.")]
    ShareNotStarted,
    #[error("Your screen could not be captured ({0}).")]
    ShareNotCaptured(String),
    #[error("Your screen share could not be encrypted, so it was stopped.")]
    ShareNotEncrypted,
    #[error("The window you were sharing closed.")]
    WindowClosed,
    #[error("The sound couldn't be captured, so only the picture is being shared.")]
    SoundNotCaptured,
    #[error(
        "You can't be heard in this call right now, so the sound you were sharing was stopped. The picture is still being \
         shared."
    )]
    SoundNotAllowed,
    #[error("Somebody's video could not be received.")]
    NotReceived,
    #[error(transparent)]
    Refused(#[from] ApiError),
}

impl Warning {
    /// Of a camera that stopped by itself. Nothing is said where the server took the permission away, as the button
    /// says why.
    pub(super) fn of_camera(why: Stopped) -> Option<Self> {
        match why {
            Stopped::NotAllowed => None,
            Stopped::NotEncrypted => Some(Self::CameraNotEncrypted),
            Stopped::Failed { reason } => Some(Self::CameraNotOpened(reason)),
        }
    }

    /// Of a share's sound, while its picture goes on.
    pub(super) fn of_sound(why: &Stopped) -> Self {
        match why {
            Stopped::NotAllowed => Self::SoundNotAllowed,
            Stopped::NotEncrypted | Stopped::Failed { .. } => Self::SoundNotCaptured,
        }
    }

    pub(super) fn of_share(why: Stopped) -> Option<Self> {
        match why {
            Stopped::NotAllowed => None,
            Stopped::NotEncrypted => Some(Self::ShareNotEncrypted),
            Stopped::Failed { reason } => Some(Self::ShareNotCaptured(reason)),
        }
    }
}
