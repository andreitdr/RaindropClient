//! The main view: the rail of servers, and the one that is open.

use std::sync::Arc;

use futures_util::FutureExt;
use raindrop_core::{
    layout::{self, Arrangement, panes},
    notifications::Mute,
    servers::{Connection, Server, ServerProfile, device::DeviceState},
};
use tokio::sync::watch;
use unicode_segmentation::UnicodeSegmentation;

use crate::{
    app::{App, Layer},
    notifications,
    observe::{Changes, Listener, Subscription},
    page::{Icon, MenuItem},
    screen::Screen,
    screens::{
        connect, mute, questions, remove, set_up_again,
        settings::{self, Place},
        signed_out,
    },
    server::ServerView,
    voice,
};

#[derive(Clone, Default, uniffi::Record)]
pub struct Home {
    pub rail: Vec<RailServer>,
    pub content: Content,
    pub layout: HomeLayout,
}

/// Which panes there are, from left to right.
#[derive(Clone, Debug, Default, PartialEq, uniffi::Record)]
pub struct HomeLayout {
    /// Only the conversation is there: the servers and channels are pulled out from the left, and the members from the
    /// right.
    pub is_narrow: bool,
    pub panes: Vec<HomePane>,
    /// Narrow: whether the members are pulled out.
    pub has_members_out: bool,
    /// Narrow: whether there is a member list to pull out.
    pub can_have_members_out: bool,
}

#[derive(Clone, Debug, PartialEq, uniffi::Record)]
pub struct HomePane {
    pub kind: PaneKind,
    /// `None` for the one that takes what the others leave.
    pub width: Option<f32>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum PaneKind {
    Servers,
    Channels,
    /// The conversation.
    Content,
    Members,
}

impl PaneKind {
    /// `None` for one that this version does not know.
    pub(crate) fn of(id: &str) -> Option<Self> {
        Some(match id {
            panes::SERVERS => Self::Servers,
            panes::CHANNELS => Self::Channels,
            panes::CONTENT => Self::Content,
            panes::MEMBERS => Self::Members,
            _ => return None,
        })
    }
}

impl HomeLayout {
    pub(crate) fn new(arrangement: &Arrangement, members_wanted: bool) -> Self {
        let pane = |pane: &layout::Pane| {
            Some(HomePane {
                kind: PaneKind::of(&pane.id)?,
                width: pane.width.map(|width| width as f32),
            })
        };
        let is_narrow = arrangement.narrow;
        Self {
            is_narrow,
            panes: arrangement.panes.iter().filter_map(pane).collect(),
            has_members_out: is_narrow && arrangement.members_folded && members_wanted,
            can_have_members_out: is_narrow && arrangement.members_folded,
        }
    }
}

#[derive(Clone, Debug, PartialEq, uniffi::Record)]
pub struct RailServer {
    pub id: String,
    pub name: String,
    /// Its first letter, which is all the rail shows.
    pub initial: String,
    pub selected: bool,
    /// Something was written there that the person has not read.
    pub unread: bool,
    pub muted: bool,
    /// What a right click or a long press offers.
    pub menu: Vec<MenuItem>,
}

/// What takes the place of the conversation.
#[derive(Clone, Default, uniffi::Enum)]
#[uniffi(name = "HomeContent")]
pub enum Content {
    /// The server's session is being opened.
    #[default]
    Waiting,
    /// This device is not signed in to the server, or cannot reach it. There are no channels to show then.
    Pane {
        screen: Arc<Screen>,
    },
    Server {
        view: Arc<ServerView>,
    },
}

#[uniffi::export(name = "Client")]
impl App {
    pub fn home(&self) -> Home {
        self.home_state().borrow().clone()
    }

    pub fn subscribe_home(&self, listener: Arc<dyn Listener>) -> Arc<Subscription> {
        Subscription::start(self.runtime(), self.home_state().subscribe(), listener)
    }

    pub fn select_server(self: Arc<Self>, id: String) {
        let app = self.clone();
        self.runtime().spawn(async move { app.select(id).await });
    }

