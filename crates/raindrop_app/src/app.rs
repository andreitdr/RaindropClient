//! The window: what stage the app is at, and the pages and dialogs that are open.

use std::{
    collections::HashMap,
    fmt::Display,
    sync::{
        Arc, LazyLock, OnceLock,
        atomic::{AtomicU64, Ordering},
    },
};

use parking_lot::Mutex;
use raindrop_core::{
    app::Raindrop,
    look,
    servers::{OpenServer, ThisDevice},
    storage::{Keystore, SingleItem},
};
use tokio::{
    runtime::{Handle, Runtime},
    sync::{Notify, oneshot, watch},
    task::AbortHandle,
};

use crate::{
    chat::WatchedDraft,
    home::{Content, Home},
    observe::{Listener, Subscription},
    page::{Button, Page},
    paint::Paint,
    platform::{self, Host, Platform, System, SystemKeystore, SystemStills},
    screen::{Screen, Ui},
    screens,
};

/// Everything but the drawing goes on here.
static RUNTIME: LazyLock<Runtime> = LazyLock::new(|| Runtime::new().expect("threads to work on"));

/// From this width on, settings are beside the list of them.
const SETTINGS_BESIDE: f32 = 840.;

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
    host: Host,
    window: watch::Sender<Window>,
    pub(crate) home: watch::Sender<Home>,
    system_dark: watch::Sender<bool>,
    /// Whether settings fit beside the list of them.
    room: watch::Sender<bool>,
    /// How each open page and dialog is told that the person put it away.
    closers: Mutex<Vec<(u64, oneshot::Sender<()>)>>,
    core: OnceLock<Raindrop>,
    /// The channel each server was left at.
    chosen: watch::Sender<HashMap<String, String>>,
    /// A message to go to once its channel is on the screen.
    jump: watch::Sender<Option<Jump>>,
    /// What is being written, by server and channel.
    drafts: Mutex<HashMap<(String, String), WatchedDraft>>,
    opened: Notify,
    running: OnceLock<AbortHandle>,
}

#[uniffi::export(name = "Client")]
impl App {
    #[uniffi::constructor]
    pub fn start(platform: Arc<dyn Platform>, host: Host) -> Arc<Self> {
        platform::log_to(platform.clone());
        Self::start_on(RUNTIME.handle().clone(), platform, host)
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
        let has_room = width >= SETTINGS_BESIDE;
        self.room
            .send_if_modified(|now| std::mem::replace(now, has_room) != has_room);
    }

    /// The app is back in front.
    pub fn came_to_front(&self) {
        if let Some(core) = self.core.get() {
            core.catch_up();
        }
    }

    /// Ends everything, for when the program does.
    pub fn quit(&self) {
        if let Some(running) = self.running.get() {
            running.abort();
        }
        if let Some(core) = self.core.get() {
            core.shared.files.forget_opened();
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
    pub(crate) fn start_on(runtime: Handle, platform: Arc<dyn Platform>, host: Host) -> Arc<Self> {
        let app = Arc::new(Self {
            runtime,
            platform,
            host,
            window: watch::Sender::new(Window {
                paint: Paint::from(&look::shipped(false)),
                ..Window::default()
            }),
            home: watch::Sender::default(),
            system_dark: watch::Sender::default(),
            room: watch::Sender::default(),
            closers: Mutex::default(),
            core: OnceLock::new(),
            chosen: watch::Sender::default(),
            jump: watch::Sender::default(),
            drafts: Mutex::default(),
            opened: Notify::new(),
            running: OnceLock::new(),
        });
        let (screens, painting) = (screens::run(app.clone()), app.clone().keep_painted());
        let running = app.runtime.spawn(async move { tokio::join!(screens, painting) });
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

    pub(crate) fn watch_window(&self) -> watch::Receiver<Window> {
        self.window.subscribe()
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
        });
        let _ = self.core.set(core.map_err(|error| error.to_string())?);
        self.opened.notify_one();
        Ok(())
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
