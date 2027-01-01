//! The channel list, with everything that can be done in it.

use raindrop_core::{
    channels::{Channel, ChannelKind, ChannelList, Section, SectionTitle},
    layout::buttons,
    servers::{capabilities, followed::Reading, permissions},
};

use super::{ServerView, channel_title, section_kind};
use crate::{
    notifications,
    page::{Button, Icon, MenuItem},
    paint::Avatar,
    platform::System,
    screens::reports,
    voice::{CallPerson, Tool},
    wording::disappearing_label,
};

#[derive(Clone, Debug, Default, PartialEq, uniffi::Record)]
pub struct Sidebar {
    /// The server's name, which leads to its settings.
    pub title: String,
    /// Reports that wait for the person, beside the name.
    pub reports: Option<Badge>,
    pub list: SidebarList,
    pub person: Person,
}

/// A small number.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct Badge {
    pub label: String,
    /// The same in words.
    pub description: String,
}

/// The person themselves, below the list.
#[derive(Clone, Debug, Default, PartialEq, uniffi::Record)]
pub struct Person {
    pub name: String,
    pub avatar: Avatar,
    /// Beside the name, whatever the layout has below it.
    pub settings: Option<Tool>,
}

#[derive(Clone, Debug, Default, PartialEq, uniffi::Enum)]
pub enum SidebarList {
    #[default]
    Waiting,
    Failed {
        text: String,
        button: Button,
    },
    Empty {
        text: String,
        buttons: Vec<Button>,
    },
    Channels {
        sections: Vec<SidebarSection>,
        /// Whether channels can be dragged: onto another to go before it, or onto a heading to go last.
        can_drag: bool,
        /// Below all of them.
        button: Option<Button>,
    },
}

#[derive(Clone, Debug, PartialEq, uniffi::Record)]
pub struct SidebarSection {
    pub id: String,
    pub title: String,
    /// At the end of the heading.
    pub button: Option<Button>,
    /// Behind a button there. It has one or the other.
    pub menu: Vec<MenuItem>,
    /// Whether a channel can be put here.
    pub takes_channels: bool,
    pub channels: Vec<SidebarChannel>,
}

#[derive(Clone, Debug, PartialEq, uniffi::Record)]
pub struct SidebarChannel {
    pub id: String,
    pub icon: Icon,
    pub title: String,
    pub selected: bool,
    /// Somebody wrote there since the person last read it.
    pub unread: bool,
    pub muted: bool,
    pub menu: Vec<MenuItem>,
    /// Who is in its call.
    pub callers: Vec<CallPerson>,
}

pub(super) fn section_id(title: SectionTitle<'_>) -> String {
    match title {
        SectionTitle::Kind(kind) => format!("kind {}", kind.wire_name()),
        SectionTitle::Category(category) => category.id.clone(),
    }
}

/// What this member may do in the list, beside what each channel says for itself.
struct May {
    create: bool,
    arrange: bool,
    has_layout: bool,
    has_disappearing: bool,
}

pub(crate) fn channel_icon(channel: &Channel) -> Icon {
    match channel.kind {
        _ if channel.is_direct() => Icon::Direct,
        ChannelKind::Voice => Icon::Speaker,
        ChannelKind::Text | ChannelKind::Unknown => Icon::Channel,
    }
}

impl ServerView {
    pub(super) fn draw_sidebar(&self) {
        let list = self.app.core().shared.list.get(self.server());
        let name = self.open.username().borrow().clone();
        let sidebar = Sidebar {
            title: list.map(|server| server.name).unwrap_or_default(),
            reports: reports::waiting(&self.open),
            list: self.list(),
            person: Person {
                avatar: self.app.avatar(&self.open, &self.open.session.user.user_id, &name),
                name,
                settings: self.app.tool(buttons::SETTINGS),
            },
        };
        self.sidebar.send_if_modified(|shown| {
            let changed = *shown != sidebar;
            *shown = sidebar;
            changed
        });
    }

    fn list(&self) -> SidebarList {
        let session = &self.open.session;
        let has_layout = session.offers(capabilities::CHANNEL_LAYOUT);
        let may = May {
            create: self.may_create(),
            arrange: has_layout && self.open.roles().can(permissions::RENAME_CHANNELS),
            has_layout,
            has_disappearing: session.offers(capabilities::DISAPPEARING_MESSAGES),
        };
        let channels = self.open.channels().list().watch();
        let channels = channels.borrow();
        let list = match &*channels {
            Reading::Loading => return SidebarList::Waiting,
            Reading::Failed(error) => {
                return SidebarList::Failed {
                    text: error.to_string(),
                    button: Button::quiet("retry", "Try again"),
                };
            }
            Reading::Ready(list) if list.channels.is_empty() => return nothing(may.create),
            Reading::Ready(list) => list,
        };
        let chosen = self.app.chosen_channel(self.server());
        let selected = list.to_open(chosen.as_deref()).map(|channel| channel.id.as_str());
        let even_empty: &[_] = if may.create {
            &[ChannelKind::Text, ChannelKind::Voice]
        } else {
            &[]
        };
        let sections = list.sections(even_empty);
        let mut sections: Vec<_> = sections
            .iter()
            .map(|section| self.section(list, section, selected, &may))
            .collect();
        let direct: Vec<_> = list
            .direct()
            .map(|channel| self.channel(channel, selected, direct_menu(channel, &may)))
            .collect();
        if !direct.is_empty() {
            sections.push(SidebarSection {
                id: "direct".into(),
                title: "Direct messages".into(),
                button: None,
                menu: Vec::new(),
                takes_channels: false,
                channels: direct,
            });
        }
        let is_phone = matches!(self.app.host().system, System::Android | System::Ios);
        let new = Button::quiet("category", "New category").icon(Icon::NewFolder);
        SidebarList::Channels {
            sections,
            // On a phone, holding a channel opens its menu.
            can_drag: may.arrange && !is_phone,
            button: may.arrange.then_some(new),
        }
    }

