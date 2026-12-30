//! The app without a UI: every screen used as a person would, by what it says.

use std::{
    collections::HashMap,
    sync::{Arc, atomic::AtomicBool},
    time::Duration,
};

use parking_lot::Mutex;
use raindrop_core::{
    identity::{
        authenticator,
        pairing::{PairingCode, PairingPayload},
    },
    servers::{device, pairing::Approving},
};
use raindrop_testing::RaindropServer;
use tempfile::TempDir;
use tokio::{runtime::Handle, time::timeout};

use crate::{App, Button, Content, Host, LogLevel, Page, Platform, PlatformError, Row, Screen, Stage, System};

/// Long enough for a busy computer. Nothing waits for it unless something is wrong.
const SOON: Duration = Duration::from_secs(20);

/// A device without a screen.
#[derive(Default)]
struct Machine {
    secrets: Mutex<HashMap<String, String>>,
    copied: Mutex<Option<String>>,
    /// Whether the system can check its owner, who then always says yes.
    has_owner_check: AtomicBool,
    /// Whether the keystore refuses to be read.
    is_locked: AtomicBool,
}

use std::sync::atomic::Ordering::Relaxed;

#[async_trait::async_trait]
impl Platform for Machine {
    fn read_secret(&self, key: String) -> Result<Option<String>, PlatformError> {
        if self.is_locked.load(Relaxed) {
            let reason = "you said no".into();
            return Err(PlatformError::Failed { reason });
        }
        Ok(self.secrets.lock().get(&key).cloned())
    }

    fn write_secret(&self, key: String, value: String) -> Result<(), PlatformError> {
        self.secrets.lock().insert(key, value);
        Ok(())
    }

    fn delete_secret(&self, key: String) -> Result<(), PlatformError> {
        self.secrets.lock().remove(&key);
        Ok(())
    }

    fn can_check_owner(&self) -> bool {
        self.has_owner_check.load(Relaxed)
    }

    async fn is_owner(&self, _: String) -> bool {
        true
    }

    async fn allow_reaching(&self, _: String) -> bool {
        false
    }

    fn copy(&self, text: String) {
        *self.copied.lock() = Some(text);
    }

    fn log(&self, level: LogLevel, line: String) {
        println!("{level:?}: {line}");
    }
}

struct Device {
    folder: TempDir,
    machine: Arc<Machine>,
    app: Arc<App>,
}

impl Drop for Device {
    fn drop(&mut self) {
        self.app.quit();
    }
}

impl Device {
    fn new() -> Self {
        let machine = Machine::default();
        machine.has_owner_check.store(true, Relaxed);
        Self::with(machine)
    }

    fn with(machine: Machine) -> Self {
        let (folder, machine) = (tempfile::tempdir().unwrap(), Arc::new(machine));
        let app = start(&folder, &machine);
        Self { folder, machine, app }
    }

    /// Closes the app and starts it again.
    fn restart(&mut self) {
        self.app.quit();
        self.app = start(&self.folder, &self.machine);
    }

    /// What is on top now.
    fn screen(&self) -> Option<Arc<Screen>> {
        let window = self.app.window();
        let over = window.dialogs.last().or(window.pages.last()).cloned();
        over.or_else(|| match window.stage {
            Stage::Cover { screen } => Some(screen),
            Stage::Home => match self.app.home().content {
                Content::Pane { screen } => Some(screen),
                _ => None,
            },
            Stage::Starting => None,
        })
    }

    /// The screen that `is_it`, once it is there and waits for the person. `what` is said when it never comes.
    async fn finds(&self, what: &str, is_it: impl Fn(&Page) -> bool) -> Arc<Screen> {
        let search = async {
            loop {
                let screen = self
                    .screen()
                    .filter(|screen| screen.is_waiting() && is_it(&screen.page()));
                if let Some(screen) = screen {
                    return screen;
                }
                pause().await;
            }
        };
        let Ok(screen) = timeout(SOON, search).await else {
            let now = self.screen().map(|screen| said(&screen.page()));
            panic!("nothing says {what:?}, but {now:#?}");
        };
        screen
    }

    async fn sees(&self, text: &str) -> Arc<Screen> {
        self.finds(text, |page| said(page).iter().any(|said| said.contains(text)))
            .await
    }

    /// Presses the button with this label.
    async fn press(&self, label: &str) {
        let has_it = |page: &Page| buttons(page).any(|button| button.label == label);
        let screen = self.finds(label, has_it).await;
        let page = screen.page();
        screen.press(&buttons(&page).find(|button| button.label == label).unwrap().id);
    }

    /// Goes back from a page, or puts a dialog away.
    async fn closes(&self, text: &str) {
        let screen = self.sees(text).await;
        screen.put_away();
        while self.screen().is_some_and(|now| now.id() == screen.id()) {
            pause().await;
        }
    }

