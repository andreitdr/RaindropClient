//! The server that is open: its channels, and the conversation in one of them.

use std::{rc::Rc, sync::Arc};

use raindrop_app::{Listener, MainPane, MemberList, ServerView, Sidebar, SidebarList, Subscription};
use slint::{ComponentHandle, DataTransfer, ModelRc, SharedString, VecModel};

use crate::{
    ButtonData, Channels, LineData, LineKind, MainKind, MainWindow, MemberData, MembersData, MenuData, SidebarData,
    SidebarState, ToolData, chat::OpenChat, convert::list, voice::OpenVoice,
};

/// Before the id of a channel that is dragged, so that no other text is taken for one.
const DRAGGED: &str = "raindrop-channel:";

pub struct OpenServer {
    pub view: Arc<ServerView>,
    sidebar: Option<Sidebar>,
    lines: Rc<VecModel<LineData>>,
    members: Option<MemberList>,
    member_lines: Rc<VecModel<MemberData>>,
    pub chat: Option<OpenChat>,
    pub voice: Option<OpenVoice>,
    listener: Arc<dyn Listener>,
    _subscriptions: [Arc<Subscription>; 3],
}

impl OpenServer {
    pub fn new(ui: &MainWindow, view: Arc<ServerView>, listener: Arc<dyn Listener>) -> Self {
        let lines = Rc::default();
        ui.set_lines(ModelRc::from(Rc::clone(&lines)));
        let member_lines = Rc::default();
        ui.set_member_lines(ModelRc::from(Rc::clone(&member_lines)));
        Self {
            _subscriptions: [
                view.subscribe_sidebar(listener.clone()),
                view.subscribe_main(listener.clone()),
                view.subscribe_members(listener.clone()),
            ],
            view,
            sidebar: None,
            lines,
            members: None,
            member_lines,
            chat: None,
            voice: None,
            listener,
        }
    }

    /// Takes over what changed.
    pub fn refresh(&mut self, ui: &MainWindow) {
        let sidebar = self.view.sidebar();
        if self.sidebar.as_ref() != Some(&sidebar) {
            ui.set_sidebar(around(&sidebar));
            take_over(&self.lines, lines(&sidebar.list), is_same);
            self.sidebar = Some(sidebar);
        }
        let members = self.view.members();
        if self.members.as_ref() != Some(&members) {
            ui.set_members(around_members(&members));
            take_over(&self.member_lines, member_lines(&members), PartialEq::eq);
            self.members = Some(members);
        }
        let main = self.view.main();
        if !matches!(main, MainPane::Voice { .. }) {
            self.voice = None;
        }
        match main {
            MainPane::Voice { voice } => {
                self.chat = None;
                if self.voice.as_ref().is_none_or(|open| open.view.id() != voice.id()) {
                    self.voice = Some(OpenVoice::new(voice, self.listener.clone()));
                }
                if let Some(voice) = &mut self.voice {
                    voice.refresh(ui);
                }
                ui.set_main(MainKind::Voice);
            }
            MainPane::Chat { chat } => {
                if self.chat.as_ref().is_none_or(|open| open.view.id() != chat.id()) {
                    self.chat = Some(OpenChat::new(ui, chat, self.listener.clone()));
                }
                if let Some(chat) = &mut self.chat {
                    chat.refresh(ui);
                }
                ui.set_main(MainKind::Chat);
            }
            MainPane::Waiting => {
                self.chat = None;
                ui.set_main(MainKind::Waiting);
            }
            MainPane::Nothing { text } => {
                self.chat = None;
                ui.set_nothing(text.into());
                ui.set_main(MainKind::Nothing);
            }
        }
    }
}

/// Makes `model` hold `lines`, leaving alone those that did not change, so that a menu stays open over them.
fn take_over<T: Clone + 'static>(model: &VecModel<T>, lines: Vec<T>, is_same: impl Fn(&T, &T) -> bool) {
    use slint::Model;
    for (place, line) in lines.iter().enumerate() {
        match model.row_data(place) {
            Some(shown) if is_same(&shown, line) => {}
            Some(_) => model.set_row_data(place, line.clone()),
            None => model.push(line.clone()),
        }
    }
    while model.row_count() > lines.len() {
        model.remove(lines.len());
    }
}

/// Two models are only the same when they are one, so menus are compared by what is in them.
fn is_same(a: &LineData, b: &LineData) -> bool {
    use slint::Model;
    let menu = |line: &LineData| line.menu.iter().collect::<Vec<_>>();
    let marks = |line: &LineData| line.caller.marks.iter().collect::<Vec<_>>();
    let rest = |line: &LineData| {
        let mut rest = line.clone();
        rest.menu = ModelRc::default();
        rest.caller.marks = ModelRc::default();
        rest
    };
    menu(a) == menu(b) && marks(a) == marks(b) && rest(a) == rest(b)
}

