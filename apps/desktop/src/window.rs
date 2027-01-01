//! The window, kept the same as what the core shows.

use std::{
    cell::RefCell,
    collections::{BTreeSet, HashMap},
    rc::Rc,
    sync::{
        Arc,
        atomic::{AtomicBool, Ordering},
    },
    time::Duration,
};

use raindrop_app::{
    App, CallSystem, Content, FullShare, HomeLayout, Host, Listener, MainPane, Preview, RailServer, Row, Screen,
    Stage as CoreStage, Subscription, Viewer,
};
use raindrop_system::OnlyOne;
use slint::{
    ComponentHandle, Model, SharedString, Timer, VecModel, Weak,
    winit_030::{EventResult, WinitWindowAccessor, winit::event::WindowEvent},
};

use crate::{
    Chat, Core, HomeContent, MainWindow, PageData, PaneData, RailData, Stage, chat,
    convert::{list, option, paint, pane_kind, text},
    feeds::{self, Drawn},
    layout, miniature, pictures,
    platform::{Desktop, System},
    playback,
    server::{self, OpenServer},
    shown::Shown,
    tray::{self, InTray},
    voice::{self, Anywhere},
};

pub struct Window {
    ui: MainWindow,
    app: Arc<App>,
    /// Lives as long as the window.
    _state: Rc<RefCell<State>>,
}

/// Everything here belongs to the thread that draws.
struct State {
    app: Arc<App>,
    ui: Weak<MainWindow>,
    changes: Arc<Changes>,
    open: HashMap<u64, Shown>,
    pages: Rc<VecModel<PageData>>,
    dialogs: Rc<VecModel<PageData>>,
    rail: Vec<RailServer>,
    layout: Option<HomeLayout>,
    server: Option<OpenServer>,
    call: Anywhere,
    feeds: Drawn,
    notice: u64,
    _subscriptions: [Arc<Subscription>; 2],
}

thread_local! {
    /// The one window's, for what the core says from its own threads.
    static STATE: RefCell<Option<std::rc::Weak<RefCell<State>>>> = const { RefCell::new(None) };
}

/// Has the window read everything again, once for however many changes there were.
struct Changes(AtomicBool);

impl Listener for Changes {
    fn changed(&self) {
        if self.0.swap(true, Ordering::AcqRel) {
            return;
        }
        // It only fails when the window is gone.
        let _ = slint::invoke_from_event_loop(|| {
            let state = STATE.with_borrow(|state| state.as_ref().and_then(std::rc::Weak::upgrade));
            if let Some(state) = state {
                state.borrow_mut().refresh();
            }
        });
    }
}

impl Window {
    /// `calls` takes the place of the call engine's own cameras and screens, for tests.
    pub fn open(
        host: Host,
        system: Arc<dyn System>,
        calls: Option<Arc<dyn CallSystem>>,
    ) -> Result<Self, slint::PlatformError> {
        let ui = MainWindow::new()?;
        let app = App::start(Arc::new(Desktop::new(ui.as_weak(), &host, system)), calls, host);
        let changes = Arc::new(Changes(AtomicBool::new(false)));
        let state = State {
            _subscriptions: [app.subscribe(changes.clone()), app.subscribe_home(changes.clone())],
            app: app.clone(),
            ui: ui.as_weak(),
            open: HashMap::new(),
            pages: Rc::default(),
            dialogs: Rc::default(),
            rail: Vec::new(),
            layout: None,
            server: None,
            call: Anywhere::new(&ui, &app, changes.clone()),
            feeds: Drawn::new(&ui, app.clone()),
            changes,
            notice: 0,
        };
        ui.set_pages(state.pages.clone().into());
        ui.set_dialogs(state.dialogs.clone().into());
        listen(&ui, &app);
        let state = Rc::new(RefCell::new(state));
        STATE.set(Some(Rc::downgrade(&state)));
        state.borrow_mut().refresh();
        Ok(Self { ui, app, _state: state })
    }

    /// Has the app go on in the tray when its window is closed, and come back when it is opened again.
    pub fn stay(&self, only_one: &OnlyOne) -> Result<InTray, slint::PlatformError> {
        let window = self.ui.as_weak();
        only_one.on_wake(move || {
            let window = window.clone();
            let _ = slint::invoke_from_event_loop(move || tray::bring_back(&window));
        });
        InTray::start(&self.ui, &self.app)
    }

    /// Until the person quits, which closing the window may not be.
    pub fn run(&self) -> Result<(), slint::PlatformError> {
        self.ui.show()?;
        let done = slint::run_event_loop_until_quit();
        let _ = self.ui.hide();
        self.app.leave_call();
        self.app.quit();
        done
    }

    #[cfg(test)]
    pub fn ui(&self) -> &MainWindow {
        &self.ui
    }
}

