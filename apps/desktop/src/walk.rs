//! The app used as a person would, by what a screen reader finds in it, against a real server.
//!
//! With `RAINDROP_PICTURES` set to a folder, each step leaves a picture of the window there.

use std::{
    cell::{Cell, RefCell},
    path::PathBuf,
    sync::{
        Arc,
        atomic::{AtomicBool, Ordering::Relaxed},
    },
    time::{Duration, SystemTime},
};

use i_slint_backend_testing::{AccessibleRole, ElementHandle, ElementQuery, TestingBackend, TestingBackendOptions};
use parking_lot::Mutex;
use raindrop_app::{
    CallFilm, CallSystem, CameraWish, Host, PictureFormat, PicturePlane, PlatformError, ScreenBegun, ScreenWish,
    System, SystemBrowser, SystemCamera, SystemScreen, WithoutSound,
};
use raindrop_company::{ANOTHER_KEY, Company, GOOD_NIGHT, LAST_WORDS, LINES, OtherDevice, STORY, Scene, Teller};
use raindrop_core::identity::authenticator;
use raindrop_media_api::Size;
use raindrop_testing::{SOON, secret_of};
use slint::{
    ComponentHandle, LogicalPosition, LogicalSize, Model, SharedString,
    platform::{Key, PointerEventButton, WindowEvent},
};

use crate::{Core, DraftPaneData, Layouts, MainWindow, platform::FakeSystem, window::Window};

struct Walk {
    ui: MainWindow,
    pictures: Option<PathBuf>,
    step: Cell<usize>,
    /// What the pointer is kept over.
    pointer_on: RefCell<Option<String>>,
}

/// A turn of the event loop.
async fn pause() {
    let (tell, told) = tokio::sync::oneshot::channel();
    slint::Timer::single_shot(Duration::from_millis(10), move || {
        let _ = tell.send(());
    });
    let _ = told.await;
}

/// Somebody looks at what there is.
async fn pause_for(time: Duration) {
    let started = std::time::Instant::now();
    while started.elapsed() < time {
        pause().await;
    }
}

impl Walk {
    fn all(&self) -> Vec<ElementHandle> {
        ElementQuery::from_root(&self.ui).find_all()
    }

    /// Waits for an element that `is_it`, and says what there was if it never comes.
    async fn finds(&self, what: &str, is_it: impl Fn(&ElementHandle) -> bool) -> ElementHandle {
        let started = std::time::Instant::now();
        loop {
            if let Some(found) = self.all().into_iter().rfind(&is_it) {
                return found;
            }
            self.follows();
            if started.elapsed() > SOON {
                self.picture("lost");
                let labels: Vec<_> = self
                    .all()
                    .iter()
                    .filter_map(|element| element.accessible_label())
                    .collect();
                panic!("nothing says {what:?}, but {labels:#?}");
            }
            pause().await;
        }
    }

    async fn sees(&self, text: &str) -> ElementHandle {
        self.finds(text, |element| {
            element.accessible_label().is_some_and(|label| label.contains(text))
        })
        .await
    }

    async fn is_gone(&self, text: &str) {
        let started = std::time::Instant::now();
        while self.is_there(text) {
            assert!(started.elapsed() < SOON, "{text:?} is still there");
            pause().await;
        }
    }

    fn is_there(&self, text: &str) -> bool {
        let says = |element: &ElementHandle| element.accessible_label().is_some_and(|label| label == text);
        self.all().iter().any(says)
    }

    /// Writes a message, once the last one is on its way.
    async fn says(&self, field: &str, text: &str) {
        self.types(field, text).await;
        self.finds("a way to send", |element| {
            element.accessible_label().is_some_and(|label| label == "Send")
                && element.accessible_enabled() == Some(true)
        })
        .await;
        self.key(Key::Return.into());
    }

    /// The names of everything with this role, from top to bottom.
    fn labels(&self, role: AccessibleRole) -> Vec<String> {
        let found = ElementQuery::from_root(&self.ui).match_accessible_role(role).find_all();
        found
            .iter()
            .filter_map(|element| element.accessible_label())
            .map(String::from)
            .collect()
    }

    /// The 24 words, each after its number.
    fn words(&self) -> Vec<String> {
        let texts = self.labels(AccessibleRole::Text);
        let word = |number: usize| {
            let place = texts.iter().position(|text| *text == number.to_string());
            texts[place.expect("the number") + 1].clone()
        };
        (1..=24).map(word).collect()
    }

    async fn presses(&self, label: &str) {
        let is_it = |element: &ElementHandle| {
            matches!(
                element.accessible_role(),
                Some(AccessibleRole::Button | AccessibleRole::RadioButton)
            ) && element.accessible_label().is_some_and(|it| it == label)
                && element.accessible_enabled() != Some(false)
        };
        self.finds(label, is_it).await.invoke_accessible_default_action();
        pause().await;
    }

