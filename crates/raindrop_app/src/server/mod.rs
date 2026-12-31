//! A server that is open: its channels, beside the one that is shown.

mod members;
mod sidebar;

pub use members::{MemberGroup, MemberList, MemberRow};
pub(crate) use sidebar::channel_icon;
pub use sidebar::{Badge, Person, Sidebar, SidebarChannel, SidebarList, SidebarSection};

use std::sync::Arc;

use futures_util::FutureExt;
use raindrop_core::{
    channels::{Channel, ChannelKind, SectionTitle},
    layout,
    servers::{OpenServer, followed::Reading, permissions},
};
use tokio::sync::watch;

use crate::{
    app::{App, next_id},
    chat::ChatView,
    observe::{Changes, Listener, Subscription},
    page::Button,
    screens::{channels as dialogs, member, mute, profile, settings, settings::Place},
    voice::{VoiceView, member as caller},
};

/// What is beside the channel list.
#[derive(Clone, Default, uniffi::Enum)]
pub enum MainPane {
    /// It is not known yet which channels there are.
    #[default]
    Waiting,
    Nothing {
        text: String,
        /// At the end of the head, for [`ServerView::press`].
        buttons: Vec<Button>,
    },
    Chat {
        chat: Arc<ChatView>,
    },
    Voice {
        voice: Arc<VoiceView>,
    },
}

/// Which of these it is, before it is opened.
#[derive(Clone, Debug, PartialEq, Eq)]
enum Target {
    Waiting,
    Nothing(&'static str),
    Chat(String),
    Voice(String),
}

#[derive(uniffi::Object)]
pub struct ServerView {
    id: u64,
    app: Arc<App>,
    open: Arc<OpenServer>,
    sidebar: watch::Sender<Sidebar>,
    main: watch::Sender<MainPane>,
    members: watch::Sender<MemberList>,
}

#[uniffi::export]
impl ServerView {
    /// Another for each time a server is opened.
    pub fn id(&self) -> u64 {
        self.id
    }

    pub fn sidebar(&self) -> Sidebar {
        self.sidebar.borrow().clone()
    }

    pub fn subscribe_sidebar(&self, listener: Arc<dyn Listener>) -> Arc<Subscription> {
        Subscription::start(self.app.runtime(), self.sidebar.subscribe(), listener)
    }

    pub fn main(&self) -> MainPane {
        self.main.borrow().clone()
    }

    pub fn subscribe_main(&self, listener: Arc<dyn Listener>) -> Arc<Subscription> {
        Subscription::start(self.app.runtime(), self.main.subscribe(), listener)
    }

    pub fn members(&self) -> MemberList {
        self.members.borrow().clone()
    }

    pub fn subscribe_members(&self, listener: Arc<dyn Listener>) -> Arc<Subscription> {
        Subscription::start(self.app.runtime(), self.members.subscribe(), listener)
    }

    /// Shows a member's card.
    pub fn open_member(self: Arc<Self>, id: String) {
        let view = self.clone();
        self.app
            .runtime()
            .spawn(async move { member::open(&view.app, &view.open, id).await });
    }

    /// Shows how the person hears and sees somebody who is in a call here.
    pub fn open_caller(self: Arc<Self>, id: String) {
        let view = self.clone();
        self.app
            .runtime()
            .spawn(async move { caller::open(&view.app, &view.open, id).await });
    }

    pub fn open_channel(&self, id: String) {
        self.app.choose_channel(self.server(), id);
    }

    /// One of the sidebar's buttons, of the member list's, or of the head's. "profile" is the person's own avatar.
    pub fn press(self: Arc<Self>, button: String) {
        let view = self.clone();
        self.app.runtime().spawn(async move {
            match button.as_str() {
                "text" => dialogs::create(&view, ChannelKind::Text).await,
                "voice" => dialogs::create(&view, ChannelKind::Voice).await,
                "category" => dialogs::create_category(&view).await,
                "settings" => settings::open(&view.app, Place::Server(view.server().to_owned())).await,
                "retry" => view.open.channels().list().read_again(),
                "roster" => view.open.roster().read_again(),
                "members" => view.app.turn_members(),
                "profile" => profile::open(&view.app, &view.open).await,
                _ => {}
            }
        });
    }

