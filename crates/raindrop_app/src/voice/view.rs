//! What takes the place of the conversation for a voice channel: who is in its call, and the way in, or what to do once
//! the person is in it. Opening the channel joins nothing.

use std::sync::{
    Arc,
    atomic::{AtomicBool, Ordering::Relaxed},
};

use parking_lot::Mutex;
use raindrop_core::{
    channels::Channel,
    layout,
    servers::{OpenServer, permissions},
    voice::{
        Call, Place, Status,
        members::{MAXIMUM_VOLUME, MemberMedia},
        quality::Quality,
        roster::{CallRoster, Participant},
    },
};
use raindrop_media_api::{Lens, Limit, Sending, SentSound, Version};
use tokio::sync::watch;

use super::{
    member,
    people::CallPerson,
    share,
    tools::{LEAVE, Tool, set},
};
use crate::{
    app::{App, next_id},
    observe::{Changes, Listener, Subscription},
    page::{Button, Icon, MenuItem, percent},
};

#[derive(Clone, Debug, Default, PartialEq, uniffi::Record)]
pub struct VoiceState {
    pub title: String,
    /// Beside it.
    pub counters: Vec<VoiceCounter>,
    /// What the person shares themselves.
    pub own_share: Option<OwnShare>,
    /// Said when there is nobody.
    pub nobody: Option<String>,
    /// The share that is watched, large above everything else.
    pub stage: Option<StageShare>,
    /// The others that are watched, small. Pressing one brings it forward: `front` and the member's id.
    pub others: Vec<SmallShare>,
    /// Shares that are not shown.
    pub cards: Vec<ShareCard>,
    pub tiles: Vec<VoiceTile>,
    pub banners: Vec<VoiceBanner>,
    pub foot: VoiceFoot,
}

#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct VoiceCounter {
    pub icon: Option<Icon>,
    pub text: String,
    /// What it counts.
    pub label: String,
}

#[derive(Clone, Debug, PartialEq, uniffi::Record)]
pub struct VoiceTile {
    pub person: CallPerson,
    /// Theirs, or with a word that it is the person's own.
    pub name: String,
    pub look: TileLook,
}

#[derive(Clone, Debug, PartialEq, uniffi::Enum)]
pub enum TileLook {
    Avatar,
    Camera {
        feed: u64,
        is_mirrored: bool,
    },
    /// There is a camera that is not shown.
    Hidden {
        icon: Icon,
        text: String,
        is_wrong: bool,
        button: Option<Button>,
    },
}

#[derive(Clone, Debug, PartialEq, uniffi::Record)]
pub struct ShareCard {
    pub member: String,
    pub icon: Icon,
    pub text: String,
    /// It is on its way.
    pub is_starting: bool,
    /// Why it is not shown.
    pub problem: Option<String>,
    pub button: Option<Button>,
}

#[derive(Clone, Debug, PartialEq, uniffi::Record)]
pub struct StageShare {
    pub member: String,
    pub text: String,
    pub feed: u64,
    /// How loud its sound is, if it has any: [`VoiceView::set_share_volume`].
    pub volume: Option<ShareVolume>,
    /// For [`VoiceView::pick`].
    pub quality: Vec<MenuItem>,
    pub quality_icon: Icon,
    pub quality_label: String,
    /// At the end of the bar below it.
    pub buttons: Vec<Button>,
}

#[derive(Clone, Debug, PartialEq, uniffi::Record)]
pub struct ShareVolume {
    pub icon: Icon,
    pub label: String,
    pub value: f64,
    pub most: f64,
    pub shown: String,
}

#[derive(Clone, Debug, PartialEq, uniffi::Record)]
pub struct SmallShare {
    pub member: String,
    pub name: String,
    pub feed: u64,
}

#[derive(Clone, Debug, PartialEq, uniffi::Record)]
pub struct OwnShare {
    pub text: String,
    /// What really goes out.
    pub detail: String,
    /// What everybody sees, unless it is folded away.
    pub feed: Option<u64>,
    pub fold: Button,
    /// Gives it its sound, or takes it away.
    pub sound: Button,
    pub quality: Button,
    pub stop: Button,
}

