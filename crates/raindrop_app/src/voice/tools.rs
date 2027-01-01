//! What surrounds the conversation: the bar of a call that goes on, and the toolbars, whose buttons the person's layout
//! names.

use std::sync::Arc;

use raindrop_core::{
    layout::{buttons, slots},
    voice::{Call, Place, Status, settings::VoiceSettings},
};
use raindrop_media_api::Encryption;

use super::{camera, outside, share};
use crate::{
    app::App,
    chat::{pins, search},
    home::Content,
    observe::{Changes, Listener, Subscription},
    page::Icon,
    platform::System,
    screens::settings::{self, Place as SettingsPlace},
    server::ServerView,
    voice::Speaking,
};

#[derive(Clone, Debug, Default, PartialEq, uniffi::Record)]
pub struct Bars {
    /// `None` without a call.
    pub call: Option<CallBar>,
    /// In the call's bar in a narrow window, before the button that hangs up.
    pub narrow: Vec<Tool>,
    /// At the foot of the rail.
    pub rail: Vec<Tool>,
    /// Beside the person's name.
    pub person: Vec<Tool>,
    /// At the end of the conversation's head.
    pub head: Vec<Tool>,
}

/// The call that this device is in, whichever server it is on.
#[derive(Clone, Debug, PartialEq, uniffi::Record)]
pub struct CallBar {
    pub label: String,
    pub tone: CallTone,
    /// The channel and the server.
    pub place: String,
    pub lock: Icon,
    pub lock_tone: CallTone,
    /// What the lock means.
    pub lock_label: String,
    pub hang_up: Tool,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum CallTone {
    /// The colour of whoever is there.
    Good,
    /// Wants a moment.
    Waiting,
    Muted,
}

/// A button without words, for [`App::press_tool`].
#[derive(Clone, Debug, PartialEq, uniffi::Record)]
pub struct Tool {
    pub id: String,
    pub icon: Icon,
    /// What it does, or why it does nothing now.
    pub label: String,
    pub enabled: bool,
    /// Something is off that is usually on.
    pub is_wrong: bool,
    /// Something is under way, and shown in its place.
    pub is_busy: bool,
}

/// Hangs up.
pub(crate) const LEAVE: &str = "leave";

impl Tool {
    fn new(id: &str, icon: Icon, label: &str) -> Self {
        Self {
            id: id.into(),
            icon,
            label: label.into(),
            enabled: true,
            is_wrong: false,
            is_busy: false,
        }
    }

    /// Does nothing, and says why.
    fn blocked(mut self, why: Option<&str>) -> Self {
        if let Some(why) = why {
            self.label = why.into();
            self.enabled = false;
        }
        self
    }

    fn wrong(mut self, is_wrong: bool) -> Self {
        self.is_wrong = is_wrong;
        self
    }

    fn busy(mut self, is_busy: bool) -> Self {
        self.is_busy = is_busy;
        self.enabled &= !is_busy;
        self
    }
}

#[uniffi::export(name = "Client")]
impl App {
    pub fn bars(&self) -> Bars {
        self.bars.borrow().clone()
    }

    pub fn subscribe_bars(&self, listener: Arc<dyn Listener>) -> Arc<Subscription> {
        Subscription::start(self.runtime(), self.bars.subscribe(), listener)
    }

    pub fn speaking(&self) -> Speaking {
        self.speaking.borrow().clone()
    }

    pub fn subscribe_speaking(&self, listener: Arc<dyn Listener>) -> Arc<Subscription> {
        Subscription::start(self.runtime(), self.speaking.subscribe(), listener)
    }

    pub fn press_tool(self: Arc<Self>, id: String) {
        let app = self.clone();
        self.runtime().spawn(async move { app.use_tool(&id).await });
    }
}

impl App {
    pub(crate) async fn use_tool(self: &Arc<Self>, id: &str) {
        let (calls, voice) = (&self.core().calls, &self.core().shared.voice);
        let call = calls.watch().borrow().clone();
        let is = |so: fn(&Call) -> bool| call.as_ref().is_some_and(so);
        match id {
            buttons::SETTINGS => settings::open(self, SettingsPlace::Device).await,
            buttons::ADD_SERVER => self.clone().add_server(),
            buttons::MEMBERS => self.turn_members(),
            buttons::SEARCH => {
                if let Some(view) = self.shown_server() {
                    let channel = view.shown_chat().map(|chat| chat.channel.clone());
                    search::open(self, &view.open, channel).await;
                }
            }
            buttons::PINS => {
                if let Some(chat) = self.shown_server().and_then(|view| view.shown_chat()) {
                    pins::open(&chat).await;
                }
            }
            buttons::MUTE if is(|call| call.has_no_microphone) => calls.retry_microphone().await,
            buttons::MUTE => drop(self.report(voice.change(VoiceSettings::toggle_mute))),
            buttons::DEAFEN => drop(self.report(voice.change(VoiceSettings::toggle_deafen))),
            buttons::SPEAKERPHONE => {
                self.report(voice.change(|settings| settings.is_loud = !settings.is_loud));
            }
            buttons::CAMERA if is(|call| call.camera.is_on) => calls.stop_camera().await,
            buttons::CAMERA => camera::turn_on(self).await,
            buttons::SCREEN_SHARE if is(|call| call.share.is_on) => calls.stop_sharing().await,
            buttons::SCREEN_SHARE => share::start(self).await,
            LEAVE => calls.leave().await,
            _ => {}
        }
    }