    /// An entry of a channel's or a section's menu.
    pub fn pick(self: Arc<Self>, about: String, item: String) {
        let view = self.clone();
        self.app.runtime().spawn(async move {
            let Some(list) = view.open.channels().list().get() else {
                return;
            };
            if let Some(channel) = list.get(&about) {
                view.act_on_channel(channel, &item).await;
            } else if let Some(category) = list.categories.iter().find(|category| category.id == about) {
                let channels = view.open.channels();
                match item.as_str() {
                    "rename" => dialogs::rename_category(&view, category).await,
                    "up" => drop(view.app.report(channels.move_category(&category.id, true).await)),
                    "down" => drop(view.app.report(channels.move_category(&category.id, false).await)),
                    "delete" => dialogs::delete_category(&view, category).await,
                    _ => {}
                }
            }
        });
    }

    /// Puts a channel into a section, in front of another or at the end.
    pub fn move_channel(self: Arc<Self>, id: String, section: String, before: Option<String>) {
        let view = self.clone();
        self.app.runtime().spawn(async move {
            view.place(&id, Some(&section), before.as_deref()).await;
        });
    }
}

impl ServerView {
    pub(crate) fn new(app: Arc<App>, open: Arc<OpenServer>) -> Arc<Self> {
        let view = Self {
            id: next_id(),
            app,
            open,
            sidebar: watch::Sender::default(),
            main: watch::Sender::default(),
            members: watch::Sender::default(),
        };
        view.draw_sidebar();
        Arc::new(view)
    }

    pub(crate) fn app(&self) -> &Arc<App> {
        &self.app
    }

    pub(crate) fn open(&self) -> &Arc<OpenServer> {
        &self.open
    }

    pub(crate) fn server(&self) -> &str {
        &self.open.session.server.id
    }

    /// Goes on for as long as the server is the one that is shown.
    pub(crate) async fn run(&self) {
        tokio::join!(self.keep_sidebar(), self.keep_main(), self.keep_members());
    }

    async fn keep_members(&self) {
        loop {
            let mut changes = Changes::new().and(self.open.roster().watch());
            if let Some(profiles) = self.open.profiles() {
                changes = changes.and(profiles.watch());
            }
            self.draw_members();
            changes.any().await;
        }
    }

    async fn keep_sidebar(&self) {
        loop {
            let mut changes = Changes::new()
                .and(self.app.core().shared.list.watch())
                .and(self.app.chosen_channels())
                .and(self.open.channels().list().watch())
                .and(self.open.roles().roles().watch())
                .and(self.open.names().watch())
                .and(self.open.username())
                .and(self.open.calls().watch())
                // How the person has each member in calls.
                .and(self.app.core().shared.preferences.watch());
            if let Some(kept) = self.open.notifications() {
                changes = changes.and(kept.state());
            }
            if let Some(profiles) = self.open.profiles() {
                changes = changes.and(profiles.watch());
            }
            if let Some(reports) = self.open.reports(true) {
                changes = changes.and(reports.pages().watch());
            }
            self.draw_sidebar();
            changes.any().await;
        }
    }

    async fn keep_main(&self) {
        let (mut channels, mut chosen) = (self.open.channels().list().watch(), self.app.chosen_channels());
        loop {
            let target = self.target();
            let another = async {
                while self.target() == target {
                    let changed = tokio::select! { done = channels.changed() => done, done = chosen.changed() => done };
                    if changed.is_err() {
                        // The session is over, and so is this in a moment.
                        return std::future::pending().await;
                    }
                }
            };
            let showing = async {
                let pane = match &target {
                    Target::Waiting => MainPane::Waiting,
                    Target::Nothing(text) => return self.show_nothing(text).await,
                    Target::Voice(channel) => {
                        let voice = VoiceView::new(self.app.clone(), self.open.clone(), channel);
                        self.main.send_replace(MainPane::Voice { voice: voice.clone() });
                        return voice.run().boxed().await;
                    }
                    Target::Chat(channel) => {
                        let chat = ChatView::new(self.app.clone(), self.open.clone(), channel);
                        self.main.send_replace(MainPane::Chat { chat: chat.clone() });
                        return chat.run().boxed().await;
                    }
                };
                self.main.send_replace(pane);
                std::future::pending().await
            };
            tokio::select! {
                () = another => {}
                () = showing => {}
            }
        }
    }

