//! The app without a UI: every screen used as a person would, by what it says.

use std::{
    collections::HashMap,
    path::PathBuf,
    sync::{Arc, atomic::AtomicBool},
    time::Duration,
};

use parking_lot::Mutex;
use raindrop_core::{
    identity::authenticator,
    servers::{OpenServer, device},
};
use raindrop_testing::{RaindropServer, SOON};
use tempfile::TempDir;
use tokio::{runtime::Handle, time::timeout};

use crate::{
    App, Button, Content, HeardServices, Host, LogLevel, NetworkService, Notification, Page, PickedFile, Platform,
    PlatformError, PushKey, PushToken, Row, SavePlace, Screen, Span, Stage, System, VideoStill,
};

mod calls;
mod chat;
mod devices;
mod look;
mod members;
mod settings;
mod stolen;

/// A device without a screen.
#[derive(Default)]
struct Machine {
    secrets: Mutex<HashMap<String, String>>,
    copied: Mutex<Option<String>>,
    /// What the person chooses to send.
    picks: Mutex<Vec<PickedFile>>,
    /// The notifications that are shown.
    shown: Mutex<Vec<Notification>>,
    /// Where they save what they get.
    saves_to: Mutex<Option<PathBuf>>,
    /// Whether the system can check its owner, who then always says yes.
    has_owner_check: AtomicBool,
    is_phone: bool,
    /// Whether the keystore refuses to be read.
    is_locked: AtomicBool,
    /// What the person's account with the system keeps, on a phone.
    cloud: Arc<Mutex<Option<Vec<u8>>>>,
    /// While it looks for the person's other devices.
    network: Mutex<Option<(NetworkService, Arc<HeardServices>)>>,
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

    async fn pick_files(&self, _: String) -> Vec<PickedFile> {
        self.picks.lock().clone()
    }

    async fn pick_picture(&self, _: String) -> Option<String> {
        self.picks.lock().first().map(|file| file.path.clone())
    }

    async fn allow_notifications(&self) -> bool {
        true
    }

    fn show_notification(&self, notification: Notification) {
        self.shown.lock().push(notification);
    }

    fn clear_notifications(&self, server: String, channel: Option<String>) {
        let is_other = |shown: &Notification| {
            shown.server != server || channel.as_ref().is_some_and(|channel| shown.channel != *channel)
        };
        self.shown.lock().retain(is_other);
    }

    async fn push_token(&self) -> Option<PushToken> {
        None
    }

    fn keep_push_key(&self, _: String, _: Option<PushKey>) {}

    async fn choose_place(&self, name: String) -> SavePlace {
        match &*self.saves_to.lock() {
            Some(folder) => SavePlace::Path {
                path: folder.join(name).to_str().unwrap().into(),
            },
            None => SavePlace::Nowhere,
        }
    }

    async fn export_file(&self, _: String, _: String, _: String) -> Result<bool, PlatformError> {
        Ok(false)
    }

    async fn video_still(&self, _: String) -> Option<VideoStill> {
        None
    }

    async fn is_cloud_encrypted(&self) -> Result<bool, PlatformError> {
        Ok(true)
    }

    async fn read_cloud(&self) -> Result<Option<Vec<u8>>, PlatformError> {
        Ok(self.cloud.lock().clone())
    }

    async fn write_cloud(&self, bytes: Vec<u8>) -> Result<(), PlatformError> {
        *self.cloud.lock() = Some(bytes);
        Ok(())
    }

    async fn delete_cloud(&self) -> Result<(), PlatformError> {
        *self.cloud.lock() = None;
        Ok(())
    }

    async fn start_discovery(
        &self,
        _: String,
        own: NetworkService,
        heard: Arc<HeardServices>,
    ) -> Result<(), PlatformError> {
        *self.network.lock() = Some((own, heard));
        Ok(())
    }

    async fn stop_discovery(&self) {
        *self.network.lock() = None;
    }

    fn log(&self, level: LogLevel, line: String) {
        println!("{level:?}: {line}");
    }
}