    fn section(&self, list: &ChannelList, section: &Section<'_>, selected: Option<&str>, may: &May) -> SidebarSection {
        let button = match section_kind(section.title) {
            Some(ChannelKind::Text) if may.create => Some(("text", "Create text channel")),
            Some(ChannelKind::Voice) if may.create => Some(("voice", "Create voice channel")),
            _ => None,
        };
        let (title, menu) = match section.title {
            SectionTitle::Kind(ChannelKind::Text) => ("Text channels".into(), Vec::new()),
            SectionTitle::Kind(ChannelKind::Voice) => ("Voice channels".into(), Vec::new()),
            SectionTitle::Kind(ChannelKind::Unknown) => ("Other".into(), Vec::new()),
            SectionTitle::Category(category) => {
                let at = list.categories.iter().position(|known| known == category);
                let is_last = at.is_some_and(|at| at + 1 == list.categories.len());
                let menu = vec![
                    MenuItem::new("rename", Icon::Edit, "Rename category"),
                    MenuItem::new("up", Icon::Up, "Move up").enabled(at != Some(0)),
                    MenuItem::new("down", Icon::Down, "Move down").enabled(!is_last),
                    MenuItem::new("delete", Icon::Delete, "Delete category").danger(),
                ];
                (category.name.clone(), if may.arrange { menu } else { Vec::new() })
            }
        };
        let last = section.channels.len().saturating_sub(1);
        let channels = section.channels.iter().enumerate().map(|(at, channel)| {
            let has_categories = !list.categories.is_empty();
            let menu = shared_menu(channel, (at > 0, at < last, has_categories), may);
            self.channel(channel, selected, menu)
        });
        SidebarSection {
            id: section_id(section.title),
            title,
            button: button.map(|(id, label)| Button::quiet(id, label).icon(Icon::Add)),
            menu,
            takes_channels: true,
            channels: channels.collect(),
        }
    }

    fn channel(&self, channel: &Channel, selected: Option<&str>, mut menu: Vec<MenuItem>) -> SidebarChannel {
        // The server keeps none of it for a voice channel.
        let kept = self.open.notifications().filter(|_| channel.kind == ChannelKind::Text);
        let (unread, has_news, mute) = kept.map_or((false, false, None), |kept| {
            let id = &channel.id;
            kept.ask(|state| (state.is_unread(id), state.has_news(id), state.channel_mute(id)))
        });
        if kept.is_some() {
            if let Some(first) = menu.first_mut() {
                first.apart = true;
            }
            menu.splice(0..0, notifications::menu(has_news, mute, "channel"));
        }
        let calls = self.open.calls().get().filter(|_| channel.kind == ChannelKind::Voice);
        let callers = calls.iter().flat_map(|roster| roster.in_channel(&channel.id));
        SidebarChannel {
            callers: callers.map(|caller| self.app.caller(&self.open, caller)).collect(),
            unread,
            muted: mute.is_some(),
            id: channel.id.clone(),
            icon: channel_icon(channel),
            title: channel_title(&self.open, channel),
            selected: selected == Some(&channel.id),
            menu,
        }
    }
}

fn nothing(may_create: bool) -> SidebarList {
    if !may_create {
        return SidebarList::Empty {
            text: "No channels here yet. Someone with permission to create channels has to make one before there is \
                   anywhere to talk."
                .into(),
            buttons: Vec::new(),
        };
    }
    SidebarList::Empty {
        text: "No channels here yet. Create the first one to give everybody somewhere to talk.".into(),
        buttons: vec![
            Button::outlined("text", "Create a text channel").icon(Icon::Channel),
            Button::outlined("voice", "Create a voice channel").icon(Icon::Speaker),
        ],
    }
}

fn direct_menu(channel: &Channel, may: &May) -> Vec<MenuItem> {
    let item = || {
        MenuItem::new("disappearing", Icon::Timer, "Disappearing messages…")
            .detail(channel.disappear_after.map(disappearing_label))
    };
    let may_set = may.has_disappearing && channel.can_set_disappearing();
    may_set.then(item).into_iter().collect()
}

/// `(is_after_another, is_before_another, has_categories)` say where it can go.
fn shared_menu(channel: &Channel, to: (bool, bool, bool), may: &May) -> Vec<MenuItem> {
    let can_rename = channel.can(permissions::RENAME_CHANNELS);
    let mut menu = direct_menu(channel, may);
    let mut add = |when: bool, item: MenuItem| menu.extend(when.then_some(item));
    add(can_rename, MenuItem::new("rename", Icon::Edit, "Rename channel"));
    add(
        may.has_layout && can_rename && channel.kind == ChannelKind::Text,
        MenuItem::new("topic", Icon::Topic, "Edit topic…"),
    );
    add(may.arrange && to.0, MenuItem::new("up", Icon::Up, "Move up"));
    add(may.arrange && to.1, MenuItem::new("down", Icon::Down, "Move down"));
    add(
        may.arrange && to.2,
        MenuItem::new("move", Icon::Folder, "Move to category…"),
    );
    add(
        channel.can(permissions::DELETE_CHANNELS),
        MenuItem::new("delete", Icon::Delete, "Delete channel").danger(),
    );
    menu
}
