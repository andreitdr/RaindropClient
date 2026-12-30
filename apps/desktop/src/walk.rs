//! The app used as a person would, by what a screen reader finds in it, against a real server.
//!
//! With `RAINDROP_PICTURES` set to a folder, each step leaves a picture of the window there.

use std::{cell::Cell, path::PathBuf, sync::Arc, time::Duration};

use i_slint_backend_testing::{AccessibleRole, ElementHandle, ElementQuery, TestingBackend, TestingBackendOptions};
use raindrop_app::{Host, System};
use raindrop_testing::RaindropServer;
use slint::{
    ComponentHandle, LogicalSize, SharedString,
    platform::{Key, WindowEvent},
};

use crate::{MainWindow, platform::FakeSystem, window::Window};

/// Long enough for a busy computer. Nothing waits for it unless something is wrong.
const SOON: Duration = Duration::from_secs(20);

struct Walk {
    ui: MainWindow,
    pictures: Option<PathBuf>,
    step: Cell<usize>,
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

    /// Puts the cursor into the field and types, as `edited` is only told of what is typed.
    async fn types(&self, label: &str, text: &str) {
        let is_it = |element: &ElementHandle| {
            element.accessible_role() == Some(AccessibleRole::TextInput)
                && element.accessible_label().is_some_and(|it| it == label)
        };
        let field = self.finds(label, is_it).await;
        field.mock_single_click(slint::platform::PointerEventButton::Left);
        for letter in text.chars() {
            self.key(letter.into());
        }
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
        self.picture(name);
    }
}

/// One test, because there can be only one event loop.
#[test]
fn a_new_person_joins_a_server() {
    let Some(server) = RaindropServer::start(&[]) else {
        return;
    };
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
    };
    walk.ui.window().set_size(LogicalSize::new(1100., 720.));
    let done = std::rc::Rc::new(Cell::new(false));
    let finished = done.clone();
    slint::spawn_local(async move {
        go(&walk, &server).await;
        finished.set(true);
        slint::quit_event_loop().unwrap();
    })
    .unwrap();
    window.run().unwrap();
    assert!(done.get(), "the window closed before the end");
}

async fn go(walk: &Walk, server: &RaindropServer) {
    walk.sees("Welcome to Raindrop").await;
    walk.shows("welcome").await;
    walk.presses("I'm new to Raindrop").await;
    walk.sees("Save your recovery words").await;
    walk.shows("words").await;
    let words = walk.words();
    walk.presses("I wrote them down").await;
    walk.sees("Check you saved them").await;
    for label in walk.labels(AccessibleRole::TextInput) {
        let number: usize = label.strip_prefix("Word ").unwrap().parse().unwrap();
        walk.types(&label, &words[number - 1]).await;
    }
    walk.shows("check").await;
    walk.presses("Done").await;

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
    walk.types("Port", &server.address().port().to_string()).await;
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
    walk.shows("server").await;

    walk.presses("User settings").await;
    walk.sees("Match system").await;
    walk.shows("settings").await;
    walk.presses("Dark").await;
    walk.finds("the dark theme", |element| {
        element.accessible_label().is_some_and(|label| label == "Dark") && element.accessible_checked() == Some(true)
    })
    .await;
    walk.shows("dark").await;
    walk.presses("Match system").await;
    walk.presses("Identity & devices").await;
    walk.sees("This is your only device.").await;
    walk.shows("identity").await;
    walk.presses("Authenticator").await;
    walk.types("PIN", "246810").await;
    walk.presses("Confirm").await;
    walk.sees("Scan this with an authenticator app").await;
    walk.shows("authenticator").await;
    walk.presses("Cancel").await;
    walk.presses("Home").await;
    walk.sees("End-to-end encrypted on Home").await;
    walk.shows("server settings").await;
    walk.ui.window().set_size(LogicalSize::new(480., 720.));
    walk.sees("Settings").await;
    walk.shows("narrow").await;
    walk.ui.window().set_size(LogicalSize::new(1100., 720.));
    walk.presses("Back").await;

    walk.presses("Add a server").await;
    walk.sees("Connect to a Raindrop server").await;
    walk.shows("add").await;
    walk.key(Key::Escape.into());
}