    /// Opens a channel, whose name in the list also says whether something is unread there.
    async fn opens(&self, channel: &str) {
        let unread = format!("{channel}, unread");
        let is_it = |element: &ElementHandle| {
            element.accessible_role() == Some(AccessibleRole::Button)
                && element
                    .accessible_label()
                    .is_some_and(|it| it == channel || it == unread.as_str())
        };
        self.finds(channel, is_it).await.invoke_accessible_default_action();
        pause().await;
    }

    /// Presses the one that is on top of others with the same name.
    async fn presses_last(&self, label: &str) {
        let is_it = |element: &ElementHandle| {
            element.accessible_role() == Some(AccessibleRole::Button)
                && element.accessible_label().is_some_and(|it| it == label)
                && element.accessible_enabled() != Some(false)
        };
        self.finds(label, |element| is_it(element)).await;
        let all = self.all();
        let last = all.iter().rfind(|element| is_it(element)).unwrap();
        last.invoke_accessible_default_action();
        pause().await;
    }

    /// Waits until the picture with this name shows something: a camera, or a screen.
    async fn is_drawn(&self, label: &str) {
        let place = self
            .finds(label, |element| {
                element.accessible_role() == Some(AccessibleRole::Image)
                    && element.accessible_label().is_some_and(|it| it == label)
            })
            .await;
        let (from, size) = (place.absolute_position(), place.size());
        let started = std::time::Instant::now();
        loop {
            let pixels = self.ui.window().take_snapshot().expect("a picture");
            let scale = self.ui.window().scale_factor();
            // One colour all over is no picture yet.
            let at = |across: f32, down: f32| {
                let x = ((from.x + size.width * across) * scale) as usize;
                let y = ((from.y + size.height * down) * scale) as usize;
                pixels.as_slice()[y * pixels.width() as usize + x]
            };
            let points = [(0.5, 0.45), (0.1, 0.1), (0.9, 0.5), (0.3, 0.8), (0.62, 0.3)];
            let first = at(points[0].0, points[0].1);
            if points.iter().any(|(across, down)| at(*across, *down) != first) {
                return;
            }
            if started.elapsed() > SOON {
                self.picture("not drawn");
                panic!("nothing is drawn in {label:?}");
            }
            pause().await;
        }
    }

    /// Presses one of several, and waits until it is the one.
    async fn chooses(&self, label: &str) {
        self.presses(label).await;
        let is_it = |element: &ElementHandle| {
            element.accessible_label().is_some_and(|it| it == label) && element.accessible_checked() == Some(true)
        };
        self.finds(label, is_it).await;
    }

    /// Puts the cursor into the field and types, as `edited` is only told of what is typed.
    async fn types(&self, label: &str, text: &str) {
        let is_it = |element: &ElementHandle| {
            element.accessible_role() == Some(AccessibleRole::TextInput)
                && element.accessible_label().is_some_and(|it| it == label)
        };
        let field = self.finds(label, is_it).await;
        field.mock_single_click(PointerEventButton::Left);
        self.types_on(text);
    }

    /// Where the cursor is. Another click soon after the first would select a word.
    fn types_on(&self, text: &str) {
        for letter in text.chars() {
            self.key(letter.into());
        }
    }

    /// Has the pointer over what says `text`. While something is waited for it stays there, wherever that moves: what is
    /// above it may still be read, and grow.
    async fn hovers(&self, text: &str) {
        self.sees(text).await;
        self.pointer_on.replace(Some(text.to_owned()));
        self.follows();
        pause().await;
    }

    fn follows(&self) {
        let pointer_on = self.pointer_on.borrow();
        let Some(text) = pointer_on.as_deref() else {
            return;
        };
        let says = |element: &ElementHandle| element.accessible_label().is_some_and(|label| label.contains(text));
        if let Some(element) = self.all().into_iter().rfind(says) {
            let position = self.middle(&element);
            self.ui.window().dispatch_event(WindowEvent::PointerMoved { position });
        }
    }

    fn middle(&self, element: &ElementHandle) -> LogicalPosition {
        let (from, size) = (element.absolute_position(), element.size());
        LogicalPosition::new(from.x + size.width / 2., from.y + size.height / 2.)
    }

    /// Drops something in the layout editor, as no test can move what is dragged.
    fn drops(&self, drag: &str, onto: &str, id: &str) {
        let layouts = self.ui.global::<Layouts<'_>>();
        let page = self.ui.get_pages().iter().last().expect("the editor").id;
        let data = || layouts.invoke_payload(drag.into());
        assert!(
            layouts.invoke_takes(page.clone(), data(), onto.into(), id.into(), 0),
            "{drag}"
        );
        layouts.invoke_drop(page, data(), onto.into(), id.into(), 0);
        layouts.invoke_finished();
    }