#[derive(Clone, Debug, PartialEq, uniffi::Record)]
pub struct VoiceBanner {
    pub text: String,
    /// Otherwise it is still so afterwards.
    pub button: Option<Button>,
}

#[derive(Clone, Debug, PartialEq, uniffi::Enum)]
pub enum VoiceFoot {
    Join {
        /// Above the button.
        text: Option<String>,
        button: Button,
        is_busy: bool,
        /// Below it: why it cannot be pressed.
        problem: Option<String>,
    },
    InCall {
        /// The call is not up yet, or not again.
        is_waiting: bool,
        tools: Vec<Tool>,
        leave: Tool,
    },
}

impl Default for VoiceFoot {
    fn default() -> Self {
        Self::Join {
            text: None,
            button: Button::main(JOIN, "Join voice").icon(Icon::Call),
            is_busy: false,
            problem: None,
        }
    }
}

/// A share as large as the window.
#[derive(Clone, Debug, PartialEq, uniffi::Record)]
pub struct FullShare {
    pub feed: Option<u64>,
    /// What it is, or in its place as long as there is none.
    pub text: String,
}

const JOIN: &str = "join";
const DISMISS: &str = "dismiss";
const FOLD: &str = "fold";
const SHARE_QUALITY: &str = "share quality";
const SHARE_SOUND: &str = "share sound";
const WATCH: &str = "watch ";
const UNWATCH: &str = "unwatch ";
const FRONT: &str = "front ";
const FULL: &str = "full ";
const SHOW: &str = "show ";

const VERSIONS: [(Version, &str, &str); 4] = [
    (Version::Automatic, "auto", "Auto — the best your connection carries"),
    (Version::High, "high", "High"),
    (Version::Medium, "medium", "Medium"),
    (Version::Low, "low", "Low"),
];

#[derive(uniffi::Object)]
pub struct VoiceView {
    id: u64,
    app: Arc<App>,
    open: Arc<OpenServer>,
    channel: String,
    state: watch::Sender<VoiceState>,
    /// Whose share the person brought forward.
    front: watch::Sender<Option<String>>,
    /// Whether the person sees what they share. On a phone it would be a picture of the screen it is on.
    is_unfolded: watch::Sender<bool>,
    is_joining: AtomicBool,
    joining: watch::Sender<()>,
    /// Which share the person looks at as large as the window.
    full: Mutex<Option<tokio::task::AbortHandle>>,
}

#[uniffi::export]
impl VoiceView {
    /// Another for each time a channel is opened.
    pub fn id(&self) -> u64 {
        self.id
    }

    pub fn state(&self) -> VoiceState {
        self.state.borrow().clone()
    }

    pub fn subscribe(&self, listener: Arc<dyn Listener>) -> Arc<Subscription> {
        Subscription::start(self.app.runtime(), self.state.subscribe(), listener)
    }

    /// Any button in it.
    pub fn press(self: Arc<Self>, id: String) {
        let view = self.clone();
        self.app.runtime().spawn(async move { view.act(&id).await });
    }

    /// An entry of a share's menu.
    pub fn pick(&self, member: &str, item: &str) {
        if let Some((version, ..)) = VERSIONS.into_iter().find(|(_, id, _)| *id == item) {
            self.app.core().calls.watch_share(member, Some(version));
        }
    }

    pub fn set_share_volume(&self, member: &str, volume: f64) {
        let server = &self.open.session.server.id;
        let media = MemberMedia {
            screen_volume: volume,
            ..self.app.media_of(server, member)
        };
        self.app
            .report(self.app.core().shared.members.set(server, member, media));
    }

    /// The menu of somebody in the call.
    pub fn open_caller(self: Arc<Self>, member: String) {
        let view = self.clone();
        self.app
            .runtime()
            .spawn(async move { member::open(&view.app, &view.open, member).await });
    }
}