    pub(crate) fn is_phone(&self) -> bool {
        matches!(self.host().system, System::Android | System::Ios)
    }

    /// The server that is on the screen.
    fn shown_server(&self) -> Option<Arc<ServerView>> {
        match &self.home.borrow().content {
            Content::Server { view } => Some(view.clone()),
            _ => None,
        }
    }

    /// A button that the person's layout has, or that belongs to a call. `None` for one that this system has not, that
    /// the server which is open has no use for, or that this version does not know.
    pub(crate) fn tool(&self, id: &str) -> Option<Tool> {
        let shown = || self.shown_server();
        let settings = self.core().shared.voice.get();
        let call = self.core().calls.watch().borrow().clone();
        let call = call.as_ref();
        Some(match id {
            buttons::SETTINGS => Tool::new(id, Icon::Settings, "User settings"),
            buttons::ADD_SERVER => Tool::new(id, Icon::Add, "Add a server"),
            buttons::MEMBERS if self.has_members_folded() && shown().is_some() => {
                Tool::new(id, Icon::Members, "Members")
            }
            buttons::SEARCH if shown()?.can_search() => Tool::new(id, Icon::Search, "Search messages"),
            buttons::PINS if shown()?.shown_chat()?.has_pins() => Tool::new(id, Icon::Pin, "Pinned messages"),
            buttons::MUTE => mute(&settings, call),
            buttons::DEAFEN if settings.is_deafened => Tool::new(id, Icon::HeadsetOff, "Undeafen").wrong(true),
            buttons::DEAFEN => Tool::new(id, Icon::Headset, "Deafen"),
            buttons::SPEAKERPHONE if !self.is_phone() => return None,
            buttons::SPEAKERPHONE if settings.is_loud => Tool::new(id, Icon::Speaker, "Use the earpiece"),
            buttons::SPEAKERPHONE => Tool::new(id, Icon::Earpiece, "Use the speaker"),
            buttons::CAMERA => camera_tool(call),
            buttons::SCREEN_SHARE => share_tool(call, call.is_some_and(|call| self.is_full(&call.place))),
            LEAVE => Tool::new(id, Icon::HangUp, "Disconnect").wrong(true),
            _ => return None,
        })
    }

    pub(crate) fn tools(&self, ids: &[&str]) -> Vec<Tool> {
        ids.iter().filter_map(|id| self.tool(id)).collect()
    }

    /// Whether everybody who may share something in this call does.
    fn is_full(&self, place: &Place) -> bool {
        let open = self.core().server(&place.server).and_then(|server| server.open());
        let Some(roster) = open.and_then(|open| open.calls().get()) else {
            return false;
        };
        let sharing = roster
            .in_channel(&place.channel)
            .filter(|member| member.share.is_some());
        roster.most_shares > 0 && sharing.count() >= roster.most_shares as usize
    }

    fn draw_bars(&self) {
        let layout = self.layout();
        let slot = |id| layout.slot(id).iter().filter_map(|id| self.tool(id)).collect();
        let call = self.core().calls.watch().borrow().clone();
        let speaking = call.as_ref().map(|call| Speaking {
            server: call.place.server.clone(),
            members: call.speaking.iter().cloned().collect(),
        });
        let bars = Bars {
            call: call.as_ref().map(|call| self.bar(call)),
            narrow: self.tools(&[buttons::MUTE, buttons::DEAFEN, buttons::SPEAKERPHONE]),
            rail: slot(slots::RAIL_FOOTER),
            person: slot(slots::USER_PANEL),
            head: slot(slots::TOP_BAR),
        };
        set(&self.bars, bars);
        set(&self.speaking, speaking.unwrap_or_default());
    }

