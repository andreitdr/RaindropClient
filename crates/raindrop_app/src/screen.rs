//! Runs one screen. A screen is a function that shows a page, waits for what the person does and goes on from there, so
//! what happens in order is written in order. Closing the screen drops the function where it waits.

use std::{
    collections::HashMap,
    ops::Deref,
    sync::{
        Arc,
        atomic::{AtomicBool, Ordering},
    },
};

use parking_lot::Mutex;
use tokio::sync::{mpsc, watch};

use crate::{
    app::{App, next_id},
    observe::{Listener, Subscription},
    page::{Page, Row},
    screens::LayoutDrop,
};

/// A page that is there, as a UI sees it.
#[derive(uniffi::Object)]
pub struct Screen {
    id: u64,
    page: watch::Sender<Page>,
    typed: Mutex<Typed>,
    /// Whether a button counts now. The second press of a double click does not.
    listening: AtomicBool,
    acts: mpsc::UnboundedSender<Act>,
    app: Arc<App>,
}

#[derive(Default)]
struct Typed {
    texts: HashMap<String, String>,
    /// How often each field was started over.
    versions: HashMap<String, u32>,
    problems: HashMap<String, String>,
}

/// What the person did.
#[derive(Clone, Debug, PartialEq)]
pub(crate) enum Act {
    Pressed(String),
    Wrote(String),
    Switched(String, bool),
    Slid(String, f64),
    Chose(String, String),
    Dropped(String, LayoutDrop),
}

#[uniffi::export]
impl Screen {
    /// Its own for as long as the app runs.
    pub fn id(&self) -> u64 {
        self.id
    }

    pub fn page(&self) -> Page {
        self.page.borrow().clone()
    }

    pub fn subscribe(&self, listener: Arc<dyn Listener>) -> Arc<Subscription> {
        Subscription::start(self.app.runtime(), self.page.subscribe(), listener)
    }

    /// A button, a link or an entry of a menu.
    pub fn press(&self, id: &str) {
        if self.listening.swap(false, Ordering::Relaxed) {
            self.act(Act::Pressed(id.into()));
        }
    }

    /// What a field holds now.
    pub fn write(&self, id: &str, text: String) {
        let mut typed = self.typed.lock();
        typed.problems.remove(id);
        typed.texts.insert(id.into(), text);
        drop(typed);
        self.act(Act::Wrote(id.into()));
    }

    pub fn switch(&self, id: &str, on: bool) {
        self.act(Act::Switched(id.into(), on));
    }

    /// Where a slider is now, also while it is being moved.
    pub fn slide(&self, id: &str, value: f64) {
        self.act(Act::Slid(id.into(), value));
    }

    pub fn choose(&self, id: &str, option: &str) {
        self.act(Act::Chose(id.into(), option.into()));
    }

    /// Something was dragged somewhere in the layout editor.
    pub fn drop_onto(&self, drag: String, onto: LayoutDrop) {
        self.act(Act::Dropped(drag, onto));
    }

    /// The person goes back, or puts a dialog away.
    pub fn put_away(&self) {
        let (stays, back) = {
            let page = self.page.borrow();
            (page.stays, page.back.clone())
        };
        match back.filter(|_| stays) {
            Some(back) => self.press(&back),
            None if stays => {}
            None => self.app.close(self.id),
        }
    }
}

impl Screen {
    /// Whether it waits for the person.
    #[cfg(test)]
    pub(crate) fn is_waiting(&self) -> bool {
        self.listening.load(Ordering::Relaxed) && !self.page.borrow().busy
    }

    fn act(&self, act: Act) {
        if !self.page.borrow().busy || matches!(&act, Act::Wrote(_)) {
            // Nobody listens any more once it is closed.
            let _ = self.acts.send(act);
        }
    }