#[uniffi::export(name = "Client")]
impl App {
    pub fn close_full_share(&self) {
        self.show_full(None);
    }
}

impl VoiceView {
    pub(crate) fn new(app: Arc<App>, open: Arc<OpenServer>, channel: &str) -> Arc<Self> {
        let is_phone = app.is_phone();
        let view = Self {
            id: next_id(),
            app,
            open,
            channel: channel.to_owned(),
            state: watch::Sender::default(),
            front: watch::Sender::default(),
            is_unfolded: watch::Sender::new(!is_phone),
            is_joining: AtomicBool::default(),
            joining: watch::Sender::default(),
            full: Mutex::default(),
        };
        view.draw();
        Arc::new(view)
    }

    pub(crate) async fn run(&self) {
        let core = self.app.core();
        loop {
            let mut changes = Changes::new()
                .and(core.calls.watch())
                .and(core.calls.sending())
                .and(core.shared.preferences.watch())
                .and(self.app.arrangement())
                .and(self.open.calls().watch())
                .and(self.open.channels().list().watch())
                .and(self.open.names().watch())
                .and(self.open.username())
                .and(self.front.subscribe())
                .and(self.is_unfolded.subscribe())
                .and(self.joining.subscribe());
            if let Some(profiles) = self.open.profiles() {
                changes = changes.and(profiles.watch());
            }
            self.draw();
            changes.any().await;
        }
    }

    fn place(&self) -> Place {
        Place {
            server: self.open.session.server.id.clone(),
            channel: self.channel.clone(),
        }
    }

    async fn act(self: &Arc<Self>, id: &str) {
        let calls = &self.app.core().calls;
        let about = |prefix: &str| id.strip_prefix(prefix).map(str::to_owned);
        if let Some(member) = about(WATCH) {
            calls.watch_share(&member, Some(Version::default()));
        } else if let Some(member) = about(UNWATCH) {
            calls.watch_share(&member, None);
        } else if let Some(member) = about(FRONT) {
            self.front.send_replace(Some(member));
        } else if let Some(member) = about(FULL) {
            self.look_at(member);
        } else if let Some(member) = about(SHOW) {
            let server = &self.open.session.server.id;
            let media = MemberMedia {
                video_hidden: false,
                ..self.app.media_of(server, &member)
            };
            self.app
                .report(self.app.core().shared.members.set(server, &member, media));
        } else {
            match id {
                JOIN => self.join().await,
                DISMISS => calls.dismiss_warning(),
                FOLD => self.is_unfolded.send_modify(|is_unfolded| *is_unfolded = !*is_unfolded),
                SHARE_QUALITY => share::change_quality(&self.app).await,
                SHARE_SOUND => {
                    let shared = calls.watch().borrow().as_ref().and_then(|call| call.shared.clone());
                    if let Some(shared) = shared {
                        calls.set_share_sound(!shared.has_sound).await;
                    }
                }
                id => self.app.use_tool(id).await,
            }
        }
    }

    async fn join(&self) {
        if self.is_joining.swap(true, Relaxed) {
            return;
        }
        self.joining.send_replace(());
        let Place { server, channel } = self.place();
        let joined = self.app.core().calls.join(&server, &channel).await;
        self.is_joining.store(false, Relaxed);
        self.joining.send_replace(());
        if !matches!(joined, Err(raindrop_core::voice::JoinError::GivenUp)) {
            self.app.report(joined);
        }
    }

