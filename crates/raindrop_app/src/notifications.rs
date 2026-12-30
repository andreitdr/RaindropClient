//! Tells the person about messages that arrive while they look elsewhere, and has phones pushed to while the app does
//! not run.

use std::{collections::HashMap, sync::Arc, time::Duration};

use raindrop_core::{
    notifications::{self as core, News, Notifications},
    servers::{Connection, OpenServer, Server},
};
use raindrop_proto::v1::ChannelMessage;
use tokio::{
    sync::{broadcast::error::RecvError, watch},
    task::AbortHandle,
    time::timeout,
};

use crate::{
    app::{App, Stage},
    page::MenuItem,
    platform::{Notification, PushKey, PushService},
};

/// How long a notification waits to find out whom it is from, and whether it is a mention.
const PATIENCE: Duration = Duration::from_secs(2);

#[uniffi::export(name = "Client")]
impl App {
    /// The person opened a notification, or a push. Without a `message`, the channel opens at its newest.
    pub fn open_notification(self: Arc<Self>, server: String, channel: String, message: Option<String>) {
        let app = self.clone();
        self.runtime().spawn(async move {
            // The app may have been started by it, and may have to be unlocked first.
            let _ = app
                .watch_window()
                .wait_for(|window| matches!(window.stage, Stage::Home))
                .await;
            if app.core().shared.list.get(&server).is_none() {
                return;
            }
            app.close_pages();
            app.select(server.clone()).await;
            match message {
                Some(message) => app.go_to(&server, &channel, message),
                None => app.choose_channel(&server, channel),
            }
        });
    }

    /// The system gave the app another address for pushes.
    pub fn push_token_changed(&self) {
        self.push_tokens().send_modify(|times| *times += 1);
    }
}

/// Follows every server, whichever is shown, for as long as the app runs.
pub(crate) async fn run(app: Arc<App>) {
    let mut servers = app.core().servers();
    let mut followed = HashMap::<String, Following>::new();
    loop {
        let now = servers.borrow_and_update().clone();
        followed.retain(|id, _| {
            let is_here = now.contains_key(id);
            if !is_here {
                let platform = app.platform();
                platform.clear_notifications(id.clone(), None);
                platform.keep_push_key(id.clone(), None);
            }
            is_here
        });
        for (id, server) in now {
            followed.entry(id).or_insert_with(|| {
                let following = app.runtime().spawn(follow(app.clone(), server));
                Following(following.abort_handle())
            });
        }
        if servers.changed().await.is_err() {
            return;
        }
    }
}

struct Following(AbortHandle);

impl Drop for Following {
    fn drop(&mut self) {
        self.0.abort();
    }
}

async fn follow(app: Arc<App>, server: Arc<Server>) {
    let mut standing = server.standing();
    loop {
        let open = match &standing.borrow_and_update().connection {
            Connection::Open(open) => Some(open.clone()),
            _ => None,
        };
        let is_over = |now: &Connection| match (&open, now) {
            (Some(open), Connection::Open(now)) => !Arc::ptr_eq(open, now),
            (None, Connection::Open(_)) | (Some(_), _) => true,
            (None, _) => false,
        };
        let announcing = async {
            if let Some((open, kept)) = open.as_ref().and_then(|open| Some((open, open.notifications()?))) {
                tokio::join!(announce(&app, open, kept), register(&app, open));
            }
            std::future::pending::<()>().await
        };
        tokio::select! {
            () = announcing => {}
            another = standing.wait_for(|now| is_over(&now.connection)) => if another.is_err() { return },
        }
    }
}

async fn announce(app: &Arc<App>, open: &Arc<OpenServer>, kept: &Notifications) {
    let server = &open.session.server.id;
    let mut news = kept.news();
    app.ask_to_notify().await;
    loop {
        match news.recv().await {
            Ok(News::Arrived(message)) => {
                if !app.is_reading(server, &message.channel_id) {
                    // Each by itself, as one may have to wait for a name.
                    app.runtime().spawn(show(app.clone(), open.clone(), message));
                }
            }
            Ok(News::Read(channel)) => app.platform().clear_notifications(server.clone(), Some(channel)),
            Ok(News::AllRead) => app.platform().clear_notifications(server.clone(), None),
            Err(RecvError::Lagged(_)) => {}
            Err(RecvError::Closed) => return,
        }
    }
}

async fn show(app: Arc<App>, open: Arc<OpenServer>, message: Arc<ChannelMessage>) {
    let is_locked = || !app.core().lock.is_unlocked();
    let (title, text) = if is_locked() {
        // The app shows nothing of what it holds then, and least of all outside.
        concealed()
    } else {
        let words = words(&app, &open, &message).await;
        if is_locked() { concealed() } else { words }
    };
    app.platform().show_notification(Notification {
        server: open.session.server.id.clone(),
        channel: message.channel_id.clone(),
        message: message.message_id.clone(),
        title,
        text,
    });
}