    /// Resizes a pane there, and waits until it is too narrow for its buttons, or is not.
    async fn widens(&self, width: f32, is_crowded: bool) {
        let page = self.ui.get_pages().iter().last().expect("the editor").id;
        self.ui
            .global::<Core<'_>>()
            .invoke_slide(page, "width channels".into(), width);
        self.finds("room for the buttons, or none", |_| {
            let Some(page) = self.ui.get_pages().iter().last() else {
                return false;
            };
            let is_it = |pane: DraftPaneData| pane.width == width && pane.crowded.is_empty() != is_crowded;
            let can_save = page.actions.iter().any(|button| button.id == "save" && button.enabled);
            page.draft.panes.iter().any(is_it) && page.draft.is_refused == is_crowded && can_save != is_crowded
        })
        .await;
    }

    fn click(&self, x: f32, y: f32) {
        self.pointer_on.take();
        let (position, button) = (LogicalPosition::new(x, y), PointerEventButton::Left);
        let window = self.ui.window();
        window.dispatch_event(WindowEvent::PointerPressed { position, button });
        window.dispatch_event(WindowEvent::PointerReleased { position, button });
    }

    /// Scrolls what is in the middle, `distance` down.
    async fn scrolls(&self, distance: f32) {
        self.pointer_on.take();
        let position = LogicalPosition::new(700., 360.);
        let event = WindowEvent::PointerScrolled {
            position,
            delta_x: 0.,
            delta_y: -distance,
        };
        self.ui.window().dispatch_event(event);
        pause().await;
    }

    /// Takes out what is in the field.
    async fn clears(&self, label: &str) {
        self.types(label, "").await;
        for _ in 0..8 {
            self.key(Key::Backspace.into());
        }
    }

    fn key(&self, text: SharedString) {
        let window = self.ui.window();
        window.dispatch_event(WindowEvent::KeyPressed { text: text.clone() });
        window.dispatch_event(WindowEvent::KeyReleased { text });
    }

    fn picture(&self, name: &str) {
        let Some(folder) = &self.pictures else {
            return;
        };
        let step = self.step.replace(self.step.get() + 1);
        let pixels = self.ui.window().take_snapshot().expect("a picture");
        let file = std::fs::File::create(folder.join(format!("{step:02}-{name}.png"))).unwrap();
        let mut encoder = png::Encoder::new(file, pixels.width(), pixels.height());
        encoder.set_color(png::ColorType::Rgba);
        let mut writer = encoder.write_header().unwrap();
        writer.write_image_data(pixels.as_bytes()).unwrap();
    }

    /// A picture once what moves has come to rest.
    async fn shows(&self, name: &str) {
        for _ in 0..if self.pictures.is_some() { 60 } else { 0 } {
            pause().await;
        }
        if self.pictures.is_some() {
            // What comes into view as it is drawn is there in the next frame, and pictures once they are read.
            let _ = self.ui.window().take_snapshot();
            for _ in 0..30 {
                pause().await;
            }
        }
        self.picture(name);
    }
}

/// Which of the walks a process is for.
const WALK: &str = "RAINDROP_WALK";

/// Takes a walk in a process of its own, as there can be only one event loop in each. `name` is the test's.
fn apart(name: &str, walk: impl FnOnce()) {
    if std::env::var(WALK).is_ok_and(|walk| walk == name) {
        return walk();
    }
    let itself = std::env::current_exe().unwrap();
    let test = format!("{}::{name}", module_path!().split_once("::").unwrap().1);
    let done = std::process::Command::new(itself)
        .args(["--exact", &test, "--nocapture"])
        .env(WALK, name)
        .output()
        .unwrap();
    let said = |bytes: &[u8]| String::from_utf8_lossy(bytes).into_owned();
    println!("{}{}", said(&done.stdout), said(&done.stderr));
    assert!(done.status.success(), "the walk did not come to its end");
}

/// Opens the window, and has `go` use it.
fn walk<F: Future<Output = ()> + 'static>(name: &str, go: impl FnOnce(Walk) -> F) {
    let options = TestingBackendOptions {
        threading: true,
        renderer_name: Some("skia".into()),
        ..TestingBackendOptions::default()
    };
    slint::platform::set_platform(Box::new(TestingBackend::new(options))).unwrap();

    let folder = tempfile::tempdir().unwrap();
    let host = Host {
        system: System::Linux,
        name: Some("Laptop".into()),
        folder: folder.path().to_str().unwrap().into(),
        cache: folder.path().join("cache").to_str().unwrap().into(),
        shows_calls: false,
        is_silent: true,
    };
    let painted = Arc::<Painted>::default();
    let window = Window::open(host, Arc::new(FakeSystem::default()), Some(painted)).unwrap();
    let pictures = std::env::var_os("RAINDROP_PICTURES").map(|folder| PathBuf::from(folder).join(name));
    if let Some(folder) = &pictures {
        std::fs::create_dir_all(folder).unwrap();
    }
    let walk = Walk {
        ui: window.ui().clone_strong(),
        pictures,
        step: Cell::new(0),
        pointer_on: RefCell::default(),
    };
    walk.ui.window().set_size(LogicalSize::new(1100., 720.));
    let done = std::rc::Rc::new(Cell::new(false));
    let finished = done.clone();
    let going = go(walk);
    slint::spawn_local(async move {
        going.await;
        finished.set(true);
        slint::quit_event_loop().unwrap();
    })
    .unwrap();
    window.run().unwrap();
    assert!(done.get(), "the window closed before the end");
}