    /// Shows a share as large as the window until it ends, or the person has seen enough.
    fn look_at(self: &Arc<Self>, member: String) {
        let view = self.clone();
        let looking = self.app.runtime().spawn(async move {
            let mut call = view.app.core().calls.watch();
            let name = view.open.names().show(&member);
            let mut window = view.app.watch_window();
            let mut was_there = false;
            loop {
                let feed = match &*call.borrow_and_update() {
                    Some(call) if call.watching.contains_key(&member) && call.feeds.shares.contains(&member) => {
                        call.feed(Some(&member), Lens::Screen).map(|feed| feed.id)
                    }
                    _ => break,
                };
                if was_there && feed.is_none() {
                    break;
                }
                was_there |= feed.is_some();
                let text = match feed {
                    Some(_) => format!("{name}'s screen"),
                    None => format!("Waiting for {name}'s screen…"),
                };
                view.app.show_full(Some(FullShare { feed, text }));
                let closed = window.wait_for(|window| window.full_share.is_none());
                tokio::select! {
                    _ = closed => return,
                    changed = call.changed() => if changed.is_err() { break },
                }
            }
            view.app.show_full(None);
        });
        if let Some(before) = self.full.lock().replace(looking.abort_handle()) {
            before.abort();
        }
    }

    fn draw(&self) {
        set(&self.state, self.look());
    }

    fn look(&self) -> VoiceState {
        let list = self.open.channels().list().get().unwrap_or_default();
        let Some(channel) = list.get(&self.channel) else {
            return VoiceState::default();
        };
        let roster = self.open.calls().get().unwrap_or_default();
        let people: Vec<_> = roster.in_channel(&self.channel).cloned().collect();
        let place = self.place();
        let any_call = self.app.core().calls.watch().borrow().clone();
        let is_elsewhere = any_call.as_ref().is_some_and(|call| call.place != place);
        // While it is only being joined, there is nothing to do in it yet.
        let call = any_call.filter(|call| call.place == place);
        let has_joined = call.as_ref().is_some_and(|call| call.connected_at.is_some());
        let call = call.filter(|_| has_joined);
        let me = &self.open.session.user.user_id;

        let mut state = VoiceState {
            title: channel.name.clone(),
            counters: counters(&roster, &people),
            nobody: people.is_empty().then(|| "Nobody is here yet.".into()),
            tiles: people.iter().map(|person| self.tile(person, call.as_ref())).collect(),
            foot: match &call {
                Some(call) => VoiceFoot::InCall {
                    is_waiting: call.status != Status::Connected,
                    tools: self.app.tools(&[
                        layout::buttons::MUTE,
                        layout::buttons::DEAFEN,
                        layout::buttons::SPEAKERPHONE,
                        layout::buttons::CAMERA,
                        layout::buttons::SCREEN_SHARE,
                    ]),
                    leave: self.app.tool(LEAVE).expect("there is always one"),
                },
                None => self.way_in(channel, &roster, &people, is_elsewhere),
            },
            ..VoiceState::default()
        };
        if let Some(call) = &call {
            state.own_share = self.own_share(call);
            let sharers = people
                .iter()
                .filter(|person| person.share.is_some() && person.user != *me);
            self.show_shares(call, sharers, &mut state);
            state.banners = banners(call);
        }
        state
    }

    fn name_of(&self, person: &Participant) -> String {
        self.open.names().show(&person.user)
    }

    fn tile(&self, person: &Participant, call: Option<&Call>) -> VoiceTile {
        let caller = self.app.caller(&self.open, person);
        let name = if caller.is_you {
            format!("{} (you)", caller.name)
        } else {
            caller.name.clone()
        };
        let media = self.app.media_of(&self.open.session.server.id, &person.user);
        let hidden = |icon, text: &str, is_wrong, button| TileLook::Hidden {
            icon,
            text: text.into(),
            is_wrong,
            button,
        };
        let look = match call {
            Some(call) if person.has_camera => {
                let whose = (!caller.is_you).then_some(person.user.as_str());
                let feed = call.feed(whose, Lens::Camera);
                if call.feeds.untrusted_cameras.contains(&person.user) {
                    let text = "This camera is not encrypted, so it is not shown";
                    hidden(Icon::Untrusted, text, true, None)
                } else if !caller.is_you && media.video_hidden {
                    let show = Button::quiet(&format!("{SHOW}{}", person.user), "Show");
                    hidden(Icon::VideoOff, "Camera hidden", false, Some(show))
                } else if let Some(feed) = feed {
                    TileLook::Camera {
                        feed: feed.id,
                        is_mirrored: caller.is_you && self.app.core().calls.is_mirrored(),
                    }
                } else {
                    // On its way.
                    TileLook::Avatar
                }
            }
            _ => TileLook::Avatar,
        };
        VoiceTile {
            person: caller,
            name,
            look,
        }
    }

