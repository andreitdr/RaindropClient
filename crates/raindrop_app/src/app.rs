//! The window: what stage the app is at, and the pages and dialogs that are open.

use std::{
    collections::HashMap,
    fmt::Display,
    sync::{
        Arc, LazyLock, OnceLock,
        atomic::{AtomicU64, Ordering},
    },
    time::Duration,
};

use parking_lot::Mutex;
use raindrop_core::{
    app::Raindrop,
    layout::{self, Arrangement, Layout},
    look,
    members::Picture,
    servers::{OpenServer, ThisDevice},
    storage::{Keystore, SingleItem},
    voice::{CallHost, capture::Capture, engine::MediaEngines, quality::Ceiling},
};
use raindrop_media_api::Pixels;
use tokio::{
    runtime::{Handle, Runtime},
    sync::{Notify, OnceCell, oneshot, watch},
    task::AbortHandle,
};

use crate::{
    chat::WatchedDraft,
    home::{Content, Home, HomeLayout},
    notifications::Front,
    observe::{Listener, Subscription},
    page::{Button, Page},
    paint::{Avatar, Paint},
    platform::{self, Host, Platform, System, SystemCloud, SystemDiscovery, SystemKeystore, SystemStills},
    screen::{Screen, Ui},
    screens,
    shelf::Viewer,
    voice::{Bars, CallSystem, FullShare, Outside, Speaking, SystemCapture, browsers::SystemBrowsers},
};

/// Everything but the drawing goes on here.
static RUNTIME: LazyLock<Runtime> = LazyLock::new(|| Runtime::new().expect("threads to work on"));

/// From this width on, settings are beside the list of them.
const SETTINGS_BESIDE: f32 = 840.;

const TO_HANG_UP: Duration = Duration::from_millis(1500);

/// Tells screens and notices apart.
pub(crate) fn next_id() -> u64 {
    static NEXT: AtomicU64 = AtomicU64::new(1);
    NEXT.fetch_add(1, Ordering::Relaxed)
}

/// What the window shows. Compared by identity: an open page is the same one for as long as it is open.
#[derive(Clone, Default, uniffi::Record)]
#[uniffi(name = "WindowState")]
pub struct Window {
    pub stage: Stage,
    /// Over the stage, the last one on top.
    pub pages: Vec<Arc<Screen>>,
    /// Over all of that, the last one on top.
    pub dialogs: Vec<Arc<Screen>>,
    /// A few words that go by themselves.
    pub notice: Option<Notice>,
    /// A picture as large as the window, over everything.
    pub viewer: Option<Viewer>,
    /// Somebody's screen in the same way: [`App::close_full_share`].
    pub full_share: Option<FullShare>,
    pub paint: Paint,
}

#[derive(Clone, Default, uniffi::Enum)]
pub enum Stage {
    #[default]
    Starting,
    /// Something comes before the app can be used: who the person is, or that it is them.
    Cover { screen: Arc<Screen> },
    /// The main view.
    Home,
}

#[derive(Clone, Debug, PartialEq, uniffi::Record)]
pub struct Notice {
    pub id: u64,
    pub text: String,
}

/// The app, from the moment it starts. There is one.
#[derive(uniffi::Object)]
#[uniffi(name = "Client")]
pub struct App {
    runtime: Handle,
    platform: Arc<dyn Platform>,
    /// `None` where the call engine does all of it.
    call_system: Option<Arc<dyn CallSystem>>,
    host: Host,
    pub(crate) window: watch::Sender<Window>,
    pub(crate) home: watch::Sender<Home>,
    system_dark: watch::Sender<bool>,
    /// Whether settings fit beside the list of them.
    room: watch::Sender<bool>,
    /// Whether the panes that the layout arranges are beside each other.
    room_for_panes: watch::Sender<bool>,
    /// How wide the window is.
    width: Mutex<f32>,
    /// Whether the person asked for the member list where there is no room for it.
    members_wanted: watch::Sender<bool>,
    arrangement: watch::Sender<Arrangement>,
    front: watch::Sender<bool>,
    /// A phone's app that the system may stop.
    background: watch::Sender<bool>,
    /// The server and channel whose newest messages the person is looking at.
    reading: watch::Sender<Option<(String, String)>>,
    /// Members' pictures, by the names that avatars have for them.
    pictures: Mutex<HashMap<String, Arc<[u8]>>>,
    /// Counts how often the system gave another address for pushes.
    push_tokens: watch::Sender<u64>,
    /// Whether notifications may be shown, once that was asked.
    may_notify: OnceCell<bool>,
    /// How each open page and dialog is told that the person put it away.
    closers: Mutex<Vec<(u64, oneshot::Sender<()>)>>,
    core: OnceLock<Raindrop>,
    /// The channel each server was left at.
    chosen: watch::Sender<HashMap<String, String>>,
    /// A message to go to once its channel is on the screen.
    jump: watch::Sender<Option<Jump>>,
    /// What is being written, by server and channel.
    drafts: Mutex<HashMap<(String, String), WatchedDraft>>,
    /// What surrounds the conversation.
    pub(crate) bars: watch::Sender<Bars>,
    pub(crate) outside: watch::Sender<Outside>,
    pub(crate) speaking: watch::Sender<Speaking>,
    opened: Notify,
    running: OnceLock<AbortHandle>,
}