    fn bar(&self, call: &Call) -> CallBar {
        let Place { server, channel } = &call.place;
        let open = self.core().server(server).and_then(|server| server.open());
        let channels = open.and_then(|open| open.channels().list().get());
        let channel = channels.and_then(|list| list.get(channel).map(|channel| channel.name.clone()));
        let channel = channel.unwrap_or_else(|| "voice".into());
        let place = match self.core().shared.list.get(server) {
            Some(server) => format!("{channel} / {}", server.name),
            None => channel,
        };
        let (label, tone) = match call.status {
            Status::Connected => ("Voice connected", CallTone::Good),
            Status::Reconnecting => ("Reconnecting…", CallTone::Waiting),
            Status::Joining => ("Connecting…", CallTone::Muted),
        };
        let (lock, lock_tone, lock_label) = match call.encryption {
            Encryption::Active => (
                Icon::Lock,
                CallTone::Good,
                "End-to-end encrypted. Not even the server can hear this call.",
            ),
            Encryption::Degraded => (
                Icon::LockWaiting,
                CallTone::Waiting,
                "End-to-end encrypted. Somebody's audio is not decrypting right now, so they are silent until it does.",
            ),
            Encryption::None => (
                Icon::Unlocked,
                CallTone::Muted,
                "Not end-to-end encrypted: this server does not offer it, so its media server can hear the call.",
            ),
        };
        CallBar {
            label: label.into(),
            tone,
            place,
            lock,
            lock_tone,
            lock_label: lock_label.into(),
            hang_up: Tool::new(LEAVE, Icon::HangUp, "Disconnect").wrong(true),
        }
    }
}

pub(super) fn set<T: PartialEq>(shown: &tokio::sync::watch::Sender<T>, now: T) {
    shown.send_if_modified(|shown| {
        let changed = *shown != now;
        *shown = now;
        changed
    });
}

fn mute(settings: &VoiceSettings, call: Option<&Call>) -> Tool {
    let is_moderated = call.is_some_and(|call| call.is_server_muted);
    let only_listens = call.is_some_and(|call| call.is_suppressed);
    let is_broken = call.is_some_and(|call| call.has_no_microphone);
    let label = if is_moderated {
        "Muted for everyone by a moderator"
    } else if only_listens {
        "You cannot speak in this channel"
    } else if is_broken {
        "Your microphone could not be opened — something else may be using it. Nobody can hear you; tap to try again."
    } else if settings.speaks() {
        "Mute"
    } else {
        "Unmute"
    };
    let is_on = settings.speaks() && !is_moderated && !only_listens && !is_broken;
    let icon = if is_on { Icon::Voice } else { Icon::VoiceOff };
    Tool::new(buttons::MUTE, icon, label).wrong(!is_on)
}

fn camera_tool(call: Option<&Call>) -> Tool {
    let camera = call.map(|call| call.camera);
    let is_on = camera.is_some_and(|camera| camera.is_on);
    let blocked = match camera {
        None => Some("Join a call to show your camera"),
        Some(camera) if !camera.is_offered => Some("This server does not carry camera video in calls"),
        Some(camera) if camera.is_suppressed && !is_on => Some("You cannot turn your camera on in this call"),
        Some(_) => None,
    };
    let (icon, label) = if is_on {
        (Icon::Video, "Turn camera off")
    } else {
        (Icon::VideoOff, "Turn camera on")
    };
    Tool::new(buttons::CAMERA, icon, label)
        .blocked(blocked)
        .busy(camera.is_some_and(|camera| camera.is_busy))
}

fn share_tool(call: Option<&Call>, is_full: bool) -> Tool {
    let share = call.map(|call| call.share);
    let is_on = share.is_some_and(|share| share.is_on);
    let blocked = match share {
        None => Some("Join a call to share your screen"),
        Some(share) if !share.is_offered => Some("This server does not carry screen sharing in calls"),
        // It is also what a full call says of everybody who shares nothing.
        Some(share) if share.is_suppressed && !is_on && !is_full => Some("You cannot share your screen in this call"),
        Some(_) if is_full && !is_on => Some("Every sharing place in this call is taken. Wait for somebody to stop."),
        Some(_) => None,
    };
    let (icon, label) = if is_on {
        (Icon::StopSharing, "Stop sharing")
    } else {
        (Icon::ShareScreen, "Share your screen")
    };
    Tool::new(buttons::SCREEN_SHARE, icon, label)
        .blocked(blocked)
        .busy(share.is_some_and(|share| share.is_busy))
}

/// Goes on for as long as the app does.
pub(crate) async fn run(app: Arc<App>) {
    tokio::join!(
        keep_bars(&app),
        outside::run(&app),
        say_why(&app),
        follow_background(&app)
    );
}

async fn keep_bars(app: &Arc<App>) {
    let core = app.core();
    loop {
        let mut changes = Changes::new()
            .and(core.calls.watch())
            .and(core.shared.preferences.watch())
            .and(core.shared.layouts.watch())
            .and(core.shared.list.watch())
            .and(core.servers())
            .and(app.home.subscribe())
            .and(app.arrangement());
        if let Some(view) = app.shown_server() {
            changes = changes.and(view.watch_main()).and(view.open.device());
        }
        let place = core.calls.watch().borrow().as_ref().map(|call| call.place.clone());
        if let Some(open) = place.and_then(|place| core.server(&place.server)?.open()) {
            changes = changes.and(open.calls().watch()).and(open.channels().list().watch());
        }
        app.draw_bars();
        changes.any().await;
    }
}

/// When a call ends that the person did not end here.
async fn say_why(app: &Arc<App>) {
    let mut ended = app.core().calls.ended();
    loop {
        match ended.recv().await {
            Ok(why) => app.say(why.to_string()),
            Err(tokio::sync::broadcast::error::RecvError::Lagged(_)) => {}
            Err(tokio::sync::broadcast::error::RecvError::Closed) => return,
        }
    }
}

async fn follow_background(app: &Arc<App>) {
    let mut background = app.background();
    while background.changed().await.is_ok() {
        let is_in_it = *background.borrow_and_update();
        app.core().calls.set_in_background(is_in_it).await;
    }
}