    /// Those that are watched, and a card for each of the rest. Nothing of a share is received until it is watched.
    fn show_shares<'a>(&self, call: &Call, sharers: impl Iterator<Item = &'a Participant>, state: &mut VoiceState) {
        let mut watched = Vec::new();
        for sharer in sharers {
            let id = &sharer.user;
            let name = self.name_of(sharer);
            let is_untrusted = call.feeds.untrusted_shares.contains(id);
            let is_watching = call.watching.contains_key(id);
            let feed = call
                .feed(Some(id), Lens::Screen)
                .filter(|_| is_watching && !is_untrusted);
            if let Some(feed) = feed {
                watched.push((sharer, name, feed.id));
                continue;
            }
            let is_starting = !is_untrusted && (is_watching || !call.feeds.shares.contains(id));
            let button = if is_untrusted {
                None
            } else if is_watching {
                Some(Button::quiet(&format!("{UNWATCH}{id}"), "Stop watching").icon(Icon::Close))
            } else {
                Some(Button::outlined(&format!("{WATCH}{id}"), "Watch").icon(Icon::Shown))
            };
            state.cards.push(ShareCard {
                member: id.clone(),
                icon: if is_untrusted {
                    Icon::Untrusted
                } else {
                    Icon::ShareScreen
                },
                text: sharing(&name, sharer),
                is_starting,
                problem: is_untrusted.then(|| "This share is not encrypted, so it is not shown".into()),
                button: button.filter(|_| !is_starting || is_watching),
            });
        }
        let front = self.front.borrow().clone();
        let at = watched
            .iter()
            .position(|(sharer, ..)| Some(&sharer.user) == front.as_ref());
        if watched.is_empty() {
            return;
        }
        let (sharer, name, feed) = watched.remove(at.unwrap_or_default());
        state.stage = Some(self.stage(call, sharer, &name, feed));
        state.others = watched
            .into_iter()
            .map(|(sharer, name, feed)| SmallShare {
                member: sharer.user.clone(),
                name,
                feed,
            })
            .collect();
    }

    fn stage(&self, call: &Call, sharer: &Participant, name: &str, feed: u64) -> StageShare {
        let id = &sharer.user;
        let media = self.app.media_of(&self.open.session.server.id, id);
        let has_sound = sharer.share.is_some_and(|share| share.has_sound);
        let chosen = call.watching.get(id).copied().unwrap_or_default();
        let versions = VERSIONS.into_iter();
        StageShare {
            member: id.clone(),
            text: sharing(name, sharer),
            feed,
            volume: has_sound.then(|| ShareVolume {
                icon: if media.screen_volume == 0. {
                    Icon::SoundOff
                } else {
                    Icon::Speaker
                },
                label: "The sound of their window, only for you — their voice has its own volume".into(),
                value: media.screen_volume,
                most: MAXIMUM_VOLUME,
                shown: percent(media.screen_volume),
            }),
            quality: versions
                .map(|(version, id, label)| MenuItem::new(id, Icon::Quality, label).chosen(version == chosen))
                .collect(),
            quality_icon: if chosen == Version::Automatic {
                Icon::Quality
            } else {
                Icon::DataSaver
            },
            quality_label: "Quality, only for you".into(),
            buttons: vec![
                Button::quiet(&format!("{FULL}{id}"), "Full view").icon(Icon::FullView),
                Button::quiet(&format!("{UNWATCH}{id}"), "Stop watching").icon(Icon::Hidden),
            ],
        }
    }

    fn own_share(&self, call: &Call) -> Option<OwnShare> {
        let shared = call.shared.as_ref()?;
        let what = if shared.name.is_empty() {
            "your screen".into()
        } else if shared.is_window {
            format!("“{}”", shared.name)
        } else {
            shared.name.clone()
        };
        let sound = if shared.has_sound { ", with its sound" } else { "" };
        let is_unfolded = *self.is_unfolded.borrow();
        let fold = if is_unfolded {
            Button::quiet(FOLD, "Hide preview").icon(Icon::Fold)
        } else {
            Button::quiet(FOLD, "Show preview").icon(Icon::Unfold)
        };
        let calls = &self.app.core().calls;
        let quality = self.app.core().shared.voice.get().share_quality;
        let is_free = !call.share.is_busy;
        let feed = call.feed(None, Lens::Screen).map(|feed| feed.id);
        Some(OwnShare {
            text: format!("You're sharing {what}{sound}"),
            detail: going_out(calls.sending().borrow().as_ref(), quality),
            feed: feed.filter(|_| is_unfolded),
            fold,
            sound: match shared.no_sound {
                Some(why) => Button::quiet(SHARE_SOUND, share::no_sound(&self.app, why, &shared.name))
                    .icon(Icon::SoundOff)
                    .enabled(false),
                None if shared.has_sound => Button::quiet(SHARE_SOUND, "Stop sharing the sound")
                    .icon(Icon::Sound)
                    .enabled(is_free),
                None => Button::quiet(SHARE_SOUND, "Also share the sound")
                    .icon(Icon::SoundOff)
                    .enabled(is_free),
            },
            quality: Button::quiet(SHARE_QUALITY, "Share quality")
                .icon(Icon::Tune)
                .enabled(is_free),
            stop: Button::quiet(layout::buttons::SCREEN_SHARE, "Stop sharing")
                .icon(Icon::StopSharing)
                .enabled(is_free),
        })
    }

    fn way_in(&self, channel: &Channel, roster: &CallRoster, people: &[Participant], is_elsewhere: bool) -> VoiceFoot {
        let me = &self.open.session.user.user_id;
        // Another of the person's devices is in it.
        let is_there = people.iter().any(|person| person.user == *me);
        let is_full = roster.most_participants > 0 && people.len() >= roster.most_participants as usize && !is_there;
        let is_known = self.open.calls().get().is_some();
        let problem = if is_known && !roster.is_available {
            Some("Voice calls are not set up on this server.")
        } else if !channel.can(permissions::CONNECT) {
            Some("You do not have permission to join this channel.")
        } else if is_full {
            Some("This call is full.")
        } else {
            None
        };
        let label = if is_there {
            "Move the call to this device"
        } else if is_elsewhere {
            "Switch to this call"
        } else {
            "Join voice"
        };
        let is_busy = self.is_joining.load(Relaxed);
        let button = Button::main(JOIN, label).icon(Icon::Call);
        let moving = "You are in this call on another of your devices. Moving it here ends it there.";
        VoiceFoot::Join {
            text: (is_there && problem.is_none() && !is_busy).then(|| moving.into()),
            button: button.enabled(problem.is_none() && is_known && !is_busy),
            is_busy,
            problem: problem.map(str::to_owned),
        }
    }
}