    /// The settings of this device and the person's own.
    pub fn open_settings(self: Arc<Self>) {
        let app = self.clone();
        self.runtime()
            .spawn(async move { settings::open(&app, Place::Device).await });
    }

    pub fn pick_from_server_menu(self: Arc<Self>, server: String, item: String) {
        let app = self.clone();
        self.runtime().spawn(async move {
            let Some(server) = app.core().shared.list.get(&server) else {
                return;
            };
            match item.as_str() {
                "settings" => settings::open(&app, Place::Server(server.id)).await,
                "leave" => remove::leave(&app, server).await,
                "remove" => remove::remove(&app, server).await,
                item => {
                    if let Some(open) = app.core().server(&server.id).and_then(|server| server.open()) {
                        mute::act(&app, &open, None, &server.name, item).await;
                    }
                }
            }
        });
    }

    pub fn add_server(self: Arc<Self>) {
        let app = self.clone();
        self.runtime().spawn(async move {
            if let Some(id) = app.page(connect::run).await {
                app.select(id).await;
            }
        });
    }
}

impl App {
    /// What a server can be left or removed with, wherever it is listed.
    pub(crate) fn ways_out(&self) -> [MenuItem; 2] {
        [
            MenuItem::new("leave", Icon::Leave, "Leave server").danger(),
            MenuItem::new("remove", Icon::Remove, "Remove server…"),
        ]
    }

    pub(crate) async fn select(self: &Arc<Self>, id: String) {
        let shown = self.blocking(move |app| app.core().show(&id)).await;
        if let Err(error) = shown {
            log::error!("servers: could not note which one is open: {error}");
        }
    }

    /// `kept` is whether something is unread and the mute, on a server that keeps them.
    fn server_menu(&self, kept: Option<(bool, Option<Mute>)>) -> Vec<MenuItem> {
        let mut menu = Vec::new();
        if let Some((is_unread, mute)) = kept {
            menu.extend(notifications::menu(is_unread, mute, "server"));
        }
        let settings = MenuItem::new("settings", Icon::Settings, "Server settings");
        let mut ways_out = self.ways_out();
        ways_out[0].apart = true;
        menu.push(if menu.is_empty() { settings } else { settings.apart() });
        menu.extend(ways_out);
        menu
    }

    /// The server the person last opened, or else the first.
    fn selected(&self) -> Option<ServerProfile> {
        let list = &self.core().shared.list;
        list.last_open().and_then(|id| list.get(&id))
    }

