//! Calls: the view of a voice channel, and what is there of a call wherever the person is.

use std::{
    cell::RefCell,
    collections::{BTreeSet, HashSet},
    rc::Rc,
    sync::Arc,
};

use raindrop_app::{
    App, Bars, CallBar, CallMark, CallPerson, CallTone as CoreTone, Listener, OwnShare, ShareCard, StageShare,
    Subscription, TileLook as CoreLook, Tool, VoiceFoot, VoiceState, VoiceTile, VoiceView,
};
use slint::{ComponentHandle, SharedString};

use crate::{
    BannerData, ButtonData, CallData, CallTone, CallerData, Calls, CardData, CounterData, MainWindow, MarkData,
    MenuData, OwnShareData, SmallShareData, StageData, TileData, TileLook, ToolData, VoiceData,
    convert::{list, symbol, text},
};

pub struct OpenVoice {
    pub view: Arc<VoiceView>,
    state: Option<VoiceState>,
    _subscription: Arc<Subscription>,
}

impl OpenVoice {
    pub fn new(view: Arc<VoiceView>, listener: Arc<dyn Listener>) -> Self {
        Self {
            _subscription: view.subscribe(listener),
            view,
            state: None,
        }
    }

    /// Takes over what changed.
    pub fn refresh(&mut self, ui: &MainWindow) {
        let state = self.view.state();
        if self.state.as_ref() != Some(&state) {
            ui.set_voice(state.clone().into());
            self.state = Some(state);
        }
    }

    /// Every feed in it that is in sight.
    pub fn feeds(&self) -> BTreeSet<u64> {
        let Some(state) = &self.state else {
            return BTreeSet::new();
        };
        let cameras = state.tiles.iter().filter_map(|tile| match tile.look {
            CoreLook::Camera { feed, .. } => Some(feed),
            _ => None,
        });
        let own = state.own_share.iter().filter_map(|share| share.feed);
        let shares = state.stage.iter().map(|stage| stage.feed);
        let others = state.others.iter().map(|share| share.feed);
        cameras.chain(own).chain(shares).chain(others).collect()
    }
}

fn button(button: Option<raindrop_app::Button>) -> ButtonData {
    button.map(ButtonData::from).unwrap_or_default()
}

impl From<CallMark> for MarkData {
    fn from(mark: CallMark) -> Self {
        Self {
            symbol: mark.icon.into(),
            label: mark.label.into(),
            is_wrong: mark.is_wrong,
        }
    }
}

impl From<CallPerson> for CallerData {
    fn from(person: CallPerson) -> Self {
        Self {
            id: person.id.into(),
            name: person.name.into(),
            avatar: person.avatar.into(),
            is_connected: person.is_connected,
            is_you: person.is_you,
            marks: list(person.marks.into_iter().map(MarkData::from)),
        }
    }
}

impl From<Tool> for ToolData {
    fn from(tool: Tool) -> Self {
        Self {
            id: tool.id.into(),
            symbol: tool.icon.into(),
            label: tool.label.into(),
            enabled: tool.enabled,
            is_wrong: tool.is_wrong,
            is_busy: tool.is_busy,
        }
    }
}

impl From<CoreTone> for CallTone {
    fn from(tone: CoreTone) -> Self {
        match tone {
            CoreTone::Good => Self::Good,
            CoreTone::Waiting => Self::Waiting,
            CoreTone::Muted => Self::Muted,
        }
    }
}

impl From<Bars> for CallData {
    fn from(bars: Bars) -> Self {
        let tools = |tools: Vec<Tool>| list(tools.into_iter().map(ToolData::from));
        let bar = bars.call.map(|bar: CallBar| Self {
            is_on: true,
            label: bar.label.into(),
            tone: bar.tone.into(),
            place: bar.place.into(),
            lock: bar.lock.into(),
            lock_tone: bar.lock_tone.into(),
            lock_label: bar.lock_label.into(),
            hang_up: bar.hang_up.into(),
            ..Self::default()
        });
        Self {
            bar_tools: tools(bars.narrow),
            rail_tools: tools(bars.rail),
            person_tools: tools(bars.person),
            head_tools: tools(bars.head),
            ..bar.unwrap_or_default()
        }
    }
}

impl From<VoiceTile> for TileData {
    fn from(tile: VoiceTile) -> Self {
        let caller = Self {
            caller: tile.person.into(),
            name: tile.name.into(),
            ..Self::default()
        };
        match tile.look {
            CoreLook::Avatar => caller,
            CoreLook::Camera { feed, is_mirrored } => Self {
                look: TileLook::Camera,
                feed: feed.to_string().into(),
                is_mirrored,
                ..caller
            },
            CoreLook::Hidden {
                icon,
                text,
                is_wrong,
                button: shown,
            } => Self {
                look: TileLook::Hidden,
                symbol: icon.into(),
                text: text.into(),
                is_wrong,
                button: button(shown),
                ..caller
            },
        }
    }
}

impl From<ShareCard> for CardData {
    fn from(card: ShareCard) -> Self {
        Self {
            symbol: card.icon.into(),
            text: card.text.into(),
            is_starting: card.is_starting,
            problem: text(card.problem),
            button: button(card.button),
        }
    }
}