#[uniffi::export(name = "Client")]
impl App {
    /// Windows and Linux have no `calls`.
    #[uniffi::constructor]
    pub fn start(platform: Arc<dyn Platform>, calls: Option<Arc<dyn CallSystem>>, host: Host) -> Arc<Self> {
        platform::log_to(platform.clone());
        Self::start_on(RUNTIME.handle().clone(), platform, calls, host)
    }

    pub fn window(&self) -> Window {
        self.window.borrow().clone()
    }

    pub fn subscribe(&self, listener: Arc<dyn Listener>) -> Arc<Subscription> {
        Subscription::start(&self.runtime, self.window.subscribe(), listener)
    }

    /// Whether the system is in its dark appearance, now and whenever that changes.
    pub fn set_system_dark(&self, dark: bool) {
        self.system_dark
            .send_if_modified(|now| std::mem::replace(now, dark) != dark);
    }

    /// How wide the window is, in the system's own units, now and whenever that changes.
    pub fn set_width(&self, width: f32) {
        *self.width.lock() = width;
        self.arrange();
        let has_room = width >= SETTINGS_BESIDE;
        self.room
            .send_if_modified(|now| std::mem::replace(now, has_room) != has_room);
        let is_wide = f64::from(width) >= layout::NARROW;
        self.room_for_panes
            .send_if_modified(|now| std::mem::replace(now, is_wide) != is_wide);
    }

    /// Whether the person can see the app, and it is the one they use. To be told whenever that changes.
    pub fn set_in_front(&self, in_front: bool) {
        let was = self.front.send_replace(in_front);
        // A computer goes on hearing everything. A phone may have stopped the app meanwhile.
        if in_front
            && !was
            && matches!(self.host.system, System::Ios | System::Android)
            && let Some(core) = self.core.get()
        {
            core.catch_up();
        }
    }

    /// Phones: whether the app is in the background, where the system may stop it at any moment. A moment under one of
    /// the system's own sheets is not that.
    pub fn set_in_background(&self, in_background: bool) {
        self.background.send_replace(in_background);
    }

    /// Shows the member list where there is no room for it beside the conversation, or puts it away.
    pub fn show_members(&self, wanted: bool) {
        let is_new = self
            .members_wanted
            .send_if_modified(|before| std::mem::replace(before, wanted) != wanted);
        if is_new {
            self.arrange();
        }
    }

    /// The picture that an [`Avatar`] names, a JPEG.
    pub fn picture(&self, id: &str) -> Option<Vec<u8>> {
        self.pictures.lock().get(id).map(|jpeg| jpeg.to_vec())
    }

    pub fn close_viewer(&self) {
        self.look_at(None);
    }

    /// Hangs up, for when the program ends. A server that cannot be reached holds that up for a moment at most.
    pub fn leave_call(&self) {
        if let Some(core) = self.core.get() {
            self.runtime.block_on(core.calls.leave_within(TO_HANG_UP));
        }
    }

    /// Ends everything, for when the program does.
    pub fn quit(&self) {
        if let Some(running) = self.running.get() {
            running.abort();
        }
        if let Some(core) = self.core.get() {
            core.quit();
        }
    }

    /// The notice was there long enough.
    pub fn notice_seen(&self, id: u64) {
        self.window.send_if_modified(|window| {
            let is_shown = window.notice.as_ref().is_some_and(|notice| notice.id == id);
            if is_shown {
                window.notice = None;
            }
            is_shown
        });
    }
}

pub(crate) struct Jump {
    server: String,
    channel: String,
    message: String,
}