/// Hands what the person does to the core.
fn listen(ui: &MainWindow, app: &Arc<App>) {
    let core = ui.global::<Core<'_>>();
    let on_page = |act: fn(&Screen, &str, SharedString)| {
        let app = app.clone();
        move |page: SharedString, id: SharedString, text: SharedString| {
            if let Some(screen) = find(&app, &page) {
                act(&screen, &id, text);
            }
        }
    };
    let press = on_page(|screen, id, _| screen.press(id));
    core.on_press(move |page, id| press(page, id, SharedString::new()));
    core.on_write(on_page(|screen, id, text| screen.write(id, text.into())));
    let put_away = on_page(|screen, _, _| screen.put_away());
    core.on_put_away(move |page| put_away(page, SharedString::new(), SharedString::new()));

    let it = app.clone();
    core.on_switch(move |page, id, on| {
        if let Some(screen) = find(&it, &page) {
            screen.switch(&id, on);
        }
    });
    let it = app.clone();
    core.on_choose(move |page, id, place| {
        if let Some(screen) = find(&it, &page)
            && let Ok(place) = usize::try_from(place)
            && let Some(chosen) = option(&screen.page(), &id, place)
        {
            screen.choose(&id, &chosen);
        }
    });

    let it = app.clone();
    core.on_slide(move |page, id, value| {
        if let Some(screen) = find(&it, &page) {
            screen.slide(&id, value.into());
        }
    });

    let it = app.clone();
    core.on_select_server(move |id| it.clone().select_server(id.into()));
    let it = app.clone();
    core.on_pick_from_server_menu(move |server, item| it.clone().pick_from_server_menu(server.into(), item.into()));
    layout::listen(ui, app, find);
    let it = app.clone();
    let server = move || match it.home().content {
        Content::Server { view } => Some(view),
        _ => None,
    };
    server::listen(ui, server.clone());
    let find_voice = server.clone();
    let voice = move || match find_voice()?.main() {
        MainPane::Voice { voice } => Some(voice),
        _ => None,
    };
    let find_server = server.clone();
    voice::listen(ui, app, voice, move |id| {
        if let Some(server) = find_server() {
            server.open_caller(id.into());
        }
    });
    feeds::listen(ui);
    let chat = move || match server()?.main() {
        MainPane::Chat { chat } => Some(chat),
        _ => None,
    };
    let it = app.clone();
    let of_chat = chat.clone();
    let shelves = move || {
        let window = it.window();
        let pages = window.pages.iter().chain(&window.dialogs).map(|screen| screen.page());
        let rows = pages.flat_map(|page| page.sections).flat_map(|section| section.rows);
        let of_pages = rows.filter_map(|row| match row {
            Row::Files { shelf, .. } => Some(shelf),
            _ => None,
        });
        of_pages.chain(of_chat().map(|chat| chat.files())).collect::<Vec<_>>()
    };
    chat::listen(ui, chat, shelves.clone());
    let it = app.clone();
    ui.global::<Chat<'_>>().on_close_viewer(move || it.close_viewer());
    let it = app.clone();
    core.on_show_members(move |shown| it.show_members(shown));
    let thumbnail = move |id: &str| shelves().iter().find_map(|shelf| shelf.thumbnail(id));
    let it = app.clone();
    pictures::listen(ui, thumbnail, move |id| it.picture(id));
    raindrop_system::on_open(open_notification(ui, app));
    let it = app.clone();
    ui.window().on_winit_window_event(move |_, event| {
        if let WindowEvent::Focused(is_focused) = event {
            it.set_in_front(*is_focused);
        }
        EventResult::Propagate
    });
    playback::listen(ui);
    // A release is told its version, and any other build has the workspace's.
    core.set_version(
        option_env!("RAINDROP_VERSION")
            .unwrap_or(env!("CARGO_PKG_VERSION"))
            .into(),
    );
    core.on_miniature(|paints, ratio| miniature::draw(paints.iter(), ratio));
    app.set_width(ui.get_room());
    let it = app.clone();
    core.on_resized(move |width| it.set_width(width));
}

/// Goes to what a notification is about, with the window in front.
fn open_notification(ui: &MainWindow, app: &Arc<App>) -> impl Fn(&str, &str, &str) + Send + Sync + 'static {
    let (ui, app) = (ui.as_weak(), app.clone());
    move |server, channel, message| {
        let _ = ui.upgrade_in_event_loop(|ui| {
            tray::bring_back(&ui.as_weak());
        });
        app.clone()
            .open_notification(server.into(), channel.into(), Some(message.into()));
    }
}

/// The open screen with this id, wherever it is.
fn find(app: &App, id: &str) -> Option<Arc<Screen>> {
    let window = app.window();
    let stage = match window.stage {
        CoreStage::Cover { screen } => Some(screen),
        _ => None,
    };
    let pane = match app.home().content {
        Content::Pane { screen } => Some(screen),
        _ => None,
    };
    let id: u64 = id.parse().ok()?;
    let mut all = window.dialogs.into_iter().chain(window.pages).chain(stage).chain(pane);
    all.find(|screen| screen.id() == id)
}