impl From<StageShare> for StageData {
    fn from(stage: StageShare) -> Self {
        let mut data = Self {
            member: stage.member.into(),
            text: stage.text.into(),
            feed: stage.feed.to_string().into(),
            quality: list(stage.quality.into_iter().map(MenuData::from)),
            quality_symbol: stage.quality_icon.into(),
            quality_label: stage.quality_label.into(),
            buttons: list(stage.buttons.into_iter().map(ButtonData::from)),
            ..Self::default()
        };
        if let Some(volume) = stage.volume {
            data.has_sound = true;
            data.sound_symbol = volume.icon.into();
            data.sound_label = volume.label.into();
            data.volume = volume.value as f32;
            data.most = volume.most as f32;
            data.volume_shown = volume.shown.into();
        }
        data
    }
}

impl From<OwnShare> for OwnShareData {
    fn from(share: OwnShare) -> Self {
        Self {
            text: share.text.into(),
            detail: share.detail.into(),
            feed: text(share.feed.map(|feed| feed.to_string())),
            fold: share.fold.into(),
            sound: share.sound.into(),
            quality: share.quality.into(),
            stop: share.stop.into(),
        }
    }
}

impl From<VoiceState> for VoiceData {
    fn from(state: VoiceState) -> Self {
        let mut data = Self {
            title: state.title.into(),
            counters: list(state.counters.into_iter().map(|counter| CounterData {
                symbol: symbol(counter.icon),
                text: counter.text.into(),
                label: counter.label.into(),
            })),
            has_own_share: state.own_share.is_some(),
            own_share: state.own_share.map(OwnShareData::from).unwrap_or_default(),
            nobody: text(state.nobody),
            has_stage: state.stage.is_some(),
            stage: state.stage.map(StageData::from).unwrap_or_default(),
            others: list(state.others.into_iter().map(|share| SmallShareData {
                member: share.member.into(),
                name: share.name.into(),
                feed: share.feed.to_string().into(),
            })),
            cards: list(state.cards.into_iter().map(CardData::from)),
            tiles: list(state.tiles.into_iter().map(TileData::from)),
            banners: list(state.banners.into_iter().map(|banner| BannerData {
                text: banner.text.into(),
                button: button(banner.button),
            })),
            ..Self::default()
        };
        match state.foot {
            VoiceFoot::Join {
                text: above,
                button,
                is_busy,
                problem,
            } => {
                data.join = button.into();
                data.is_joining = is_busy;
                data.join_text = text(above);
                data.join_problem = text(problem);
            }
            VoiceFoot::InCall {
                is_waiting,
                tools,
                leave,
            } => {
                data.is_in_call = true;
                data.is_waiting = is_waiting;
                data.tools = list(tools.into_iter().map(ToolData::from));
                data.leave = leave.into();
            }
        }
        data
    }
}

/// The call wherever the person is, and who speaks in it.
pub struct Anywhere {
    bars: Option<Bars>,
    speaking: Rc<RefCell<HashSet<String>>>,
    _subscriptions: [Arc<Subscription>; 2],
}

impl Anywhere {
    pub fn new(ui: &MainWindow, app: &Arc<App>, listener: Arc<dyn Listener>) -> Self {
        let speaking = Rc::<RefCell<HashSet<String>>>::default();
        let who = speaking.clone();
        let calls = ui.global::<Calls<'_>>();
        calls.on_speaks(move |id, _| who.borrow().contains(id.as_str()));
        Self {
            bars: None,
            speaking,
            _subscriptions: [app.subscribe_bars(listener.clone()), app.subscribe_speaking(listener)],
        }
    }

    pub fn refresh(&mut self, ui: &MainWindow, app: &App) {
        let bars = app.bars();
        if self.bars.as_ref() != Some(&bars) {
            ui.set_call(bars.clone().into());
            self.bars = Some(bars);
        }
        let speaking: HashSet<_> = app.speaking().members.into_iter().collect();
        if *self.speaking.borrow() != speaking {
            self.speaking.replace(speaking);
            let calls = ui.global::<Calls<'_>>();
            calls.set_speaking(calls.get_speaking().wrapping_add(1));
        }
    }
}

/// Hands what the person does to the core. `voice` finds the view that is open, and `open_caller` shows a member's menu
/// wherever they were pressed.
pub fn listen(
    ui: &MainWindow,
    app: &Arc<App>,
    voice: impl Fn() -> Option<Arc<VoiceView>> + Clone + 'static,
    open_caller: impl Fn(SharedString) + 'static,
) {
    let calls = ui.global::<Calls<'_>>();
    let find = voice.clone();
    calls.on_press(move |button| {
        if let Some(voice) = find() {
            voice.press(button.into());
        }
    });
    let find = voice.clone();
    calls.on_pick(move |member, item| {
        if let Some(voice) = find() {
            voice.pick(&member, &item);
        }
    });
    calls.on_set_volume(move |member, volume| {
        if let Some(voice) = voice() {
            voice.set_share_volume(&member, volume.into());
        }
    });
    calls.on_open_caller(open_caller);
    let it = app.clone();
    calls.on_use(move |tool| it.clone().press_tool(tool.into()));
    let it = app.clone();
    calls.on_close_full(move || it.close_full_share());
}