/// Where a screen is shown.
#[derive(Clone, Copy, PartialEq, Eq)]
pub(crate) enum Layer {
    Cover,
    /// In the place of a server's conversation.
    Pane,
    Page,
    Dialog,
}

impl App {
    pub(crate) fn start_on(
        runtime: Handle,
        platform: Arc<dyn Platform>,
        call_system: Option<Arc<dyn CallSystem>>,
        host: Host,
    ) -> Arc<Self> {
        let app = Arc::new(Self {
            runtime,
            platform,
            call_system,
            host,
            window: watch::Sender::new(Window {
                paint: Paint::from(&look::shipped(false)),
                ..Window::default()
            }),
            home: watch::Sender::default(),
            system_dark: watch::Sender::default(),
            room: watch::Sender::default(),
            room_for_panes: watch::Sender::default(),
            width: Mutex::default(),
            members_wanted: watch::Sender::default(),
            arrangement: watch::Sender::new(Layout::default().arrange(0., false)),
            front: watch::Sender::new(true),
            background: watch::Sender::default(),
            reading: watch::Sender::default(),
            pictures: Mutex::default(),
            push_tokens: watch::Sender::default(),
            may_notify: OnceCell::new(),
            closers: Mutex::default(),
            core: OnceLock::new(),
            chosen: watch::Sender::default(),
            jump: watch::Sender::default(),
            drafts: Mutex::default(),
            bars: watch::Sender::default(),
            outside: watch::Sender::default(),
            speaking: watch::Sender::default(),
            opened: Notify::new(),
            running: OnceLock::new(),
        });
        let (screens, painting) = (screens::run(app.clone()), app.clone().keep_painted());
        let (arranging, syncing) = (app.clone().keep_arranged(), app.clone().keep_syncing());
        let running = app
            .runtime
            .spawn(async move { tokio::join!(screens, painting, arranging, syncing) });
        let _ = app.running.set(running.abort_handle());
        app
    }