impl State {
    fn refresh(&mut self) {
        // Before anything is read, so that what changes from here on is read again.
        self.changes.0.store(false, Ordering::Release);
        let Some(ui) = self.ui.upgrade() else {
            return;
        };
        let (window, home) = (self.app.window(), self.app.home());
        paint(&ui, &window.paint);

        let mut seen = Vec::new();
        ui.set_stage(match window.stage {
            CoreStage::Starting => Stage::Starting,
            CoreStage::Cover { screen } => {
                ui.set_cover(self.show(&screen, &mut seen));
                Stage::Cover
            }
            CoreStage::Home => Stage::Home,
        });
        let pages: Vec<_> = window.pages.iter().map(|screen| self.show(screen, &mut seen)).collect();
        take_over(&self.pages, pages);
        let dialogs: Vec<_> = window
            .dialogs
            .iter()
            .map(|screen| self.show(screen, &mut seen))
            .collect();
        take_over(&self.dialogs, dialogs);

        if home.rail != self.rail {
            ui.set_rail(list(home.rail.iter().cloned().map(RailData::from)));
            self.rail = home.rail;
        }
        if self.layout.as_ref() != Some(&home.layout) {
            ui.set_panes(list(home.layout.panes.iter().map(|pane| PaneData {
                kind: pane_kind(pane.kind),
                width: pane.width.unwrap_or_default(),
            })));
            ui.set_is_narrow(home.layout.is_narrow);
            ui.set_has_members_out(home.layout.has_members_out);
            self.layout = Some(home.layout);
        }
        let viewer = window.viewer.unwrap_or(Viewer {
            name: String::new(),
            path: String::new(),
        });
        ui.set_viewer(viewer.path.into());
        ui.set_viewer_name(viewer.name.into());
        ui.set_content(match home.content {
            Content::Waiting => HomeContent::Waiting,
            Content::Pane { screen } => {
                ui.set_pane(self.show(&screen, &mut seen));
                HomeContent::Pane
            }
            Content::Server { view } => {
                if self.server.as_ref().is_none_or(|open| open.view.id() != view.id()) {
                    self.server = Some(OpenServer::new(&ui, view, self.changes.clone()));
                }
                HomeContent::Server
            }
        });
        if ui.get_content() == HomeContent::Server {
            if let Some(server) = &mut self.server {
                server.refresh(&ui);
            }
        } else {
            self.server = None;
        }
        self.call.refresh(&ui, &self.app);
        ui.set_has_full_share(window.full_share.is_some());
        let full = window.full_share.unwrap_or(FullShare {
            feed: None,
            text: String::new(),
        });
        ui.set_full_share_feed(text(full.feed.map(|feed| feed.to_string())));
        ui.set_full_share_text(full.text.into());

        let previews = window.dialogs.iter().filter_map(|screen| {
            let page = self.open.get(&screen.id())?.page();
            let mut rows = page.sections.iter().flat_map(|section| &section.rows);
            rows.find_map(|row| match row {
                Row::Preview {
                    view: Preview::Live { feed, .. },
                } => Some(*feed),
                _ => None,
            })
        });
        let mut feeds: BTreeSet<_> = previews.chain(full.feed).collect();
        if let Some(voice) = self.server.as_ref().and_then(|server| server.voice.as_ref()) {
            feeds.extend(voice.feeds());
        }
        self.feeds.show(feeds);
        self.open.retain(|id, _| seen.contains(id));

        let notice = window.notice.as_ref().map_or(0, |notice| notice.id);
        if notice != self.notice {
            self.notice = notice;
            ui.set_notice(window.notice.map(|notice| notice.text).unwrap_or_default().into());
            let app = self.app.clone();
            Timer::single_shot(Duration::from_secs(4), move || app.notice_seen(notice));
        }
    }

    /// What is on a screen now.
    fn show(&mut self, screen: &Arc<Screen>, seen: &mut Vec<u64>) -> PageData {
        let id = screen.id();
        seen.push(id);
        let shown = self
            .open
            .entry(id)
            .or_insert_with(|| Shown::new(screen.clone(), self.changes.clone()));
        shown.refresh();
        shown.data()
    }
}

/// Makes `model` hold `pages`, leaving alone those that did not change.
fn take_over(model: &VecModel<PageData>, pages: Vec<PageData>) {
    for (place, page) in pages.iter().enumerate() {
        match model.row_data(place) {
            Some(shown) if shown == *page => {}
            Some(_) => model.set_row_data(place, page.clone()),
            None => model.push(page.clone()),
        }
    }
    while model.row_count() > pages.len() {
        model.remove(pages.len());
    }
}