#[test]
fn a_new_person_joins_a_server() {
    apart("a_new_person_joins_a_server", || {
        let company = tokio::runtime::Runtime::new().unwrap();
        let Some(bob) = company.block_on(Company::start(&[])) else {
            return;
        };
        let phone = company.block_on(OtherDevice::ask(bob.address(), None));
        let code = phone.code();
        company.spawn(async move {
            phone.is_paired().await;
            std::future::pending::<()>().await;
        });
        walk(
            "first",
            |walk| async move { go(&walk, bob.address().port(), &code).await },
        );
    });
}

#[test]
fn a_person_joins_a_call() {
    apart("a_person_joins_a_call", || {
        let company = tokio::runtime::Runtime::new().unwrap();
        let Some(bob) = company.block_on(Company::in_a_call()) else {
            eprintln!("skipped: a server or livekit-server is missing");
            return;
        };
        walk("call", |walk| async move { call(&walk, bob.address().port()).await });
    });
}

#[test]
fn a_person_stays_for_long() {
    apart("a_person_stays_for_long", || {
        let company = tokio::runtime::Runtime::new().unwrap();
        let Some(bob) = company.block_on(Company::start(&[])) else {
            return;
        };
        let port = bob.address().port();
        let dora = company.block_on(Teller::come(bob.address()));
        company.spawn(async move {
            dora.listen().await;
            drop(bob);
        });
        walk("long", |walk| async move { stay(&walk, port).await });
    });
}

/// The person's own camera and screen, painted.
#[derive(Default)]
struct Painted {
    camera: Mutex<Option<Arc<AtomicBool>>>,
}

/// Films until the flag this returns is raised.
fn film(size: Size, film: Arc<CallFilm>) -> Arc<AtomicBool> {
    let is_over = Arc::<AtomicBool>::default();
    let ending = is_over.clone();
    std::thread::spawn(move || {
        while !ending.load(Relaxed) {
            let picture = raindrop_company::paint(Scene::Camera, size);
            let plane = PicturePlane {
                address: picture.as_ptr() as u64,
                stride: size.width * 4,
            };
            film.take(size.width, size.height, PictureFormat::Rgba, &[plane]);
            std::thread::sleep(Duration::from_millis(100));
        }
    });
    is_over
}

#[async_trait::async_trait]
impl CallSystem for Painted {
    fn load_engine(&self) {}

    async fn cameras(&self) -> Vec<SystemCamera> {
        vec![SystemCamera {
            id: "1".into(),
            name: "Built-in camera".into(),
            is_front: true,
        }]
    }

    async fn start_camera(&self, wanted: CameraWish, to: Arc<CallFilm>) -> Result<(), PlatformError> {
        self.stop_camera().await;
        let (width, height) = (wanted.width, wanted.height);
        *self.camera.lock() = Some(film(Size { width, height }, to));
        Ok(())
    }

    async fn stop_camera(&self) {
        if let Some(filming) = self.camera.lock().take() {
            filming.store(true, Relaxed);
        }
    }

    async fn screens(&self) -> Result<Option<Vec<SystemScreen>>, PlatformError> {
        let size = Size {
            width: 320,
            height: 180,
        };
        let picture = |scene| {
            let mut png = Vec::new();
            let mut encoder = png::Encoder::new(&mut png, size.width, size.height);
            encoder.set_color(png::ColorType::Rgba);
            let mut writer = encoder.write_header().unwrap();
            writer.write_image_data(&raindrop_company::paint(scene, size)).unwrap();
            writer.finish().unwrap();
            png
        };
        let screen = |id: &str, name: &str, is_window, picture| SystemScreen {
            id: id.into(),
            name: name.into(),
            is_window,
            path: None,
            picture,
        };
        Ok(Some(vec![
            screen("1", "Screen 1", false, Some(picture(Scene::Screen))),
            screen("2", "Holiday pictures", true, Some(picture(Scene::Camera))),
            screen("3", "Notes, and a name that is longer than its tile", true, None),
        ]))
    }

    async fn prepare_screen(&self, _: bool) -> bool {
        true
    }

    async fn start_screen(&self, wanted: ScreenWish, to: Arc<CallFilm>) -> Result<ScreenBegun, PlatformError> {
        let (width, height) = (wanted.width, wanted.height);
        film(Size { width, height }, to);
        Ok(ScreenBegun {
            has_sound: wanted.with_sound,
            no_sound: None,
        })
    }

    async fn set_screen_sound(&self, on: bool) -> bool {
        on
    }

    fn no_screen_sound(&self) -> Option<WithoutSound> {
        None
    }

    fn browsers(&self) -> Vec<SystemBrowser> {
        Vec::new()
    }

    fn open_page(&self, _: String, _: String) -> Result<(), PlatformError> {
        let reason = "there is none".into();
        Err(PlatformError::Failed { reason })
    }

    async fn stop_screen(&self) {}

    async fn begin_sound(&self, _: bool) -> bool {
        true
    }