    /// Does something that waits for the disk, the keystore or a slow key derivation.
    pub(crate) async fn blocking<T: Send + 'static>(
        self: &Arc<Self>,
        work: impl FnOnce(&Self) -> T + Send + 'static,
    ) -> T {
        let app = self.clone();
        let done = self.runtime.spawn_blocking(move || work(&app));
        done.await
            .unwrap_or_else(|error| std::panic::resume_unwind(error.into_panic()))
    }

    /// Does something that has to be finished once it has begun, even when the screen that began it is closed.
    pub(crate) async fn through<T: Send + 'static>(&self, work: impl Future<Output = T> + Send + 'static) -> T {
        let done = self.runtime.spawn(work);
        done.await
            .unwrap_or_else(|error| std::panic::resume_unwind(error.into_panic()))
    }

    pub(crate) fn has_room_beside(&self) -> bool {
        *self.room.borrow()
    }

    pub(crate) fn room(&self) -> watch::Receiver<bool> {
        self.room.subscribe()
    }

    pub(crate) fn is_system_dark(&self) -> bool {
        *self.system_dark.borrow()
    }

    pub(crate) fn has_room_for_panes(&self) -> bool {
        *self.room_for_panes.borrow()
    }

    pub(crate) fn room_for_panes(&self) -> watch::Receiver<bool> {
        self.room_for_panes.subscribe()
    }

    pub(crate) fn watch_window(&self) -> watch::Receiver<Window> {
        self.window.subscribe()
    }

    pub(crate) fn front(&self) -> Front {
        self.front.subscribe()
    }

    /// Whether the person sees the main view, whatever small thing is asked over it.
    pub(crate) fn is_looked_at(&self) -> bool {
        let window = self.window.borrow();
        *self.front.borrow()
            && matches!(window.stage, Stage::Home)
            && window.pages.is_empty()
            && window.viewer.is_none()
    }

    pub(crate) fn reading(&self) -> &watch::Sender<Option<(String, String)>> {
        &self.reading
    }

    pub(crate) fn push_tokens(&self) -> &watch::Sender<u64> {
        &self.push_tokens
    }

    pub(crate) fn may_notify(&self) -> &OnceCell<bool> {
        &self.may_notify
    }

    pub(crate) fn look_at(&self, viewer: Option<Viewer>) {
        self.window.send_if_modified(|window| {
            let changed = window.viewer != viewer;
            window.viewer = viewer;
            changed
        });
    }

    /// Goes back to the main view.
    pub(crate) fn close_pages(&self) {
        let window = self.window.borrow().clone();
        for screen in window.dialogs.iter().chain(&window.pages) {
            self.close(screen.id());
        }
        self.look_at(None);
    }

    pub(crate) fn arrangement(&self) -> watch::Receiver<Arrangement> {
        self.arrangement.subscribe()
    }

    pub(crate) fn background(&self) -> watch::Receiver<bool> {
        self.background.subscribe()
    }

    /// The most that this device can share at.
    pub(crate) fn ceiling(&self) -> Ceiling {
        match self.host.system {
            // What its screen gives.
            System::Ios => Ceiling::of(0, 30),
            _ => Ceiling::NONE,
        }
    }

    pub(crate) fn layout(&self) -> Layout {
        self.core
            .get()
            .map(|core| core.shared.layouts.current())
            .unwrap_or_default()
    }

    /// Which panes the main view has, as the window and the person's layout have it.
    fn arrange(&self) {
        let (width, wanted) = (f64::from(*self.width.lock()), *self.members_wanted.borrow());
        let arrangement = self.layout().arrange(width, wanted);
        let is_new = self.arrangement.send_if_modified(|now| {
            let is_new = *now != arrangement;
            now.clone_from(&arrangement);
            is_new
        });
        let layout = HomeLayout::new(&arrangement, wanted);
        self.home.send_if_modified(|home| {
            let is_other = is_new || home.layout != layout;
            home.layout = layout;
            is_other
        });
    }

    async fn keep_arranged(self: Arc<Self>) {
        let mut window = self.window.subscribe();
        let _ = window.wait_for(|window| !matches!(window.stage, Stage::Starting)).await;
        let Some(core) = self.core.get() else {
            return;
        };
        let mut layouts = core.shared.layouts.watch();
        loop {
            layouts.borrow_and_update();
            self.arrange();
            if layouts.changed().await.is_err() {
                return;
            }
        }
    }

    /// A phone's app that is in the background does not meet the person's other devices.
    async fn keep_syncing(self: Arc<Self>) {
        let (mut window, mut background) = (self.window.subscribe(), self.background.subscribe());
        let _ = window.wait_for(|window| !matches!(window.stage, Stage::Starting)).await;
        let Some(core) = self.core.get() else {
            return;
        };
        loop {
            core.shared.sync.set_in_front(!*background.borrow_and_update());
            if background.changed().await.is_err() {
                return;
            }
        }
    }

    /// Whether the member list is only there when it is asked for.
    pub(crate) fn has_members_folded(&self) -> bool {
        self.arrangement.borrow().members_folded
    }

    pub(crate) fn turn_members(&self) {
        let is_shown = *self.members_wanted.borrow();
        self.show_members(!is_shown);
    }

    /// What stands for a member: their picture, if this device can open it.
    pub(crate) fn avatar(&self, open: &OpenServer, member: &str, name: &str) -> Avatar {
        let profile = open.profiles().and_then(|profiles| profiles.get(member));
        self.avatar_with(
            member,
            name,
            profile.as_ref().and_then(|profile| profile.picture.as_ref()),
        )
    }

    pub(crate) fn avatar_with(&self, member: &str, name: &str, picture: Option<&Picture>) -> Avatar {
        let picture = picture.map(|picture| {
            let mut pictures = self.pictures.lock();
            pictures
                .entry(picture.id.clone())
                .or_insert_with(|| picture.jpeg.clone());
            picture.id.clone()
        });
        Avatar {
            picture,
            ..Avatar::of(member, name)
        }
    }

    /// Whether the main view is in front, with nothing over it.
    pub(crate) fn is_clear(&self) -> bool {
        let window = self.window.borrow();
        matches!(window.stage, Stage::Home) && window.pages.is_empty() && window.dialogs.is_empty()
    }

    pub(crate) fn runtime(&self) -> &Handle {
        &self.runtime
    }

    pub(crate) fn platform(&self) -> &Arc<dyn Platform> {
        &self.platform
    }

    pub(crate) fn host(&self) -> &Host {
        &self.host
    }

    /// There from the moment the identity could be read, which is before any other screen.
    pub(crate) fn core(&self) -> &Raindrop {
        self.core.get().expect("the app has started")
    }

    pub(crate) fn open_servers(&self) -> Vec<Arc<OpenServer>> {
        let servers = self.core().servers();
        let servers = servers.borrow();
        servers.values().filter_map(|server| server.open()).collect()
    }

    /// Opens what this device keeps. Waits for the disk and the keystore.
    pub(crate) fn open_core(&self) -> Result<(), String> {
        let _on_it = self.runtime.enter();
        let system = self.host.system;
        let device = ThisDevice {
            platform: system.id().into(),
            name: self.host.name.clone().unwrap_or_else(|| system.device().into()),
        };
        let secrets = SystemKeystore(self.platform.clone());
        let keystore: Arc<dyn Keystore> = match system {
            System::Macos => Arc::new(SingleItem::new(secrets)),
            _ => Arc::new(secrets),
        };
        let core = Raindrop::start(raindrop_core::app::Host {
            folder: self.host.folder.clone().into(),
            cache: self.host.cache.clone().into(),
            keystore,
            device,
            stills: Arc::new(SystemStills(self.platform.clone())),
            discovery: Arc::new(SystemDiscovery(self.platform.clone())),
            // A Mac app that nobody at Apple signed has only the login keychain, which iCloud does not carry.
            cloud: match system {
                System::Ios | System::Android => Some(Arc::new(SystemCloud(self.platform.clone()))),
                System::Macos | System::Windows | System::Linux => None,
            },
            calls: CallHost {
                engines: Arc::new(MediaEngines),
                capture: self
                    .call_system
                    .clone()
                    .map(|system| Arc::new(SystemCapture(system)) as Arc<dyn Capture>),
                browsers: Arc::new(self.browsers()),
                pixels: match system {
                    System::Ios | System::Macos => Pixels::Nv12,
                    System::Android | System::Windows | System::Linux => Pixels::Rgba,
                },
                ceiling: self.ceiling(),
                is_silent: self.host.is_silent,
            },
        });
        let _ = self.core.set(core.map_err(|error| error.to_string())?);
        self.opened.notify_one();
        Ok(())
    }

    pub(crate) fn browsers(&self) -> SystemBrowsers {
        SystemBrowsers(self.call_system.clone())
    }

    pub(crate) fn chosen_channels(&self) -> watch::Receiver<HashMap<String, String>> {
        self.chosen.subscribe()
    }

    /// The channel that the person last opened on a server, since the app started.
    pub(crate) fn chosen_channel(&self, server: &str) -> Option<String> {
        self.chosen.borrow().get(server).cloned()
    }

    pub(crate) fn choose_channel(&self, server: &str, channel: String) {
        self.chosen.send_if_modified(|chosen| {
            let before = chosen.insert(server.to_owned(), channel.clone());
            before.as_ref() != Some(&channel)
        });
    }

    /// Opens a channel of the server that is shown, at a message.
    pub(crate) fn go_to(&self, server: &str, channel: &str, message: String) {
        self.jump.send_replace(Some(Jump {
            server: server.to_owned(),
            channel: channel.to_owned(),
            message,
        }));
        self.choose_channel(server, channel.to_owned());
    }

    pub(crate) fn jumps(&self) -> watch::Receiver<Option<Jump>> {
        self.jump.subscribe()
    }

    /// The message to go to in this channel, once.
    pub(crate) fn take_jump(&self, server: &str, channel: &str) -> Option<String> {
        let mut taken = None;
        self.jump.send_if_modified(|jump| {
            taken = jump.take_if(|jump| jump.server == server && jump.channel == channel);
            false
        });
        taken.map(|jump| jump.message)
    }

    pub(crate) fn draft(&self, server: &str, channel: &str) -> WatchedDraft {
        let place = (server.to_owned(), channel.to_owned());
        self.drafts.lock().entry(place).or_default().clone()
    }

    /// Keeps the colours those of the theme that is chosen.
    async fn keep_painted(self: Arc<Self>) {
        let mut dark = self.system_dark.subscribe();
        loop {
            let is_dark = *dark.borrow_and_update();
            let mut themes = self.core.get().map(|core| core.shared.themes.watch());
            let theme = match self.core.get() {
                Some(core) => core.shared.themes.active(is_dark),
                None => look::shipped(is_dark),
            };
            let paint = Paint::from(&theme);
            self.window
                .send_if_modified(|window| std::mem::replace(&mut window.paint, paint) != paint);
            tokio::select! {
                _ = dark.changed() => {}
                () = async {
                    match &mut themes {
                        Some(themes) => drop(themes.changed().await),
                        None => self.opened.notified().await,
                    }
                } => {}
            }
        }
    }

    pub(crate) fn go_home(&self) {
        self.window.send_modify(|window| window.stage = Stage::Home);
    }

    /// Shows a screen until its function ends, and returns what it ended with, or `None` when the person put it away.
    /// It also goes when this is dropped, so nothing outlives the screen it was opened from.
    pub(crate) async fn show<T, F: Future<Output = T>>(
        self: &Arc<Self>,
        layer: Layer,
        run: impl FnOnce(Ui) -> F,
    ) -> Option<T> {
        let ui = Ui::new(self.clone());
        let (closer, closed) = oneshot::channel();
        let screen = ui.screen();
        let _shown = Shown {
            app: self.clone(),
            id: screen.id(),
        };
        if matches!(layer, Layer::Page | Layer::Dialog) {
            self.closers.lock().push((screen.id(), closer));
        }
        match layer {
            Layer::Cover => self.window.send_modify(|window| window.stage = Stage::Cover { screen }),
            Layer::Pane => self.show_content(Content::Pane { screen }),
            Layer::Page => self.window.send_modify(|window| window.pages.push(screen)),
            Layer::Dialog => self.window.send_modify(|window| window.dialogs.push(screen)),
        }
        tokio::select! {
            done = run(ui) => Some(done),
            Ok(()) = closed => None,
        }
    }

    pub(crate) async fn page<T, F: Future<Output = T>>(self: &Arc<Self>, run: impl FnOnce(Ui) -> F) -> Option<T> {
        self.show(Layer::Page, run).await
    }

    pub(crate) async fn dialog<T, F: Future<Output = T>>(self: &Arc<Self>, run: impl FnOnce(Ui) -> F) -> Option<T> {
        self.show(Layer::Dialog, run).await
    }

    /// Asks before something is done. `yes` is the button that does it.
    pub(crate) async fn confirm(self: &Arc<Self>, title: &str, text: &str, yes: Button) -> bool {
        let page = Page::question(title)
            .text(text)
            .action(yes.clone())
            .action(Button::cancel());
        let answer = self.dialog(|mut ui| async move { ui.ask(page).await });
        answer.await.is_some_and(|pressed| pressed == yes.id)
    }

    /// Shows that something is under way, over everything, until `work` is done.
    pub(crate) async fn wait<T>(self: &Arc<Self>, text: &str, work: impl Future<Output = T>) -> T {
        let page = Page::dialog("").waiting(text).stays();
        let showing = self.dialog(|ui| async move {
            ui.show(page);
            std::future::pending::<()>().await;
        });
        let showing = async {
            showing.await;
            // Whatever closed it, the work goes on.
            std::future::pending().await
        };
        tokio::select! {
            done = work => done,
            never = showing => never,
        }
    }

    /// Says something that takes more than a glance, until the person has seen it.
    pub(crate) async fn tell(self: &Arc<Self>, title: &str, paragraphs: impl IntoIterator<Item = String>) {
        let page = paragraphs.into_iter().fold(Page::question(title), Page::text);
        let page = page.action(Button::main("ok", "OK"));
        self.dialog(|mut ui| async move { ui.ask(page).await }).await;
    }

    /// Says why something did not work, if it did not.
    pub(crate) fn report<T, E: Display>(&self, done: Result<T, E>) -> Option<T> {
        done.map_err(|error| self.say(error.to_string())).ok()
    }

    pub(crate) fn say(&self, text: impl Into<String>) {
        let text = text.into();
        let notice = Notice { id: next_id(), text };
        self.window.send_modify(|window| window.notice = Some(notice));
    }

    pub(crate) fn close(&self, id: u64) {
        let mut closers = self.closers.lock();
        if let Some(place) = closers.iter().position(|(open, _)| *open == id) {
            let _ = closers.remove(place).1.send(());
        }
    }
}

struct Shown {
    app: Arc<App>,
    id: u64,
}

impl Drop for Shown {
    fn drop(&mut self) {
        self.app.closers.lock().retain(|(id, _)| *id != self.id);
        // What it took the place of is put back by whoever shows what comes next, so that nothing flashes in between.
        self.app.window.send_if_modified(|window| {
            let before = window.pages.len() + window.dialogs.len();
            window.pages.retain(|screen| screen.id() != self.id);
            window.dialogs.retain(|screen| screen.id() != self.id);
            before != window.pages.len() + window.dialogs.len()
        });
    }
}
