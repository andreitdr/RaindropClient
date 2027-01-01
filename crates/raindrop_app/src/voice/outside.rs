//! What is shown outside the window: in a menu bar, a tray, at a notch, on a lock screen or in a notification.

use std::{sync::Arc, time::UNIX_EPOCH};

use raindrop_core::voice::{Call, Status};
use raindrop_media_api::Encryption;

use super::tools::set;
use crate::{
    app::App,
    observe::{Changes, Listener, Subscription},
};

#[derive(Clone, Debug, Default, PartialEq, uniffi::Record)]
pub struct Outside {
    /// From when the call is there until it is over, also while it is being put back.
    pub call: Option<Glance>,
    /// Computers: closing the window only hides it.
    pub keeps_running: bool,
    /// Otherwise there is no way to the settings.
    pub is_unlocked: bool,
}

/// A call, for whoever has no more than a glance at it.
#[derive(Clone, Debug, PartialEq, uniffi::Record)]
pub struct Glance {
    /// Its channel, unless the app is locked.
    pub title: String,
    /// The server's name, or nothing.
    pub place: String,
    /// When it began, in milliseconds since 1970. A clock counts from there by itself.
    pub since_ms: Option<i64>,
    /// Whether the others hear the person.
    pub is_heard: bool,
    pub is_deafened: bool,
    pub is_reconnecting: bool,
    pub people: u32,
    pub is_sharing: bool,
    pub has_camera: bool,
    pub is_encrypted: bool,
    /// The app is locked, so that nobody is named.
    pub is_concealed: bool,
    /// Whether the person wants it where everybody sees it: as a Live Activity, or in the status bar.
    pub is_prominent: bool,
}

#[uniffi::export(name = "Client")]
impl App {
    pub fn outside(&self) -> Outside {
        self.outside.borrow().clone()
    }

    pub fn subscribe_outside(&self, listener: Arc<dyn Listener>) -> Arc<Subscription> {
        Subscription::start(self.runtime(), self.outside.subscribe(), listener)
    }

    /// Shows the channel that the call is in.
    pub fn open_call(self: Arc<Self>) {
        let app = self.clone();
        self.runtime().spawn(async move {
            let place = app
                .core()
                .calls
                .watch()
                .borrow()
                .as_ref()
                .map(|call| call.place.clone());
            let Some(place) = place.filter(|_| app.core().lock.is_unlocked()) else {
                return;
            };
            app.close_pages();
            app.select(place.server.clone()).await;
            app.choose_channel(&place.server, place.channel);
        });
    }
}

impl App {
    fn glance(&self, call: &Call) -> Glance {
        let (core, is_locked) = (self.core(), !self.core().lock.is_unlocked());
        let settings = core.shared.voice.get();
        let open = core.server(&call.place.server).and_then(|server| server.open());
        let channels = open.as_ref().and_then(|open| open.channels().list().get());
        let channel = channels.and_then(|list| list.get(&call.place.channel).map(|channel| channel.name.clone()));
        let server = core.shared.list.get(&call.place.server).map(|server| server.name);
        let roster = open.and_then(|open| open.calls().get());
        let people = roster.map_or(0, |roster| roster.in_channel(&call.place.channel).count());
        let since = call.connected_at.and_then(|at| at.duration_since(UNIX_EPOCH).ok());
        Glance {
            title: match channel.filter(|_| !is_locked) {
                Some(channel) => format!("In {channel}"),
                None => "In a voice call".into(),
            },
            place: server.filter(|_| !is_locked).unwrap_or_default(),
            since_ms: since.and_then(|since| since.as_millis().try_into().ok()),
            is_heard: settings.speaks() && !call.is_server_muted && !call.is_suppressed && !call.has_no_microphone,
            is_deafened: settings.is_deafened,
            is_reconnecting: call.status == Status::Reconnecting,
            people: people.try_into().unwrap_or(u32::MAX),
            is_sharing: call.share.is_on,
            has_camera: call.camera.is_on,
            is_encrypted: call.encryption != Encryption::None,
            is_concealed: is_locked,
            is_prominent: core.shared.settings.background().show_call_outside_app,
        }
    }
}

/// Goes on for as long as the app does.
pub(super) async fn run(app: &Arc<App>) {
    let core = app.core();
    loop {
        let mut changes = Changes::new()
            .and(core.calls.watch())
            .and(core.shared.preferences.watch())
            .and(core.shared.list.watch())
            .and(core.servers())
            .and(core.lock.watch());
        let call = core.calls.watch().borrow().clone();
        if let Some(open) = (call.as_ref()).and_then(|call| core.server(&call.place.server)?.open()) {
            changes = changes.and(open.calls().watch()).and(open.channels().list().watch());
        }
        // One that is still being joined may come to nothing.
        let call = call.filter(|call| call.status != Status::Joining);
        let now = Outside {
            call: call.map(|call| app.glance(&call)),
            keeps_running: core.shared.settings.background().keep_running_when_closed,
            is_unlocked: app.core().lock.is_unlocked(),
        };
        set(&app.outside, now);
        changes.any().await;
    }
}
