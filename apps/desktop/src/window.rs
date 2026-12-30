//! The window, kept the same as what the core shows.

use std::{
    cell::RefCell,
    collections::HashMap,
    rc::Rc,
    sync::{
        Arc,
        atomic::{AtomicBool, Ordering},
    },
    time::Duration,
};

use raindrop_app::{App, Content, Host, Listener, MainPane, RailServer, Screen, Stage as CoreStage, Subscription};
use slint::{ComponentHandle, Model, SharedString, Timer, VecModel, Weak};

use crate::{
    Core, HomeContent, MainWindow, MenuData, PageData, RailData, Stage, chat,
    convert::{list, option, paint},
    miniature, pictures,
    platform::{Desktop, System},
    playback,
    server::{self, OpenServer},
    shown::Shown,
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
    server: Option<OpenServer>,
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
    pub fn open(host: Host, system: Arc<dyn System>) -> Result<Self, slint::PlatformError> {
        let ui = MainWindow::new()?;
        let app = App::start(Arc::new(Desktop::new(ui.as_weak(), &host, system)), host);
        let changes = Arc::new(Changes(AtomicBool::new(false)));
        let state = State {
            _subscriptions: [app.subscribe(changes.clone()), app.subscribe_home(changes.clone())],
            app: app.clone(),
            ui: ui.as_weak(),
            changes,
            open: HashMap::new(),
            pages: Rc::default(),
            dialogs: Rc::default(),
            rail: Vec::new(),
            server: None,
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

    pub fn run(&self) -> Result<(), slint::PlatformError> {
        let done = self.ui.run();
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

    core.set_server_menu(list(app.server_menu().into_iter().map(MenuData::from)));
    let it = app.clone();
    core.on_select_server(move |id| it.clone().select_server(id.into()));
    let it = app.clone();
    core.on_pick_from_server_menu(move |server, item| it.clone().pick_from_server_menu(server.into(), item.into()));
    let it = app.clone();
    core.on_add_server(move || it.clone().add_server());
    let it = app.clone();
    core.on_open_settings(move || it.clone().open_settings());
    let it = app.clone();
    let server = move || match it.home().content {
        Content::Server { view } => Some(view),
        _ => None,
    };
    server::listen(ui, server.clone());
    let chat = move || match server()?.main() {
        MainPane::Chat { chat } => Some(chat),
        _ => None,
    };
    chat::listen(ui, chat.clone());
    pictures::listen(ui, move |id| chat()?.thumbnail(id));
    playback::listen(ui);
    core.on_miniature(|paints, ratio| miniature::draw(paints.iter(), ratio));
    app.set_width(ui.get_room());
    let it = app.clone();
    core.on_resized(move |width| it.set_width(width));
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
