//! The app used as a person would, by what a screen reader finds in it, against a real server.
//!
//! With `RAINDROP_PICTURES` set to a folder, each step leaves a picture of the window there.

use std::{
    cell::{Cell, RefCell},
    path::PathBuf,
    sync::Arc,
    time::{Duration, SystemTime},
};

use i_slint_backend_testing::{AccessibleRole, ElementHandle, ElementQuery, TestingBackend, TestingBackendOptions};
use raindrop_app::{Host, System};
use raindrop_company::{Company, LAST_WORDS, OtherDevice};
use raindrop_core::identity::authenticator;
use raindrop_testing::{SOON, secret_of};
use slint::{
    ComponentHandle, LogicalPosition, LogicalSize, SharedString,
    platform::{Key, PointerEventButton, WindowEvent},
};

use crate::{MainWindow, platform::FakeSystem, window::Window};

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

    fn click(&self, x: f32, y: f32) {
        self.pointer_on.take();
        let (position, button) = (LogicalPosition::new(x, y), PointerEventButton::Left);
        let window = self.ui.window();
        window.dispatch_event(WindowEvent::PointerPressed { position, button });
        window.dispatch_event(WindowEvent::PointerReleased { position, button });
    }

    /// Scrolls the conversation, `distance` down.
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

/// One test, because there can be only one event loop.
#[test]
fn a_new_person_joins_a_server() {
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
    };
    let window = Window::open(host, Arc::new(FakeSystem::default())).unwrap();
    let walk = Walk {
        ui: window.ui().clone_strong(),
        pictures: std::env::var_os("RAINDROP_PICTURES").map(PathBuf::from),
        step: Cell::new(0),
        pointer_on: RefCell::default(),
    };
    walk.ui.window().set_size(LogicalSize::new(1100., 720.));
    let done = std::rc::Rc::new(Cell::new(false));
    let finished = done.clone();
    slint::spawn_local(async move {
        go(&walk, bob.address().port(), &code).await;
        finished.set(true);
        slint::quit_event_loop().unwrap();
    })
    .unwrap();
    window.run().unwrap();
    assert!(done.get(), "the window closed before the end");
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
    talk(walk).await;

    walk.presses("User settings").await;
    walk.sees("Match system").await;
    walk.shows("settings").await;
    walk.chooses("Dark").await;
    walk.shows("dark").await;
    walk.chooses("Match system").await;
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
    is_robbed(walk, &words).await;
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
    walk.types(example, "there?").await;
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
    walk.presses("Full screen").await;
    walk.shows("video").await;
    walk.key(Key::Escape.into());
    walk.presses("Pause").await;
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
