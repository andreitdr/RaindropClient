//! Settings: this device's, the person's own, and each server's. Where the window has room, all of them are beside one
//! list of entries. Otherwise each of the three is a page.

pub(super) mod authenticator;
pub(super) mod cloud;
mod device;
mod identity;
pub(crate) mod layout;
mod lost_device;
mod pair_another;
mod recovery;
mod server;
mod text;
mod theme;
pub(super) mod username;
mod voice;

use std::sync::Arc;

use futures_util::future::{BoxFuture, FutureExt};
use raindrop_core::servers::ServerProfile;

use identity::Kept;
pub(super) use text::Prompt;

use crate::{
    app::App,
    observe::Changes,
    page::{Icon, Link, Nav, NavEntry, NavGroup, Page, Section},
    screen::{Act, Ui},
};

/// What was asked for.
#[derive(Clone, Debug, PartialEq, Eq)]
pub(crate) enum Place {
    Device,
    Identity,
    /// By id.
    Server(String),
}

/// What is shown beside the list of entries.
#[derive(Clone, Debug, PartialEq, Eq)]
enum Entry {
    Appearance,
    Layout,
    Chat,
    Voice,
    Identity,
    Server(String),
}

const SERVER: &str = "server ";

impl Entry {
    const DEVICE: [Self; 4] = [Self::Appearance, Self::Layout, Self::Chat, Self::Voice];

    fn id(&self) -> String {
        match self {
            Self::Appearance => "appearance".into(),
            Self::Layout => "layout".into(),
            Self::Chat => "chat".into(),
            Self::Voice => "voice".into(),
            Self::Identity => "identity".into(),
            Self::Server(id) => format!("{SERVER}{id}"),
        }
    }

    fn from_id(id: &str) -> Option<Self> {
        if let Some(server) = id.strip_prefix(SERVER) {
            return Some(Self::Server(server.into()));
        }
        let all = Self::DEVICE.into_iter().chain([Self::Identity]);
        all.into_iter().find(|entry| entry.id() == id)
    }

    fn title(&self) -> &'static str {
        match self {
            Self::Appearance => "Appearance",
            Self::Layout => "Layout",
            Self::Chat => "Chat",
            Self::Voice => "Voice & video",
            Self::Identity => "Identity & devices",
            Self::Server(_) => "",
        }
    }

    fn icon(&self) -> Icon {
        match self {
            Self::Appearance => Icon::Palette,
            Self::Layout => Icon::Layout,
            Self::Chat => Icon::Speech,
            Self::Voice => Icon::Headset,
            Self::Identity => Icon::Devices,
            Self::Server(_) => Icon::Server,
        }
    }
}

impl From<&Place> for Entry {
    fn from(place: &Place) -> Self {
        match place {
            Place::Device => Self::Appearance,
            Place::Identity => Self::Identity,
            Place::Server(id) => Self::Server(id.clone()),
        }
    }
}

pub(crate) fn open(app: &Arc<App>, place: Place) -> BoxFuture<'_, ()> {
    // Boxed, as settings open further settings where there is no room beside them.
    app.page(|ui| run(ui, place)).map(drop).boxed()
}