    fn set_loud(&self, _: bool) {}

    fn end_sound(&self) {}
}

/// Comes into Bob's call, looks at him and at what he shows, and is seen.
async fn call(walk: &Walk, port: u16) {
    walk.presses("I'm new to Raindrop").await;
    saves_words(walk).await;
    walk.types("PIN", "246810").await;
    walk.types("PIN again", "246810").await;
    walk.presses("Set PIN").await;
    joins(walk, port).await;

    walk.presses("Lounge").await;
    walk.sees("Join voice").await;
    walk.sees("cleo").await;
    walk.shows("lounge").await;
    walk.presses("Join voice").await;
    walk.sees("ada (you)").await;
    walk.sees("Voice connected").await;
    walk.sees("bob is sharing a window, with its sound").await;
    walk.shows("in the call").await;

    walk.presses("Watch").await;
    walk.sees("Full view").await;
    walk.is_drawn("bob is sharing a window, with its sound").await;
    walk.shows("a share").await;
    walk.presses("Full view").await;
    walk.sees("Close (Esc)").await;
    walk.is_drawn("bob's screen").await;
    walk.shows("full view").await;
    walk.key(Key::Escape.into());
    walk.presses("Stop watching").await;

    walk.presses("Turn camera on").await;
    walk.is_drawn("Your camera").await;
    walk.shows("camera").await;
    walk.presses_last("Turn camera on").await;
    walk.is_drawn("ada (you)").await;
    walk.is_drawn("bob").await;
    walk.shows("cameras").await;

    walk.presses("Share your screen").await;
    walk.sees("Also share this computer's sound").await;
    walk.presses("Windows").await;
    walk.chooses("Holiday pictures").await;
    walk.shows("what to share").await;
    walk.presses("Share").await;
    walk.sees("You're sharing “Holiday pictures”").await;
    walk.shows("sharing").await;
    walk.presses_last("Stop sharing").await;
    walk.presses("Turn camera off").await;

    walk.presses("bob").await;
    walk.sees("Hide camera").await;
    walk.shows("bob's menu").await;
    walk.presses("Close").await;
    walk.presses("Deafen").await;
    walk.sees("Deafened").await;
    walk.presses("general").await;
    walk.shows("elsewhere").await;
    walk.ui.window().set_size(LogicalSize::new(560., 720.));
    walk.sees("Voice connected").await;
    walk.shows("narrow").await;
    walk.presses("Servers and channels").await;
    walk.shows("narrow list").await;
    walk.ui.window().set_size(LogicalSize::new(1100., 720.));
    walk.presses("Undeafen").await;

    walk.presses("User settings").await;
    walk.presses("Voice & video").await;
    walk.sees("Noise suppression").await;
    walk.shows("voice settings").await;
    walk.presses("Back").await;
    walk.presses("Disconnect").await;
    walk.presses("Lounge").await;
    walk.sees("Join voice").await;
}

/// What is seldom seen: a conversation of many pages, a contact whose key has changed, and a server that is gone.
async fn stay(walk: &Walk, port: u16) {
    walk.presses("I'm new to Raindrop").await;
    saves_words(walk).await;
    walk.types("PIN", "246810").await;
    walk.types("PIN again", "246810").await;
    walk.presses("Set PIN").await;
    joins(walk, port).await;
    let example = "Message #general";
    walk.sees("Encrypted before this device joined").await;
    walk.says(example, "Hello!").await;
    walk.sees(LAST_WORDS).await;

    let line = |number: usize| format!("Line {number} of a long story.");
    walk.says(example, STORY).await;
    walk.sees(&line(LINES)).await;
    walk.shows("a long story").await;
    // Opened again it has one page, of 50, and what is pinned is on none that is read back for it.
    walk.opens("recipes").await;
    walk.sees("Message #recipes").await;
    walk.opens("general").await;
    walk.sees(&line(LINES)).await;
    walk.presses("Pinned messages").await;
    walk.presses_last("Welcome, @ada! Make yourself at home.").await;
    walk.sees("Jump to present").await;
    walk.shows("long ago").await;
    walk.presses("Jump to present").await;
    walk.sees(&line(LINES)).await;

    // Whoever reads on is where they were when an older page comes, but for the button and the day above it.
    for first in [LINES - 49, LINES - 99] {
        // The list only guesses how tall the rows are that it has not drawn, so the last bit takes another turn.
        walk.scrolls(-50_000.).await;
        walk.scrolls(-120.).await;
        let place = async || walk.sees(&line(first)).await.absolute_position().y;
        let before = place().await;
        walk.presses("Load earlier messages").await;
        walk.sees(&line(first - 1)).await;
        for _ in 0..30 {
            pause().await;
        }
        let after = place().await;
        assert!(
            (before - after).abs() < 100.,
            "line {first} went from {before} to {after}"
        );
        walk.shows("an older page").await;
    }
    walk.scrolls(50_000.).await;
    walk.sees(&line(LINES)).await;

    walk.says(example, ANOTHER_KEY).await;
    walk.sees("dora's security key changed.").await;
    walk.shows("another key").await;
    walk.presses("Review").await;
    walk.sees("Safety number with the new key").await;
    walk.sees("they replaced their identity with their recovery words")
        .await;
    walk.shows("review").await;
    walk.presses("Accept new key").await;
    walk.sees("You now trust dora's new key.").await;
    walk.shows("trusted").await;

    // Until it was accepted this device was out of the channel's encryption. From now on it reads her again.
    walk.says(example, GOOD_NIGHT).await;
    walk.sees("Sleep well.").await;
    // The server is gone a moment later.
    pause_for(Duration::from_secs(2)).await;
    walk.says(example, "Is anybody there?").await;
    walk.sees("Not sent").await;
    walk.shows("not sent").await;
    walk.presses("Retry").await;
    walk.sees("Not sent").await;
    walk.presses("Discard").await;
    let started = std::time::Instant::now();
    while walk.is_there("Is anybody there?") {
        assert!(started.elapsed() < SOON, "it is not discarded");
        pause().await;
    }
    walk.shows("discarded").await;
}