fn concealed() -> (String, String) {
    ("Raindrop".into(), "New message".into())
}

/// Who wrote, and where.
async fn words(app: &App, open: &OpenServer, message: &ChannelMessage) -> (String, String) {
    use raindrop_core::members::Name;
    let author = async {
        let mut names = open.names().watch();
        while open.names().get(&message.author_id) == Name::Asked && names.changed().await.is_ok() {}
    };
    let channel = async {
        let mut channels = open.channels().list().watch();
        let known = channels.wait_for(|list| list.ready().is_some_and(|list| list.get(&message.channel_id).is_some()));
        let _ = known.await;
    };
    // A notification that names nobody is still better than none.
    let known = timeout(PATIENCE, async { tokio::join!(author, channel) });
    let (_, mentions) = tokio::join!(known, timeout(PATIENCE, open.mentions_me(message)));
    let author = open.names().show(&message.author_id);
    let list = open.channels().list().get().unwrap_or_default();
    let server = app.core().shared.list.get(&open.session.server.id);
    let server = server.map(|server| server.name).unwrap_or_default();
    let text = match list.get(&message.channel_id) {
        Some(channel) if channel.is_direct() => format!("Direct message · {server}"),
        channel => {
            let name = channel.map_or("channel", |channel| &channel.name);
            match mentions {
                Ok(true) => format!("Mentioned you in #{name} · {server}"),
                _ => format!("#{name} · {server}"),
            }
        }
    };
    (author, text)
}

/// Has the server push to this phone, now and whenever its address for pushes changes.
async fn register(app: &Arc<App>, open: &Arc<OpenServer>) {
    let server = &open.session.server;
    let mut tokens = app.push_tokens().subscribe();
    loop {
        tokens.borrow_and_update();
        if let Some(token) = app.platform().push_token().await {
            let token = core::PushToken {
                service: match token.service {
                    PushService::Apple => core::PushService::Apple,
                    PushService::Google => core::PushService::Google,
                },
                token: token.token,
                app: token.app,
            };
            let keep = |key: &[u8]| {
                let key = PushKey {
                    key: key.to_vec(),
                    server_name: server.name.clone(),
                };
                app.platform().keep_push_key(server.id.clone(), Some(key));
            };
            match app.core().shared.pushes.register(&open.session, &token, keep).await {
                Ok(true) => log::info!("notifications: {} pushes to this device", server.host),
                Ok(false) => log::info!("notifications: {} does not push", server.host),
                // It is only what comes on top of what the app says while it runs. The next start tries again.
                Err(error) => log::warn!("notifications: no pushes from {}: {error}", server.host),
            }
        }
        if tokens.changed().await.is_err() {
            return;
        }
    }
}

/// What the person is reading, for as long as this is held.
pub(crate) struct ReadingNow<'a> {
    app: &'a App,
    place: (String, String),
}

impl Drop for ReadingNow<'_> {
    fn drop(&mut self) {
        self.app.reading().send_if_modified(|reading| {
            let is_this = reading.as_ref() == Some(&self.place);
            if is_this {
                *reading = None;
            }
            is_this
        });
    }
}

impl App {
    pub(crate) fn read(&self, server: &str, channel: &str) -> ReadingNow<'_> {
        let place = (server.to_owned(), channel.to_owned());
        self.reading().send_replace(Some(place.clone()));
        ReadingNow { app: self, place }
    }

    fn is_reading(&self, server: &str, channel: &str) -> bool {
        let reading = self.reading().borrow();
        matches!(&*reading, Some((there, here)) if there == server && here == channel)
    }

    async fn ask_to_notify(&self) {
        self.may_notify()
            .get_or_init(|| async { self.platform().allow_notifications().await })
            .await;
    }
}

/// What a menu offers about unread messages and mutes. `mute` is the one that is on.
pub(crate) fn menu(is_unread: bool, mute: Option<core::Mute>, what: &str) -> [MenuItem; 2] {
    use crate::{page::Icon, wording::until};
    let read = MenuItem::new("read", Icon::MarkRead, "Mark as read").enabled(is_unread);
    let mute = match mute {
        None => MenuItem::new("mute", Icon::Mute, format!("Mute {what}…")),
        Some(mute) => {
            let label = match mute.until_ms {
                Some(at) => format!("Unmute {what} (muted until {})", until(at)),
                None => format!("Unmute {what}"),
            };
            MenuItem::new("unmute", Icon::Unmute, label)
        }
    };
    [read, mute]
}

/// Whether the app is in front, counted from its start.
pub(crate) type Front = watch::Receiver<bool>;