/// Returns when the server it is about is gone.
async fn run(mut ui: Ui, place: Place) {
    let app = ui.app();
    let mut entry = Entry::from(&place);
    // Asked for once, where they are shown.
    let mut devices = voice::Devices::None;
    loop {
        // Before anything is read, so that nothing falls between the two.
        let mut changes = Changes::of(&app);
        for open in app.open_servers() {
            changes = changes
                .and(open.devices())
                .and(open.roles().roles().watch())
                .and(open.all_roles().permissions().watch());
            if let Some(reports) = open.reports(true) {
                changes = changes.and(reports.pages().watch());
            }
        }
        let kept = identity::kept(&app).await;
        let page = if app.has_room_beside() {
            if let Entry::Server(id) = &entry
                && listed(&app, id).is_none()
            {
                entry = Entry::Appearance;
            }
            beside(&app, &entry, &kept, &devices)
        } else {
            match alone(&app, &place, &kept, &devices) {
                Some(page) => page,
                None => return,
            }
        };
        ui.show(page);
        let shows_devices = if app.has_room_beside() {
            entry == Entry::Voice
        } else {
            place == Place::Device
        };
        let listing = async {
            if devices.is_none() && shows_devices && voice::has_devices(&app) {
                app.core().calls.sound_devices().await
            } else {
                std::future::pending().await
            }
        };
        let act = tokio::select! {
            act = ui.act() => act,
            () = changes.any() => continue,
            found = listing => {
                devices = Some(found.unwrap_or_else(|error| {
                    log::warn!("the sound devices are not known: {error}");
                    Default::default()
                }));
                continue;
            }
        };
        if let Act::Pressed(id) = &act
            && let Some(pressed) = Entry::from_id(id)
        {
            if app.has_room_beside() {
                entry = pressed;
            } else {
                let place = match pressed {
                    Entry::Server(id) => Place::Server(id),
                    _ => Place::Identity,
                };
                open(&app, place).await;
            }
            continue;
        }
        device::act(&mut ui, &act).await;
        voice::act(&app, &act).await;
        identity::act(&mut ui, &act).boxed().await;
        let server = match (&entry, &place) {
            (Entry::Server(id), _) if app.has_room_beside() => listed(&app, id),
            (_, Place::Server(id)) => listed(&app, id),
            _ => None,
        };
        if let Some(server) = server {
            server::act(&mut ui, &server, &act).await;
        }
    }
}

fn listed(app: &App, id: &str) -> Option<ServerProfile> {
    app.core().shared.list.get(id)
}

/// One entry, beside the list of all of them.
fn beside(app: &App, chosen: &Entry, kept: &Kept, devices: &voice::Devices) -> Page {
    let entry = |entry: Entry, label: String| NavEntry {
        chosen: entry == *chosen,
        icon: entry.icon(),
        id: entry.id(),
        label,
    };
    let titled = |it: Entry| {
        let title = it.title().to_owned();
        entry(it, title)
    };
    let servers = app.core().shared.list.all();
    let groups = vec![
        NavGroup::new("This device", Entry::DEVICE.into_iter().map(titled)),
        NavGroup::new("You", [titled(Entry::Identity)]),
        NavGroup {
            nothing: Some("No servers connected yet.".into()),
            ..NavGroup::new(
                "Servers",
                servers
                    .iter()
                    .map(|server| entry(Entry::Server(server.id.clone()), server.name.clone())),
            )
        },
    ];
    let mut heading = chosen.title().to_owned();
    let sections = match chosen {
        Entry::Appearance => vec![device::themes(app)],
        Entry::Layout => vec![layout::section(app)],
        Entry::Chat => vec![device::chat(app)],
        Entry::Voice => [Some(voice::section(app, devices)), device::background(app)]
            .into_iter()
            .flatten()
            .collect(),
        Entry::Identity => identity::sections(app, kept),
        Entry::Server(id) => match listed(app, id) {
            Some(server) => {
                heading.clone_from(&server.name);
                server::sections(app, &server)
            }
            None => Vec::new(),
        },
    };
    Page {
        nav: Some(Nav { heading, groups }),
        ..Page::settings("Settings", sections)
    }
}

/// The page without a list beside it. `None` when it is about a server that is gone.
fn alone(app: &App, place: &Place, kept: &Kept, devices: &voice::Devices) -> Option<Page> {
    Some(match place {
        Place::Device => {
            let identity = Entry::Identity;
            let link = Link::to(&identity.id(), identity.icon(), identity.title()).detail(identity::summary(app, kept));
            let sections = [
                Some(device::themes(app).headed("Theme")),
                Some(layout::section(app).headed(Entry::Layout.title())),
                Some(device::chat(app).headed("Chat")),
                Some(voice::section(app, devices).headed(Entry::Voice.title())),
                device::background(app),
                Some(Section::of([link.into()]).headed("Identity & devices")),
                Some(device::servers(app).headed("Servers on this device")),
            ];
            Page::settings("Settings", sections.into_iter().flatten().collect())
        }
        Place::Identity => Page::settings(Entry::Identity.title(), identity::sections(app, kept)),
        Place::Server(id) => {
            let server = listed(app, id)?;
            Page::settings(&server.name, server::sections(app, &server))
        }
    })
}