struct Device {
    folder: TempDir,
    machine: Arc<Machine>,
    calls: Arc<calls::Painted>,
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
        let calls = Arc::<calls::Painted>::default();
        let app = start(&folder, &machine, &calls);
        Self {
            folder,
            machine,
            calls,
            app,
        }
    }

    /// Closes the app and starts it again.
    fn restart(&mut self) {
        self.app.quit();
        self.app = start(&self.folder, &self.machine, &self.calls);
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
        let has_it = |page: &Page| pressable(page).iter().any(|(_, it)| it == label);
        let screen = self.finds(label, has_it).await;
        let page = screen.page();
        let (id, _) = pressable(&page).into_iter().find(|(_, it)| it == label).unwrap();
        screen.press(&id);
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
                if selected && self.screen().is_none() && matches!(home.content, Content::Server { .. }) {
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

    /// Whether a few words at the foot of the window say this.
    fn is_told(&self, text: &str) -> bool {
        self.app.window().notice.is_some_and(|notice| notice.text == text)
    }

    /// The one server there is.
    /// Waits until the server holds what the recovery words open, which it does once the vault was written there.
    async fn is_kept_for_the_words(&self) {
        let vault = &self.app.core().shared.vault;
        vault.sync(&self.open().session, false).await.unwrap();
    }

    fn open(&self) -> Arc<OpenServer> {
        self.app.open_servers().pop().expect("an open server")
    }

    /// Pairs `other`, as the person does with a device in each hand, without the messages this one holds.
    async fn pairs(&self, other: &Device, server: &RaindropServer) {
        let screen = self.asks_to_pair(other, server).await;
        screen.switch("history", false);
        self.sees("read new messages and pair").await;
        self.press("Pair").await;
    }

    /// Up to the question whether `other` is to be paired.
    async fn asks_to_pair(&self, other: &Device, server: &RaindropServer) -> Arc<Screen> {
        other.write_address(server).await;
        other.press("Show pairing code").await;
        other.press("Copy code").await;
        other.sees("Waiting for your other device…").await;
        let code = other.machine.copied.lock().clone().unwrap();
        self.press("Pair a device").await;
        self.press("Scan the code").await;
        let scanner = self.sees("Point the camera at the code").await;
        // Some other code is in the picture too.
        for seen in ["https://example.com", &code] {
            scanner.write("code", seen.into());
        }
        self.sees("read your past and new messages").await
    }

    /// The two are on one network, and this one hears of the other.
    async fn hears_of(&self, other: &Device) {
        let search = async {
            loop {
                let (here, there) = (
                    self.machine.network.lock().clone(),
                    other.machine.network.lock().clone(),
                );
                if let (Some((_, heard)), Some((service, _))) = (here, there) {
                    return heard.found(NetworkService {
                        addresses: vec!["127.0.0.1".into()],
                        ..service
                    });
                }
                pause().await;
            }
        };
        timeout(SOON, search).await.expect("both look for each other");
    }

    fn rail(&self) -> Vec<String> {
        self.app.home().rail.into_iter().map(|server| server.name).collect()
    }
}

async fn pause() {
    tokio::time::sleep(Duration::from_millis(5)).await;
}

fn start(folder: &TempDir, machine: &Arc<Machine>, calls: &Arc<calls::Painted>) -> Arc<App> {
    let host = Host {
        system: if machine.is_phone { System::Ios } else { System::Macos },
        name: Some("Laptop".into()),
        folder: folder.path().to_str().unwrap().into(),
        cache: folder.path().join("cache").to_str().unwrap().into(),
        shows_calls: true,
        is_silent: true,
    };
    App::start_on(Handle::current(), machine.clone(), Some(calls.clone()), host)
}

fn fields(page: &Page) -> impl Iterator<Item = &crate::Field> {
    let rows = page.sections.iter().flat_map(|section| &section.rows);
    rows.filter_map(|row| match row {
        Row::Field { field } | Row::Color { field, .. } => Some(field),
        _ => None,
    })
}

/// Everything that can be pressed, as its id and what it says.
fn pressable(page: &Page) -> Vec<(String, String)> {
    let mut found: Vec<_> = page.actions.iter().map(of_button).collect();
    for row in page.sections.iter().flat_map(|section| &section.rows) {
        match row {
            Row::Buttons { buttons } => found.extend(buttons.iter().map(of_button)),
            Row::Notice { notice } => found.push(of_button(&notice.button)),
            Row::Link { link } => {
                let itself = link.opens.then(|| (link.id.clone(), link.label.clone()));
                found.extend(itself);
                found.extend(link.button.as_ref().map(of_button));
                found.extend(link.menu.iter().map(|item| (item.id.clone(), item.label.clone())));
            }
            Row::Found { found: message } => {
                found.push((message.id.clone(), words(&message.text)));
                found.extend(message.button.as_ref().map(of_button));
            }
            Row::Sources { sources } => {
                found.extend(sources.iter().map(|source| (source.id.clone(), source.name.clone())));
            }
            Row::Themes { themes, button } => {
                found.push(of_button(button));
                found.extend(themes.iter().map(|theme| (theme.id.clone(), theme.name.clone())));
                found.extend(themes.iter().flat_map(|theme| &theme.buttons).map(of_button));
            }
            Row::Layout { draft, .. } => {
                let hiding = draft.panes.iter().filter_map(|pane| pane.hide.as_ref());
                found.extend(hiding.chain(&draft.hidden).map(of_button));
            }
            _ => {}
        }
    }
    let entries = page
        .nav
        .iter()
        .flat_map(|nav| &nav.groups)
        .flat_map(|group| &group.entries);
    found.extend(entries.map(|entry| (entry.id.clone(), entry.label.clone())));
    found
}

fn of_button(button: &Button) -> (String, String) {
    (button.id.clone(), button.label.clone())
}

fn words(text: &[Span]) -> String {
    text.iter().map(|span| span.text.as_str()).collect()
}

/// Every word on the page.
fn said(page: &Page) -> Vec<String> {
    let mut said = vec![page.title.clone()];
    for section in &page.sections {
        said.extend(section.heading.clone());
        for row in &section.rows {
            match row {
                Row::Heading { text } | Row::Text { text, .. } | Row::Code { text, .. } => said.push(text.clone()),
                Row::Field { field } | Row::Color { field, .. } => {
                    said.push(field.label.clone());
                    said.extend(field.problem.clone().or(field.detail.clone()));
                }
                Row::Switch { label, detail, .. } | Row::Choice { label, detail, .. } => {
                    said.push(label.clone());
                    said.extend(detail.clone());
                }
                Row::Segments { label, .. } => said.push(label.clone()),
                Row::Slider { slider } => said.push(slider.label.clone()),
                Row::Person { name, about, .. } => {
                    said.push(name.clone());
                    said.extend(about.clone());
                }
                Row::Files { files, .. } => said.extend(files.iter().map(|file| file.name.clone())),
                Row::Link { link } => {
                    said.push(link.label.clone());
                    said.extend(link.detail.clone());
                }
                Row::Notice { notice } => said.push(notice.text.clone()),
                Row::Number { label, detail, .. } => said.extend([label.clone(), detail.clone()]),
                Row::Found { found } => {
                    said.push(format!("{} {}", found.author, found.place));
                    said.push(words(&found.text));
                }
                Row::Scanner { without, .. } => said.push(without.clone()),
                Row::Waiting { label } => said.extend(label.clone()),
                Row::Progress { label, .. } => said.push(label.clone()),
                Row::Mark { .. }
                | Row::Picture { .. }
                | Row::Buttons { .. }
                | Row::Words { .. }
                | Row::Preview { .. }
                | Row::Sources { .. }
                | Row::Themes { .. }
                | Row::Theme { .. }
                | Row::Layout { .. } => {}
            }
        }
    }
    said.extend(page.error.clone());
    said.extend(pressable(page).into_iter().map(|(_, label)| label));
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
async fn an_invite_lets_a_person_in_and_a_claim_code_gives_them_their_account_back() {
    let Some(mut server) = RaindropServer::start(&[("registration", "\"invite\"")]) else {
        return;
    };
    let line = server.type_line("invite", "code").expect("an invite");
    println!("{line}");
    let invite = line
        .split_whitespace()
        .find(|word| word.len() > 8 && word.contains('-'));
    let invite = invite.expect("the code").trim_matches(['.', ':', '"']).to_lowercase();
    let first = Device::new();
    first.begins().await;
    first.write_address(&server).await;
    first.press("Connect").await;
    first.sees("This server lets people in by invite.").await;
    first.write("Username", "erin").await;
    first.press("Join").await;
    first.sees("Required").await;
    first.write("Invite code", &invite).await;
    first.press("Join").await;
    first.is_in("127.0.0.1").await;

    // Every device and the words are gone, so somebody new to the server says who they were.
    let second = Device::new();
    second.begins().await;
    second.write_address(&server).await;
    second.press("Connect").await;
    second.press("I have a claim code from the owner").await;
    second.write("Claim code", "RDC1-AAAA").await;
    second.press("Take my account back").await;
    second.sees("That is not a claim code.").await;
    server.type_line("reclaim erin", "Type 'yes'");
    let claim = server.type_line("yes", "RDC1-").expect("a claim code");
    second.write("Claim code", &claim).await;
    second.press("Take my account back").await;
    second.is_in("127.0.0.1").await;
    let name = second.app.open_servers().pop().unwrap().username().borrow().clone();
    assert_eq!(name, "erin");

    first
        .sees("Your account on 127.0.0.1 now belongs to a different identity")
        .await;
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
    laptop.app.clone().open_settings();
    laptop.press("Identity & devices").await;
    laptop.press("Pair a device").await;
    laptop.write("Pairing code", "ABCD").await;
    laptop.press("Continue").await;
    let phone = Device::new();
    phone.press("I use Raindrop on another device").await;
    laptop.pairs(&phone, &server).await;
    phone.is_in("Home").await;

    laptop.is_kept_for_the_words().await;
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
    // About four seconds, where a week is usual. The device adds five of its own.
    let Some(server) = RaindropServer::start(&[("recoveryWaitDays", "0.00005")]) else {
        return;
    };
    let laptop = Device::new();
    let words = laptop.begins().await;
    laptop.joins(&server, "Home", "alice").await;
    let core = &laptop.app.core().shared;
    let open = laptop.open();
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
    laptop.sees("that device joins your account on Home").await;
    laptop.press("It was me").await;
    tablet.is_in("Home").await;
    assert!(laptop.screen().is_none(), "it is asked once");
}