async fn go(walk: &Walk, port: u16, code: &str) {
    walk.sees("Welcome to Raindrop").await;
    walk.shows("welcome").await;
    walk.presses("I'm new to Raindrop").await;
    let words = saves_words(walk).await;

    walk.sees("Choose a PIN").await;
    walk.types("PIN", "246810").await;
    walk.types("PIN again", "246810").await;
    walk.shows("pin").await;
    walk.presses("Set PIN").await;

    joins(walk, port).await;
    talk(walk).await;

    walk.presses("User settings").await;
    walk.sees("Match system").await;
    walk.shows("settings").await;
    walk.chooses("Dark").await;
    walk.shows("dark").await;
    walk.chooses("Match system").await;
    makes_it_their_own(walk).await;
    walk.presses("Identity & devices").await;
    walk.sees("This is your only device.").await;
    walk.shows("identity").await;
    walk.presses("Pair a device").await;
    walk.types("Pairing code", code).await;
    walk.presses("Continue").await;
    walk.sees("Copy my message history").await;
    walk.shows("pair").await;
    walk.presses("Pair").await;
    walk.types("PIN", "246810").await;
    walk.presses("Confirm").await;
    walk.sees("Looking for \"Phone\".").await;
    // It does not take long, so there is no waiting for what moves.
    walk.picture("copying");
    walk.sees("\"Phone\" now has everything this device has.").await;
    walk.shows("copied").await;
    walk.presses("Done").await;
    walk.sees("Connected. Both hold the same").await;
    walk.shows("devices").await;
    walk.presses("Authenticator").await;
    walk.types("PIN", "246810").await;
    walk.presses("Confirm").await;
    walk.sees("Scan this with an authenticator app").await;
    walk.shows("authenticator").await;
    walk.presses("Cancel").await;
    walk.presses("Home").await;
    walk.sees("End-to-end encrypted on Home").await;
    walk.shows("server settings").await;
    walk.presses("About Raindrop").await;
    walk.sees("Version").await;
    walk.shows("about").await;
    walk.presses("Close").await;
    walk.presses("Roles").await;
    walk.sees("Every member").await;
    walk.shows("roles").await;
    walk.presses("everyone").await;
    walk.sees("You can see this role").await;
    walk.shows("role").await;
    walk.presses("Back").await;
    walk.sees("Every member").await;
    walk.presses("Back").await;
    walk.sees("End-to-end encrypted on Home").await;
    walk.ui.window().set_size(LogicalSize::new(480., 720.));
    walk.sees("Settings").await;
    walk.shows("narrow").await;
    walk.ui.window().set_size(LogicalSize::new(1100., 720.));
    walk.presses("Back").await;

    walk.presses("Add a server").await;
    walk.sees("Connect to a Raindrop server").await;
    walk.shows("add").await;
    walk.key(Key::Escape.into());

    walk.presses("User settings").await;
    walk.presses("Identity & devices").await;
    // While the page is looked at, the app hears which of the server's devices is the phone.
    pause_for(Duration::from_secs(2)).await;
    is_robbed(walk, &words).await;
}