    async fn has_rail(&self, names: &[&str]) {
        let search = async {
            while self.rail() != names {
                pause().await;
            }
        };
        let says = || self.screen().map(|screen| said(&screen.page()));
        assert!(timeout(SOON, search).await.is_ok(), "{:?} {:#?}", self.rail(), says());
    }

    /// Fills in the field with this label.
    async fn write(&self, label: &str, text: &str) {
        let screen = self.sees(label).await;
        let page = screen.page();
        let field = fields(&page).find(|field| field.label == label).expect("a field");
        screen.write(&field.id, text.into());
    }

    async fn write_address(&self, server: &RaindropServer) {
        self.write("Host", "127.0.0.1").await;
        self.write("Port", &server.address().port().to_string()).await;
    }

    /// Somebody new sets the app up. Returns their 24 words.
    async fn begins(&self) -> Vec<String> {
        self.press("I'm new to Raindrop").await;
        self.saves_words().await
    }

    async fn saves_words(&self) -> Vec<String> {
        let page = self.sees("Save your recovery words").await.page();
        let rows = page.sections.iter().flat_map(|section| &section.rows);
        let mut words = rows.filter_map(|row| match row {
            Row::Words { words } => Some(words.clone()),
            _ => None,
        });
        let words = words.next().expect("the words");
        self.press("I wrote them down").await;
        let screen = self.sees("Check you saved them").await;
        for field in fields(&screen.page()) {
            let number: usize = field.label.strip_prefix("Word ").unwrap().parse().unwrap();
            screen.write(&field.id, format!("{number}. {} ", words[number - 1].to_uppercase()));
        }
        self.press("Done").await;
        words
    }

    async fn joins(&self, server: &RaindropServer, nickname: &str, username: &str) {
        self.sees("Connect to a Raindrop server").await;
        self.write_address(server).await;
        self.write("Nickname (optional)", nickname).await;
        self.press("Connect").await;
        self.sees("Join this server").await;
        self.write("Username", username).await;
        self.press("Join").await;
        self.is_in(nickname).await;
    }

    /// Waits until the server with this name is open and in front.
    async fn is_in(&self, name: &str) {
        let search = async {
            loop {
                let home = self.app.home();
                let selected = home.rail.iter().any(|server| server.selected && server.name == name);
                if selected && self.screen().is_none() && matches!(home.content, Content::Server) {
                    return;
                }
                pause().await;
            }
        };
        if timeout(SOON, search).await.is_err() {
            panic!(
                "not in {name}, but {:#?}",
                self.screen().map(|screen| said(&screen.page()))
            );
        }
    }

    fn rail(&self) -> Vec<String> {
        self.app.home().rail.into_iter().map(|server| server.name).collect()
    }
}

async fn pause() {
    tokio::time::sleep(Duration::from_millis(5)).await;
}

fn start(folder: &TempDir, machine: &Arc<Machine>) -> Arc<App> {
    let host = Host {
        system: System::Linux,
        name: Some("Laptop".into()),
        folder: folder.path().to_str().unwrap().into(),
    };
    App::start_on(Handle::current(), machine.clone(), host)
}

fn fields(page: &Page) -> impl Iterator<Item = &crate::Field> {
    let rows = page.sections.iter().flat_map(|section| &section.rows);
    rows.filter_map(|row| match row {
        Row::Field { field } => Some(field),
        _ => None,
    })
}

fn buttons(page: &Page) -> impl Iterator<Item = &Button> {
    let rows = page.sections.iter().flat_map(|section| &section.rows);
    let inside = rows.flat_map(|row| match row {
        Row::Buttons { buttons } => buttons.as_slice(),
        _ => &[],
    });
    page.actions.iter().chain(inside)
}

/// Every word on the page.
fn said(page: &Page) -> Vec<String> {
    let mut said = vec![page.title.clone()];
    for section in &page.sections {
        said.extend(section.heading.clone());
        for row in &section.rows {
            match row {
                Row::Heading { text } | Row::Text { text, .. } | Row::Code { text, .. } => said.push(text.clone()),
                Row::Field { field } => {
                    said.push(field.label.clone());
                    said.extend(field.problem.clone().or(field.detail.clone()));
                }
                Row::Switch { label, .. } | Row::Choice { label, .. } => said.push(label.clone()),
                Row::Link { link } => said.push(link.label.clone()),
                Row::Waiting { label } => said.extend(label.clone()),
                Row::Mark { .. } | Row::Buttons { .. } | Row::Words { .. } => {}
            }
        }
    }
    said.extend(page.error.clone());
    said.extend(buttons(page).map(|button| button.label.clone()));
    said
}

