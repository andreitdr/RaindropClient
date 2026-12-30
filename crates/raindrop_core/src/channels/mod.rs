//! A server's channels: which there are, in which order, and changing them.

mod arrange;
mod list;
mod names;

pub use arrange::{Section, SectionTitle};
pub use list::{Blocked, Channels};
pub use names::why_not_a_name;

use raindrop_proto::v1;

use crate::servers::permissions;

/// Sections and channels are shown in this order.
#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub enum ChannelKind {
    /// Direct messages are text channels too.
    Text,
    Voice,
    /// From a newer server. It is listed, and there is nothing to open.
    Unknown,
}

impl ChannelKind {
    pub fn wire_name(self) -> &'static str {
        match self {
            Self::Text => "text",
            Self::Voice => "voice",
            Self::Unknown => "",
        }
    }
}

/// A channel as this member sees it.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Channel {
    pub id: String,
    pub name: String,
    pub kind: ChannelKind,
    pub permissions: Vec<String>,
    /// Among those of its category.
    pub position: i32,
    pub category: Option<String>,
    pub topic: Option<String>,
    /// The two members of a direct channel. Its name says nothing.
    pub participants: Vec<String>,
    /// How many seconds after it was sent a message goes. Those sent before this was set stay as they were.
    pub disappear_after: Option<u32>,
}

impl From<v1::Channel> for Channel {
    fn from(channel: v1::Channel) -> Self {
        let is_direct = channel.r#type == "direct";
        Self {
            id: channel.channel_id,
            name: channel.name,
            kind: match channel.r#type.as_str() {
                "text" | "direct" => ChannelKind::Text,
                "voice" => ChannelKind::Voice,
                _ => ChannelKind::Unknown,
            },
            permissions: channel.your_permissions,
            position: channel.position,
            category: channel.category_id,
            topic: channel.topic,
            participants: if is_direct { channel.participant_ids } else { Vec::new() },
            disappear_after: channel.disappear_after_seconds,
        }
    }
}

impl Channel {
    /// Whether this member may do this here: one of [`permissions`].
    pub fn can(&self, permission: &str) -> bool {
        self.permissions.iter().any(|held| held == permission)
    }

    pub fn is_direct(&self) -> bool {
        !self.participants.is_empty()
    }

    /// Whom a direct channel is with.
    pub fn other_than(&self, me: &str) -> Option<&str> {
        let other = self.participants.iter().find(|id| !id.eq_ignore_ascii_case(me));
        other.or(self.participants.first()).map(String::as_str)
    }

    pub fn can_set_disappearing(&self) -> bool {
        self.kind == ChannelKind::Text && (self.is_direct() || self.can(permissions::MANAGE_MESSAGES))
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Category {
    pub id: String,
    pub name: String,
}

impl From<v1::ChannelCategory> for Category {
    fn from(category: v1::ChannelCategory) -> Self {
        Self {
            id: category.category_id,
            name: category.name,
        }
    }
}

/// Every channel and category the person may see, in order.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct ChannelList {
    pub channels: Vec<Channel>,
    pub categories: Vec<Category>,
}

impl ChannelList {
    pub fn get(&self, id: &str) -> Option<&Channel> {
        self.channels.iter().find(|channel| channel.id == id)
    }

    /// The channel that a server opens with: `last`, the one it was left at, or the first there is to read.
    ///
    /// Never a direct one by itself. One that has just appeared is still being set up by whoever opened it, and joining
    /// its encryption before they add this device would leave their first message unreadable.
    pub fn to_open(&self, last: Option<&str>) -> Option<&Channel> {
        let shared = || self.channels.iter().filter(|channel| !channel.is_direct());
        last.and_then(|id| self.get(id))
            .or_else(|| shared().find(|channel| channel.kind == ChannelKind::Text))
            .or_else(|| shared().next())
    }

    pub fn direct(&self) -> impl Iterator<Item = &Channel> {
        self.channels.iter().filter(|channel| channel.is_direct())
    }
}