    /// There is no conversation, but the head is there.
    async fn show_nothing(&self, text: &str) {
        let mut arrangement = self.app.arrangement();
        loop {
            arrangement.borrow_and_update();
            let is_there = |id: &&String| id.as_str() == layout::buttons::MEMBERS;
            let button = self
                .app
                .top_bar()
                .iter()
                .find(is_there)
                .and_then(|_| self.app.members_button());
            self.main.send_replace(MainPane::Nothing {
                text: text.into(),
                buttons: button.into_iter().collect(),
            });
            if arrangement.changed().await.is_err() {
                return;
            }
        }
    }

    fn target(&self) -> Target {
        let channels = self.open.channels().list().watch();
        let channels = channels.borrow();
        let Reading::Ready(list) = &*channels else {
            return Target::Waiting;
        };
        let chosen = self.app.chosen_channel(self.server());
        match list.to_open(chosen.as_deref()) {
            Some(channel) if channel.kind == ChannelKind::Text => Target::Chat(channel.id.clone()),
            Some(channel) if channel.kind == ChannelKind::Voice => Target::Voice(channel.id.clone()),
            Some(_) => Target::Nothing("This version of Raindrop cannot open this kind of channel."),
            None if list.channels.is_empty() => Target::Nothing("There are no channels on this server yet."),
            None => Target::Nothing("There are no channels on this server yet. Your direct messages are in the list."),
        }
    }

    async fn act_on_channel(&self, channel: &Channel, item: &str) {
        match item {
            "rename" => dialogs::rename(self, channel).await,
            "topic" => dialogs::edit_topic(self, channel).await,
            "disappearing" => dialogs::set_disappearing(&self.app, &self.open, channel).await,
            "up" => self.step(&channel.id, true).await,
            "down" => self.step(&channel.id, false).await,
            "move" => dialogs::choose_category(self, channel).await,
            "delete" => dialogs::delete(self, channel).await,
            item => {
                let name = channel_label(&self.open, channel);
                mute::act(&self.app, &self.open, Some(&channel.id), &name, item).await;
            }
        }
    }

    /// Moves a channel past its neighbour.
    async fn step(&self, id: &str, up: bool) {
        let Some(list) = self.open.channels().list().get() else {
            return;
        };
        let sections = list.sections(&[]);
        let place = sections.iter().find_map(|section| {
            let at = section.channels.iter().position(|channel| channel.id == id)?;
            Some((section, at))
        });
        let Some((section, at)) = place else {
            return;
        };
        let before = if up { at.checked_sub(1) } else { Some(at + 2) };
        let before = before
            .and_then(|at| section.channels.get(at))
            .map(|channel| channel.id.clone());
        let section = sidebar::section_id(section.title);
        self.place(id, Some(&section), before.as_deref()).await;
    }

    /// `section` is a category's id, or anything else for none.
    pub(crate) async fn place(&self, id: &str, section: Option<&str>, before: Option<&str>) {
        let channels = self.open.channels();
        let list = channels.list().get().unwrap_or_default();
        let category = section.filter(|section| list.categories.iter().any(|category| category.id == *section));
        self.app.report(channels.move_channel(id, category, before).await);
    }

    fn may_create(&self) -> bool {
        self.open.roles().can(permissions::CREATE_CHANNELS)
    }
}

/// What a channel is called: a direct one after the member it is with.
pub(crate) fn channel_title(open: &OpenServer, channel: &Channel) -> String {
    if !channel.is_direct() {
        return channel.name.clone();
    }
    match channel.other_than(&open.session.user.user_id) {
        Some(other) => open.names().show(other),
        None => "Direct message".into(),
    }
}

/// Like that, as it is written in a sentence.
pub(crate) fn channel_label(open: &OpenServer, channel: &Channel) -> String {
    let mark = if channel.is_direct() { '@' } else { '#' };
    format!("{mark}{}", channel_title(open, channel))
}

fn section_kind(title: SectionTitle<'_>) -> Option<ChannelKind> {
    match title {
        SectionTitle::Kind(kind) => Some(kind),
        SectionTitle::Category(_) => None,
    }
}