    fn show(&self, mut page: Page) {
        let mut typed = self.typed.lock();
        for row in page.sections.iter_mut().flat_map(|section| &mut section.rows) {
            if let Row::Field { field } | Row::Color { field, .. } = row {
                field.version = typed.versions.get(&field.id).copied().unwrap_or_default();
                if let Some(problem) = typed.problems.get(&field.id) {
                    field.problem = Some(problem.clone());
                }
                let text = typed.texts.entry(field.id.clone());
                field.value.clone_from(text.or_insert_with(|| field.value.clone()));
            }
        }
        drop(typed);
        self.page.send_if_modified(|shown| {
            let changed = *shown != page;
            *shown = page;
            changed
        });
    }
}

/// What a screen's function has in hand.
pub(crate) struct Ui {
    screen: Arc<Screen>,
    acts: mpsc::UnboundedReceiver<Act>,
}

impl Deref for Ui {
    type Target = Arc<App>;

    fn deref(&self) -> &Arc<App> {
        &self.screen.app
    }
}

impl Ui {
    pub fn new(app: Arc<App>) -> Self {
        let (sender, acts) = mpsc::unbounded_channel();
        let screen = Screen {
            id: next_id(),
            page: watch::Sender::new(Page {
                busy: true,
                ..Page::default()
            }),
            typed: Mutex::default(),
            listening: AtomicBool::default(),
            acts: sender,
            app,
        };
        Self {
            screen: Arc::new(screen),
            acts,
        }
    }

    pub fn screen(&self) -> Arc<Screen> {
        self.screen.clone()
    }

    pub fn app(&self) -> Arc<App> {
        self.screen.app.clone()
    }

    pub fn show(&self, page: Page) {
        self.screen.show(page);
    }

    /// Waits for anything the person does.
    pub async fn act(&mut self) -> Act {
        // Not while a press waits behind what was typed before it: another one would count as well.
        if !self.screen.listening.load(Ordering::Relaxed) && self.acts.is_empty() {
            self.screen.listening.store(true, Ordering::Relaxed);
        }
        match self.acts.recv().await {
            Some(act) => act,
            // The screen itself holds the other end.
            None => std::future::pending().await,
        }
    }

    /// Waits for a button, whatever is typed meanwhile.
    pub async fn pressed(&mut self) -> String {
        loop {
            if let Act::Pressed(id) = self.act().await {
                return id;
            }
        }
    }

    /// Shows `page` and waits for a button.
    pub async fn ask(&mut self, page: Page) -> String {
        self.show(page);
        self.pressed().await
    }

    /// Does something with the page busy. Whatever is pressed meanwhile counts for nothing.
    pub async fn work<T>(&mut self, work: impl Future<Output = T>) -> T {
        self.screen.page.send_modify(|page| page.busy = true);
        let done = work.await;
        while self.acts.try_recv().is_ok() {}
        self.screen.page.send_modify(|page| page.busy = false);
        done
    }

    /// What a field holds, without the space around it.
    pub fn typed(&self, id: &str) -> String {
        let typed = self.screen.typed.lock();
        typed
            .texts
            .get(id)
            .map(|text| text.trim().to_owned())
            .unwrap_or_default()
    }

    /// Exactly what a field holds, for a secret.
    pub fn typed_exactly(&self, id: &str) -> String {
        self.screen.typed.lock().texts.get(id).cloned().unwrap_or_default()
    }

    /// Empties a field.
    pub fn clear(&self, id: &str) {
        let mut typed = self.screen.typed.lock();
        typed.texts.insert(id.into(), String::new());
        typed.problems.remove(id);
        *typed.versions.entry(id.into()).or_default() += 1;
    }

    /// Says what is wrong with a field, until it is changed. Shown with the next page.
    pub fn complain(&self, id: &str, problem: &str) {
        self.screen.typed.lock().problems.insert(id.into(), problem.into());
    }

    /// Whether all of these are filled in. Each that is not says so.
    pub fn filled(&self, ids: &[&str]) -> bool {
        let empty: Vec<_> = ids.iter().filter(|id| self.typed(id).is_empty()).collect();
        for id in &empty {
            self.complain(id, "Required");
        }
        empty.is_empty()
    }
}