fn around(sidebar: &Sidebar) -> SidebarData {
    let mut data = SidebarData {
        title: (&*sidebar.title).into(),
        reports: sidebar
            .reports
            .as_ref()
            .map(|badge| (&*badge.label).into())
            .unwrap_or_default(),
        reports_hint: sidebar
            .reports
            .as_ref()
            .map(|badge| (&*badge.description).into())
            .unwrap_or_default(),
        person: (&*sidebar.person.name).into(),
        avatar: sidebar.person.avatar.clone().into(),
        settings: sidebar.person.settings.clone().map(ToolData::from).unwrap_or_default(),
        ..SidebarData::default()
    };
    let buttons = |buttons: &mut dyn Iterator<Item = raindrop_app::Button>| list(buttons.map(ButtonData::from));
    match &sidebar.list {
        SidebarList::Waiting => data.state = SidebarState::Waiting,
        SidebarList::Failed { text, button } => {
            data.state = SidebarState::Failed;
            data.text = text.into();
            data.buttons = buttons(&mut [button.clone()].into_iter());
        }
        SidebarList::Empty { text, buttons: offered } => {
            data.state = SidebarState::Empty;
            data.text = text.into();
            data.buttons = buttons(&mut offered.iter().cloned());
        }
        SidebarList::Channels { can_drag, button, .. } => {
            data.state = SidebarState::Channels;
            data.can_drag = *can_drag;
            data.buttons = buttons(&mut button.iter().cloned());
        }
    }
    data
}

fn lines(shown: &SidebarList) -> Vec<LineData> {
    let SidebarList::Channels { sections, .. } = shown else {
        return Vec::new();
    };
    let mut lines = Vec::new();
    for section in sections {
        lines.push(LineData {
            kind: LineKind::Section,
            id: (&*section.id).into(),
            title: (&*section.title).into(),
            menu: list(section.menu.iter().cloned().map(MenuData::from)),
            button: section.button.clone().map(ButtonData::from).unwrap_or_default(),
            section: (&*section.id).into(),
            takes_channels: section.takes_channels,
            ..LineData::default()
        });
        for channel in &section.channels {
            lines.push(LineData {
                kind: LineKind::Channel,
                id: (&*channel.id).into(),
                title: (&*channel.title).into(),
                symbol: channel.icon.into(),
                selected: channel.selected,
                unread: channel.unread,
                muted: channel.muted,
                menu: list(channel.menu.iter().cloned().map(MenuData::from)),
                section: (&*section.id).into(),
                takes_channels: section.takes_channels,
                ..LineData::default()
            });
            lines.extend(channel.callers.iter().map(|caller| LineData {
                kind: LineKind::Caller,
                caller: caller.clone().into(),
                ..LineData::default()
            }));
        }
    }
    lines
}

fn around_members(members: &MemberList) -> MembersData {
    match members {
        MemberList::Waiting => MembersData {
            state: SidebarState::Waiting,
            ..MembersData::default()
        },
        MemberList::Failed { text, button } => MembersData {
            state: SidebarState::Failed,
            text: text.into(),
            button: button.clone().into(),
        },
        MemberList::Members { .. } => MembersData {
            state: SidebarState::Channels,
            ..MembersData::default()
        },
    }
}

fn member_lines(members: &MemberList) -> Vec<MemberData> {
    let MemberList::Members { groups } = members else {
        return Vec::new();
    };
    let mut lines = Vec::new();
    for group in groups {
        lines.push(MemberData {
            title: (&*group.title).into(),
            count: group.count.cast_signed(),
            ..MemberData::default()
        });
        lines.extend(group.members.iter().map(|member| MemberData {
            id: (&*member.id).into(),
            name: (&*member.name).into(),
            avatar: member.avatar.clone().into(),
            is_online: member.is_online,
            is_you: member.is_you,
            ..MemberData::default()
        }));
    }
    lines
}

/// Hands what the person does in the list to the core. `server` finds the one that is open.
pub fn listen(ui: &MainWindow, server: impl Fn() -> Option<Arc<ServerView>> + Clone + 'static) {
    let channels = ui.global::<Channels<'_>>();
    let find = server.clone();
    channels.on_open(move |id| {
        if let Some(server) = find() {
            server.open_channel(id.into());
        }
    });
    let find = server.clone();
    channels.on_press(move |button| {
        if let Some(server) = find() {
            server.press(button.into());
        }
    });
    let find = server.clone();
    channels.on_pick(move |about, item| {
        if let Some(server) = find() {
            server.pick(about.into(), item.into());
        }
    });
    let find = server.clone();
    channels.on_open_member(move |id| {
        if let Some(server) = find() {
            server.open_member(id.into());
        }
    });
    channels.on_payload(|id| SharedString::from(format!("{DRAGGED}{id}")).into());
    channels.on_is_channel(|data| dragged(&data).is_some());
    channels.on_put(move |data, section, before| {
        if let Some((server, id)) = server().zip(dragged(&data))
            && id != before.as_str()
        {
            let before = (!before.is_empty()).then(|| before.into());
            server.move_channel(id, section.into(), before);
        }
    });
}

fn dragged(data: &DataTransfer) -> Option<String> {
    Some(data.plain_text().ok()?.strip_prefix(DRAGGED)?.to_owned())
}