#[tokio::test(flavor = "multi_thread")]
async fn a_new_person_writes_their_words_down_before_anything_else() {
    let device = Device::new();
    device.press("I'm new to Raindrop").await;
    let screen = device.sees("Save your recovery words").await;
    screen.put_away();
    device.press("Copy").await;
    device.press("I wrote them down").await;
    let screen = device.sees("Check you saved them").await;
    let words = device.machine.copied.lock().clone().unwrap();
    assert_eq!(words.split(' ').count(), 24);
    let labels: Vec<_> = fields(&screen.page()).map(|field| field.label.clone()).collect();
    assert_eq!(labels.len(), 3);
    device.press("Done").await;
    device.sees("Not all of those match").await;
    device.press("Show the words again").await;
    device.saves_words().await;
    // There is no server yet, and nothing else to do.
    let page = device.sees("Add a server").await.page();
    assert_eq!(page.actions.len(), 1);
    device.press("Connect").await;
    let page = device.sees("Required").await.page();
    assert_eq!(fields(&page).next().unwrap().problem.as_deref(), Some("Required"));
}

#[tokio::test(flavor = "multi_thread")]
async fn without_the_systems_own_lock_the_app_has_a_pin() {
    let mut device = Device::with(Machine::default());
    device.begins().await;
    device.sees("Choose a PIN for Raindrop").await;
    for (pin, again, problem) in [
        ("1234", "1234", "Use at least 6 characters."),
        ("111111", "111111", "Not the same digit repeated."),
        ("246810", "246811", "The two do not match."),
    ] {
        device.write("PIN", pin).await;
        device.write("PIN again", again).await;
        device.press("Set PIN").await;
        device.sees(problem).await;
    }
    device.write("PIN again", "246810").await;
    device.press("Set PIN").await;
    device.sees("Add a server").await;

    device.restart();
    device.write("PIN", "000000").await;
    device.press("Unlock").await;
    let page = device.sees("That PIN is not right.").await.page();
    assert_eq!(fields(&page).next().unwrap().value, "", "it is typed anew");
    device.write("PIN", "246810").await;
    device.press("Unlock").await;
    device.sees("Add a server").await;
}

#[tokio::test(flavor = "multi_thread")]
async fn an_identity_that_cannot_be_read_is_never_taken_for_none() {
    let machine = Machine::default();
    machine.has_owner_check.store(true, Relaxed);
    machine.is_locked.store(true, Relaxed);
    let device = Device::with(machine);
    device.sees("Raindrop could not read your identity").await;
    device.press("Try again").await;
    device.sees("you said no").await;
    device.machine.is_locked.store(false, Relaxed);
    device.press("Try again").await;
    device.sees("Welcome to Raindrop").await;
}

#[tokio::test(flavor = "multi_thread")]
async fn a_person_joins_servers_removes_one_and_leaves_one() {
    let (Some(home), Some(club)) = (RaindropServer::start(&[]), RaindropServer::start(&[])) else {
        return;
    };
    let mut device = Device::new();
    device.begins().await;
    device.write("Host", "127.0.0.1").await;
    device.write("Port", "99999").await;
    device.press("Connect").await;
    device.sees("Enter a valid port").await;
    device.joins(&home, "Home", "alice").await;

    device.app.clone().add_server();
    device.closes("Add a server").await;
    device.app.clone().add_server();
    device.write_address(&home).await;
    device.press("Connect").await;
    device.sees("This server is already in your list.").await;
    device.closes("already in your list").await;
    device.app.clone().add_server();
    device.joins(&club, "Club", "alice").await;
    device.has_rail(&["Home", "Club"]).await;

    // The one that was open is open again.
    device.restart();
    device.is_in("Club").await;
    let id = |name: &str| {
        let rail = device.app.home().rail;
        rail.into_iter().find(|server| server.name == name).unwrap().id
    };
    let (home_id, club_id) = (id("Home"), id("Club"));
    device.app.clone().select_server(home_id.clone());
    device.is_in("Home").await;

    device.app.clone().pick_from_server_menu(club_id, "remove".into());
    device.press("Cancel").await;
    device.is_in("Home").await;
    device.app.clone().pick_from_server_menu(id("Club"), "remove".into());
    device.press("Remove").await;
    device.has_rail(&["Home"]).await;
    device.is_in("Home").await;

    // Adding it back asks for nothing: the account was only taken off this device.
    device.app.clone().add_server();
    device.write_address(&club).await;
    device.press("Connect").await;
    device.is_in("127.0.0.1").await;

    device.app.clone().pick_from_server_menu(home_id, "leave".into());
    let screen = device.sees("Leave Home?").await;
    screen.switch("erase", true);
    device.sees("Your username is erased on the server right away.").await;
    device.press("Leave server").await;
    device
        .sees("You are the only member with the owner role.")
        .await
        .switch("erase", false);
    device.sees("The server keeps your account, inactive").await;
    device.press("Leave server").await;
    device.has_rail(&["127.0.0.1"]).await;
    drop(club);
    device
        .app
        .clone()
        .pick_from_server_menu(id("127.0.0.1"), "remove".into());
    device.press("Remove").await;
    device.sees("Connect to a Raindrop server").await;
}