    fn show_rail(&self) {
        let selected = self.selected().map(|server| server.id);
        let servers = self.core().shared.list.all().into_iter();
        let rail: Vec<_> = servers
            .map(|server| {
                let open = self.core().server(&server.id).and_then(|running| running.open());
                let kept = open.as_ref().and_then(|open| open.notifications());
                let mute = kept.and_then(|kept| kept.ask(|state| state.server_mute()));
                let unread = kept.is_some_and(|kept| kept.ask(|state| state.has_unread()));
                let selected = selected.as_ref() == Some(&server.id);
                RailServer {
                    initial: initial(&server.name),
                    selected,
                    // The one that is open shows it in its channels.
                    unread: unread && !selected,
                    muted: mute.is_some(),
                    menu: self.server_menu(kept.map(|_| (unread, mute))),
                    id: server.id,
                    name: server.name,
                }
            })
            .collect();
        self.home_state().send_if_modified(|home| {
            let changed = home.rail != rail;
            home.rail = rail;
            changed
        });
    }
}

/// What stands for a name where there is room for one letter.
pub(crate) fn initial(name: &str) -> String {
    name.trim()
        .graphemes(true)
        .next()
        .map_or_else(|| "?".into(), str::to_uppercase)
}

/// Goes on for as long as the app does.
pub(crate) async fn run(app: Arc<App>) {
    tokio::join!(
        show(app.clone()),
        keep_marks(app.clone()),
        questions::run(app.clone()).boxed(),
        notifications::run(app.clone()),
        voice::run(app),
    );
}

/// Keeps what the rail says of unread messages.
async fn keep_marks(app: Arc<App>) {
    loop {
        let mut changes = Changes::new().and(app.core().servers());
        for server in app.core().servers().borrow().values() {
            changes = changes.and(server.standing());
            if let Some(open) = server.open()
                && let Some(kept) = open.notifications()
            {
                changes = changes.and(kept.state());
            }
        }
        app.show_rail();
        changes.any().await;
    }
}

async fn show(app: Arc<App>) {
    let shared = &app.core().shared;
    let (mut list, mut chosen) = (shared.list.watch(), shared.preferences.watch());
    loop {
        list.borrow_and_update();
        chosen.borrow_and_update();
        app.show_rail();
        // Until another server is the one to show.
        let selected = app.selected().map(|server| server.id);
        let another = async {
            while app.selected().map(|server| server.id) == selected {
                let changed = tokio::select! { done = list.changed() => done, done = chosen.changed() => done };
                if changed.is_err() {
                    return std::future::pending().await;
                }
                app.show_rail();
            }
        };
        match &selected {
            Some(id) => tokio::select! {
                () = another => {}
                () = follow(&app, id) => {}
            },
            // With no server there is nothing else to show. One may also come from another of the person's devices.
            None => tokio::select! {
                () = another => {}
                Some(id) = app.show(Layer::Cover, connect::run) => app.select(id).await,
            },
        }
    }
}

/// Shows how things stand with one server.
async fn follow(app: &Arc<App>, id: &str) {
    app.show_content(Content::Waiting);
    app.go_home();
    let mut servers = app.core().servers();
    let Some(server) = servers
        .wait_for(|servers| servers.contains_key(id))
        .await
        .ok()
        .and_then(|now| now.get(id).cloned())
    else {
        return;
    };
    server.show();
    // One that came from another device was never asked about here.
    let host = app
        .core()
        .shared
        .list
        .get(id)
        .map(|server| server.host)
        .unwrap_or_default();
    let allowing = async {
        if app.platform().allow_reaching(host).await {
            server.try_again();
        }
        std::future::pending().await
    };
    tokio::select! {
        () = allowing => {}
        () = follow_standing(app, &server) => {}
    }
}

async fn follow_standing(app: &Arc<App>, server: &Arc<Server>) {
    loop {
        let mut standing = server.standing();
        let now = standing.borrow_and_update().connection.clone();
        match now {
            Connection::New => app.show_content(Content::Waiting),
            Connection::Open(open) => {
                let mut device = open.device();
                let was_replaced = |device: &Option<DeviceState>| matches!(device, Some(DeviceState::Replaced { .. }));
                let is_replaced = was_replaced(&device.borrow_and_update());
                let pane = async {
                    if is_replaced {
                        let pane = |ui| set_up_again::run(ui, server.clone());
                        app.show(Layer::Pane, pane).await;
                    } else {
                        let view = ServerView::new(app.clone(), open.clone());
                        app.show_content(Content::Server { view: view.clone() });
                        view.run().boxed().await;
                    }
                    std::future::pending().await
                };
                tokio::select! {
                    () = pane => {}
                    // Whatever else is said of the device, what is on the screen stays. This ends with its session.
                    Ok(_) = device.wait_for(|device| was_replaced(device) != is_replaced) => {}
                    changed = standing.changed() => if changed.is_err() { return },
                }
                continue;
            }
            Connection::Failed(_) | Connection::SignedOut(_) => {
                app.show(Layer::Pane, |ui| signed_out::run(ui, server.clone()).boxed())
                    .await;
                // It also ends when the server is taken off this device, and how it stands does not change by that.
                if app.core().shared.list.get(server.id()).is_none() {
                    return;
                }
                continue;
            }
        }
        if standing.changed().await.is_err() {
            return;
        }
    }
}

impl App {
    pub(crate) fn show_content(&self, content: Content) {
        self.home_state().send_if_modified(|home| {
            let same = matches!((&home.content, &content), (Content::Waiting, Content::Waiting));
            home.content = content;
            !same
        });
    }

    fn home_state(&self) -> &watch::Sender<Home> {
        &self.home
    }
}