/// Another theme, and another layout.
async fn makes_it_their_own(walk: &Walk) {
    walk.presses("New theme").await;
    walk.sees("Accent").await;
    walk.shows("new theme").await;
    walk.scrolls(5000.).await;
    walk.sees("Unread and mentions").await;
    walk.presses("Save").await;
    walk.sees("Light copy").await;
    walk.shows("own theme").await;
    walk.presses("Delete").await;
    walk.sees("This removes the theme from every device that shares this install.")
        .await;
    // The one in the question, over the other.
    walk.presses("Delete").await;
    // Until then nothing else that is pressed counts.
    walk.is_gone("Light copy").await;
    walk.presses("Layout").await;
    walk.presses("Customize layout").await;
    walk.sees("Reset to default").await;
    walk.shows("layout editor").await;
    for button in [
        "voice.screen",
        "voice.speakerphone",
        "server.add",
        "messages.search",
        "messages.pins",
        "members.toggle",
    ] {
        walk.drops(&format!("button {button}"), "after", "channels");
    }
    walk.sees("Too narrow for 9 buttons.").await;
    walk.shows("layout crowded").await;
    walk.widens(400., false).await;
    walk.shows("layout widened").await;
    walk.widens(220., true).await;
    walk.shows("layout narrowed").await;
    walk.presses("Reset to default").await;
    walk.finds("the usual buttons", |_| {
        let pages = walk.ui.get_pages();
        pages.iter().last().is_some_and(|page| !page.draft.is_refused)
    })
    .await;
    walk.drops("button voice.screen", "after", "content");
    walk.drops("pane members", "before", "servers");
    walk.finds("another order", |_| {
        let pages = walk.ui.get_pages();
        let panes = pages.iter().last().map(|page| page.draft.panes);
        panes.is_some_and(|panes| panes.iter().next().is_some_and(|pane| pane.id == "members"))
    })
    .await;
    walk.shows("layout changed").await;
    walk.presses("Save").await;
    walk.sees("Using your own layout on every server.").await;
    walk.presses("Back").await;
    walk.sees("Join a call to share your screen").await;
    walk.shows("own layout").await;
    walk.presses("User settings").await;
    walk.presses("Layout").await;
    walk.presses("Customize layout").await;
    walk.presses("Reset to default").await;
    walk.presses("Save").await;
    walk.sees("Move, resize and hide panes and buttons in the main view.")
        .await;
}

async fn saves_words(walk: &Walk) -> Vec<String> {
    walk.sees("Save your recovery words").await;
    walk.shows("words").await;
    let words = walk.words();
    walk.presses("I wrote them down").await;
    walk.sees("Check you saved them").await;
    for label in walk.labels(AccessibleRole::TextInput) {
        // There may be a field on the page behind it.
        if let Some(number) = label.strip_prefix("Word ") {
            let number: usize = number.parse().unwrap();
            walk.types(&label, &words[number - 1]).await;
        }
    }
    walk.shows("check").await;
    walk.presses("Done").await;
    words
}

/// The phone is gone, and was unlocked: first it is signed out, then the identity it holds is replaced.
async fn is_robbed(walk: &Walk, words: &[String]) {
    walk.presses("I lost a device").await;
    walk.sees("Which device did you lose?").await;
    walk.shows("lost").await;
    walk.presses("Phone").await;
    walk.types("PIN", "246810").await;
    walk.presses("Confirm").await;
    walk.sees("Signed out.").await;
    walk.shows("signed out").await;
    walk.presses("Later").await;
    walk.sees("Your lost device can still add itself back.").await;
    walk.shows("still lost").await;

    walk.presses("Replace my identity").await;
    walk.types("Current recovery words", &words.join(" ")).await;
    walk.shows("replace").await;
    walk.presses("Continue").await;
    walk.types("PIN", "246810").await;
    walk.presses("Confirm").await;
    saves_words(walk).await;
    walk.sees("Set up an authenticator").await;
    let key = walk
        .finds("the key", |element| {
            element.accessible_label().is_some_and(|label| label == "Key")
        })
        .await
        .accessible_value()
        .expect("the key");
    let code = authenticator::code(&secret_of(&key), SystemTime::now());
    walk.types("Code", &code).await;
    walk.presses("Turn on").await;
    walk.sees("Save your backup codes").await;
    walk.shows("codes").await;
    walk.presses("I saved them").await;
    walk.sees("Replace your identity now?").await;
    walk.shows("last question").await;
    walk.presses("Replace").await;
    walk.sees("Replaced. Your old identity is shut out.").await;
    walk.shows("replaced").await;
    walk.presses("Done").await;
    walk.sees("This is your only device.").await;
}

async fn joins(walk: &Walk, port: u16) {
    walk.sees("Raindrop servers are self-hosted").await;
    walk.shows("connect").await;
    walk.presses("Connect").await;
    walk.sees("Required").await;
    walk.types("Host", "127.0.0.1").await;
    walk.clears("Port").await;
    walk.types("Port", &port.to_string()).await;
    walk.types("Nickname (optional)", "Home").await;
    walk.shows("address").await;
    // The return key goes on, as the main button does.
    walk.key(Key::Return.into());
    walk.sees("Join this server").await;
    walk.types("Username", "ada").await;
    walk.shows("join").await;
    walk.key(Key::Return.into());
    walk.finds("Home", |element| element.accessible_item_selected() == Some(true))
        .await;
}