#[tokio::test(flavor = "multi_thread")]
async fn a_server_that_is_down_is_named_and_tried_again() {
    let Some(server) = RaindropServer::start(&[]) else {
        return;
    };
    let mut device = Device::new();
    device.begins().await;
    device.joins(&server, "Home", "alice").await;
    let address = server.address();
    drop(server);
    device.restart();
    device.sees("Can't reach Home").await;
    device.sees(&format!("Nothing answered at {address}.")).await;
    device.press("Try again").await;
    device.sees("Can't reach Home").await;
    device.press("Remove server…").await;
    device.press("Remove").await;
    device.sees("Connect to a Raindrop server").await;
}

#[tokio::test(flavor = "multi_thread")]
async fn a_second_device_is_paired_or_comes_back_with_the_words() {
    let Some(server) = RaindropServer::start(&[]) else {
        return;
    };
    let laptop = Device::new();
    let words = laptop.begins().await;
    laptop.joins(&server, "Home", "alice").await;
    let core = &laptop.app.core().shared;
    let open = laptop
        .app
        .core()
        .servers()
        .borrow()
        .values()
        .next()
        .unwrap()
        .open()
        .unwrap();

    let phone = Device::new();
    phone.press("I use Raindrop on another device").await;
    phone.write_address(&server).await;
    phone.press("Show pairing code").await;
    phone.press("Copy code").await;
    phone.sees("Waiting for your other device…").await;
    let code = phone.machine.copied.lock().clone().unwrap();
    let code = PairingCode::parse(&code).expect("a code that can be typed");
    let approving = Approving::find(code, [open.session.api.clone()]).await.unwrap();
    assert_eq!(approving.device_name, "Laptop");
    let payload = PairingPayload {
        identity: (*core.identity.current().unwrap()).clone(),
        vault: core.vault.up_to_date().unwrap(),
        sync: None,
    };
    approving.approve(&payload).await.unwrap();
    phone.is_in("Home").await;

    // The server holds the root under the words once the vault was written there.
    core.vault.sync(&open.session, false).await.unwrap();
    let tablet = Device::new();
    tablet.press("Use my recovery words").await;
    tablet.write_address(&server).await;
    tablet.write("Recovery words", "one two three").await;
    tablet.press("Recover").await;
    tablet.sees("Enter all 24 words").await;
    tablet.write("Recovery words", &vec!["zoo"; 24].join(" ")).await;
    tablet.press("Recover").await;
    tablet
        .sees("Those are not 24 valid recovery words. Check for a typo.")
        .await;
    tablet.write("Recovery words", &words.join("\n")).await;
    tablet.press("Recover").await;
    tablet.is_in("Home").await;
}

#[tokio::test(flavor = "multi_thread")]
async fn a_lost_authenticator_is_waited_out() {
    // About nine seconds, where a week is usual.
    let Some(server) = RaindropServer::start(&[("recoveryWaitDays", "0.0001")]) else {
        return;
    };
    let laptop = Device::new();
    let words = laptop.begins().await;
    laptop.joins(&server, "Home", "alice").await;
    let core = &laptop.app.core().shared;
    let open = laptop
        .app
        .core()
        .servers()
        .borrow()
        .values()
        .next()
        .unwrap()
        .open()
        .unwrap();
    let secret = authenticator::new_secret();
    core.identity.set_authenticator(Some(secret), None, None).unwrap();
    let person = core.identity.current().unwrap();
    device::enrol_authenticator(&open.session, &person, vec![])
        .await
        .unwrap();
    core.vault.sync(&open.session, false).await.unwrap();

    let tablet = Device::new();
    tablet.press("Use my recovery words").await;
    tablet.write_address(&server).await;
    tablet.write("Recovery words", &words.join(" ")).await;
    tablet.press("Recover").await;
    tablet.sees("this device is new to it").await;
    tablet.press("Sign in").await;
    tablet.sees("Required").await;
    tablet.write("Authenticator code", "000000").await;
    tablet.press("Sign in").await;
    tablet.sees("this device is new to it").await;
    tablet.press("I lost my authenticator and codes").await;
    tablet.press("Start the wait").await;
    tablet.sees("signs in by itself then").await;
    tablet.press("Enter a code instead").await;
    tablet.sees("Authenticator code").await;
    // The laptop hears of it, and lets it be.
    assert!(
        laptop
            .app
            .core()
            .servers()
            .borrow()
            .values()
            .next()
            .unwrap()
            .open()
            .is_some()
    );
    tablet.is_in("Home").await;
}