impl App {
    fn show_full(&self, share: Option<FullShare>) {
        self.window.send_if_modified(|window| {
            let changed = window.full_share != share;
            window.full_share = share;
            changed
        });
    }
}

/// How many there are, of the most a call holds.
fn counters(roster: &CallRoster, people: &[Participant]) -> Vec<VoiceCounter> {
    let count = |is_one: fn(&Participant) -> bool| people.iter().filter(|person| is_one(person)).count();
    let counter = |icon: Option<Icon>, count: usize, most: u32, label: &str| {
        (most > 0).then(|| VoiceCounter {
            icon,
            text: format!("{count} / {most}"),
            label: label.into(),
        })
    };
    let all = [
        counter(
            None,
            people.len(),
            roster.most_participants,
            "In the call, of the most it holds",
        ),
        counter(
            Some(Icon::Video),
            count(|person| person.has_camera),
            roster.most_cameras,
            "Cameras on, of the most this call carries",
        ),
        counter(
            Some(Icon::ShareScreen),
            count(|person| person.share.is_some()),
            roster.most_shares,
            "Screens being shared, of the most this call carries",
        ),
    ];
    all.into_iter().flatten().collect()
}

fn banners(call: &Call) -> Vec<VoiceBanner> {
    let still_so = if call.is_server_muted {
        Some("A moderator muted you for everyone. You can still listen.")
    } else if call.is_suppressed {
        Some("You can listen here, but not speak.")
    } else {
        None
    };
    let still_so = still_so.map(|text| VoiceBanner {
        text: text.into(),
        button: None,
    });
    let warning = call.warning.as_ref().map(|warning| VoiceBanner {
        text: warning.to_string(),
        button: Some(Button::quiet(DISMISS, "Dismiss").icon(Icon::Close)),
    });
    still_so.into_iter().chain(warning).collect()
}