/// Says hello to Bob, who has a lot to say.
async fn talk(walk: &Walk) {
    walk.sees("Encrypted before this device joined").await;
    walk.shows("server").await;
    let example = "Message #general";
    walk.types(example, "Hello! Is @b").await;
    walk.finds("an offer", |element| {
        element.accessible_role() == Some(AccessibleRole::Button)
            && element.accessible_label().is_some_and(|label| label == "bob")
    })
    .await;
    walk.shows("mention").await;
    walk.key(Key::Return.into());
    walk.finds("the name", |element| {
        element.accessible_value().is_some_and(|text| text == "Hello! Is @bob ")
    })
    .await;
    walk.types_on("there?");
    walk.key(Key::Return.into());
    walk.sees(LAST_WORDS).await;
    walk.shows("conversation").await;

    walk.presses("bob, online").await;
    walk.sees("Changing roles needs the Manage roles permission.").await;
    walk.shows("member").await;
    walk.presses("Close").await;
    walk.presses("Your profile").await;
    walk.types("About you", "Likes boats.").await;
    walk.shows("profile").await;
    walk.presses("Save").await;

    walk.hovers(LAST_WORDS).await;
    walk.shows("over a message").await;
    walk.presses("React").await;
    walk.shows("emoji").await;
    walk.presses("React with 😂").await;
    walk.sees("😂, 1").await;
    walk.shows("reaction").await;
    walk.hovers(LAST_WORDS).await;
    walk.presses("Reply").await;
    walk.sees("Replying to bob").await;
    walk.types(example, "Soon.").await;
    walk.shows("reply").await;
    walk.presses("Send").await;
    walk.sees("Goes to the message this replies to").await;

    walk.types(example, "On second thought…").await;
    // One message after the other.
    walk.finds("a way to send", |element| {
        element.accessible_label().is_some_and(|label| label == "Send") && element.accessible_enabled() == Some(true)
    })
    .await;
    walk.key(Key::Return.into());
    walk.finds("a message that is sent", |element| {
        element
            .accessible_label()
            .is_some_and(|label| label == "On second thought…")
    })
    .await;
    walk.hovers("On second thought…").await;
    walk.presses("Delete message").await;
    walk.sees("Delete message?").await;
    walk.shows("delete").await;
    walk.presses("Delete").await;
    walk.sees("Message deleted").await;

    let window = walk.ui.window();
    let control = SharedString::from(Key::Control);
    window.dispatch_event(WindowEvent::KeyPressed { text: control.clone() });
    walk.key("f".into());
    window.dispatch_event(WindowEvent::KeyReleased { text: control });
    walk.sees("Search messages").await;
    walk.types("Search messages", "kitch").await;
    walk.shows("search").await;
    walk.presses("Close").await;
    walk.presses("Pinned messages").await;
    walk.sees("Pinned in #general").await;
    walk.shows("pins").await;
    walk.presses("Close").await;

    walk.scrolls(-5000.).await;
    walk.sees("Hello! Is @bob there?").await;
    walk.shows("the beginning").await;
    walk.presses("(edited), shows what it said before").await;
    walk.sees("Edit history").await;
    walk.shows("edits").await;
    walk.presses("Close").await;
    walk.scrolls(400.).await;
    walk.shows("further on").await;
    walk.presses("evening.png").await;
    walk.finds("the viewer", |element| {
        element.accessible_role() == Some(AccessibleRole::Image)
            && element.accessible_label().is_some_and(|label| label == "evening.png")
    })
    .await;
    walk.shows("picture").await;
    walk.key(Key::Escape.into());

    walk.presses("Play clouds.mp4").await;
    walk.finds("the video", |element| {
        element.accessible_role() == Some(AccessibleRole::Image)
            && element.accessible_label().is_some_and(|label| label == "clouds.mp4")
    })
    .await;
    // What can be done with it comes with the pointer.
    walk.hovers("clouds.mp4").await;
    walk.finds("where it is", |element| {
        element.accessible_role() == Some(AccessibleRole::Slider)
            && element.accessible_value().is_some_and(|clock| clock == "0:02 / 0:06")
    })
    .await;
    // Before the picture, which a slow computer takes longer for than the rest of the video lasts.
    walk.presses("Pause").await;
    walk.presses("Full screen").await;
    walk.shows("video").await;
    walk.key(Key::Escape.into());
    walk.scrolls(5000.).await;
    walk.presses("Play").await;
    walk.finds("the sound", |element| {
        // Windows plays none on a machine that has nothing to play it with, as those that build this.
        let is_mute = element
            .accessible_label()
            .is_some_and(|label| label == "This computer cannot play this file.");
        cfg!(windows) && is_mute
            || element.accessible_role() == Some(AccessibleRole::Slider)
                && element.accessible_value().is_some_and(|clock| clock == "0:01 / 0:03")
    })
    .await;
    walk.shows("sound").await;

    walk.ui.window().set_size(LogicalSize::new(480., 720.));
    walk.shows("narrow conversation").await;
    walk.presses("Members").await;
    walk.shows("members").await;
    walk.presses("ada, online").await;
    walk.sees("Likes boats.").await;
    walk.presses("Close").await;
    walk.click(20., 300.);
    walk.presses("Servers and channels").await;
    walk.shows("drawer").await;
    walk.presses("recipes").await;
    walk.sees("Message #recipes").await;
    walk.shows("recipes").await;
    walk.ui.window().set_size(LogicalSize::new(1100., 720.));
}