/// "ana is sharing a window, with its sound".
fn sharing(name: &str, sharer: &Participant) -> String {
    let what = match sharer.share {
        Some(share) if share.is_window && share.has_sound => "a window, with its sound",
        Some(share) if share.is_window => "a window",
        Some(share) if share.has_sound => "their screen, with its sound",
        _ => "their screen",
    };
    format!("{name} is sharing {what}")
}

/// "Auto · sending 720p · 24 fps · 2.1 Mbit/s, limited by your connection".
fn going_out(sending: Option<&Sending>, quality: Quality) -> String {
    let asked = share::quality_label(quality);
    let Some(sending) = sending else {
        return format!("{asked} · starting…");
    };
    let Some(size) = sending.size else {
        return format!("{asked} · nobody is watching, so nothing is being sent");
    };
    let mut now = format!("{}p · {} fps", size.width.min(size.height), sending.frame_rate);
    if sending.bits_per_second > 0 {
        now += &format!(" · {:.1} Mbit/s", sending.bits_per_second as f64 / 1e6);
    }
    let why = match sending.limited_by {
        None => "",
        Some(Limit::Connection) => ", limited by your connection",
        Some(Limit::Device) => ", limited by this device",
        Some(Limit::Viewers) => ", nobody is watching it any larger",
    };
    let sound = match sending.sound {
        None => "",
        Some(SentSound::Stereo) => " · stereo sound",
        Some(SentSound::Mono) => " · mono sound, as your connection is short",
    };
    format!("{asked} · sending {now}{why}{sound}")
}

#[cfg(test)]
mod tests {
    use raindrop_core::voice::quality::{FrameRate, Height};
    use raindrop_media_api::Size;

    use super::*;

    #[test]
    fn what_goes_out_is_said_with_why_it_is_not_more() {
        assert_eq!(going_out(None, Quality::Automatic), "Auto · starting…");
        let mut sending = Sending::default();
        assert_eq!(
            going_out(Some(&sending), Quality::Most(Height::P720, FrameRate::F30)),
            "Up to 720p · 30 fps · nobody is watching, so nothing is being sent"
        );
        // A phone that is held upright.
        sending.size = Some(Size {
            width: 720,
            height: 1280,
        });
        sending.frame_rate = 24;
        assert_eq!(
            going_out(Some(&sending), Quality::Automatic),
            "Auto · sending 720p · 24 fps"
        );
        sending.bits_per_second = 2_140_000;
        sending.limited_by = Some(Limit::Connection);
        assert_eq!(
            going_out(Some(&sending), Quality::Automatic),
            "Auto · sending 720p · 24 fps · 2.1 Mbit/s, limited by your connection"
        );
        sending.limited_by = None;
        sending.sound = Some(SentSound::Stereo);
        assert_eq!(
            going_out(Some(&sending), Quality::Automatic),
            "Auto · sending 720p · 24 fps · 2.1 Mbit/s · stereo sound"
        );
    }
}
