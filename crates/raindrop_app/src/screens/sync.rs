//! The person's own devices keeping each other the same: what is said of each, letting one in by the number on both
//! screens, and a history on its way from one to the other.

use std::{collections::BTreeSet, sync::Arc, time::Duration};

use parking_lot::Mutex;
use raindrop_core::{
    device_sync::{Connected, SyncStatus, peers::SyncPeer, session::Stage},
    identity::vault::{Vault, VaultDevice},
};
use tokio::{
    sync::watch,
    time::{Instant, sleep_until},
};

use super::lock;
use crate::{
    app::App,
    page::{Button, Page, Row, Tone},
    platform::System,
    screen::{Act, Ui},
    wording,
};

/// How long two devices may take to meet before the person is told why they might not.
const TO_MEET: Duration = Duration::from_secs(15);
/// How long a device is looked for before the person is told what to do when it is not found.
const TO_BE_FOUND: Duration = Duration::from_secs(10);

/// What to do when the system does not let the app look for devices.
fn why_unavailable(app: &App) -> &'static str {
    match app.host().system {
        System::Ios | System::Macos => {
            "Raindrop may not use your local network. Allow it in the system settings, under Privacy & Security → Local \
             Network."
        }
        System::Android | System::Windows | System::Linux => "This device cannot look for others on the network.",
    }
}

/// What to say of the device with this install id, and whether there is something to do about it.
pub(super) fn describe(app: &App, status: &SyncStatus, id: &str) -> (String, bool) {
    let is_approved = status.approved.contains_key(id);
    // An approved device by the key it was approved with; one that is not by what is asking, which is only what it says.
    let asking = status.connected_as(id).next();
    if !is_approved {
        let text = match asking {
            Some(_) => "On this network, and asking to share messages with this device",
            // Only while it is not on the network: one that is, and asks, is approved by its number, whatever happened
            // before.
            None if status.removed.contains(id) => "Removed before. Choose Sync… to add it again.",
            None => "Paired. Does not share its messages with this device",
        };
        return (text.into(), true);
    }
    let connected = status.connection_of(id);
    let has_new_key = connected.is_none() && asking.is_some();
    let is_turned_away = status.is_turned_away_by(id);
    let stage = connected.map(|connected| connected.stage);
    let text = match stage {
        Some(Stage::UpToDate) => "Connected. Both hold the same".into(),
        Some(Stage::Copying) => match connected.and_then(part) {
            Some(part) => format!("Copying messages… {}%", percent(part)),
            None => "Copying messages…".into(),
        },
        Some(Stage::WaitingThere) => "Connected. Choose Sync on that device too".into(),
        _ if has_new_key => "On this network with a new key, and asking to share messages with this device".into(),
        _ if is_turned_away => "Does not let this device in. Choose Sync… to be added again.".into(),
        _ if status.is_unavailable => why_unavailable(app).into(),
        _ => match status.last_synced.get(id) {
            Some(at) => format!("Last the same as this device {}", ago(*at, wording::now_ms())),
            None => "Syncs when both are on the same network".into(),
        },
    };
    // Also for an approved one that does not approve this one: it has the number to show, or this device has to start
    // again.
    (
        text,
        has_new_key || is_turned_away || stage == Some(Stage::WaitingThere),
    )
}

/// How much of what it has was looked at, once that is known.
fn part(device: &Connected) -> Option<f64> {
    (device.total > 0).then(|| (device.done as f64 / device.total as f64).min(1.))
}

fn percent(part: f64) -> u32 {
    (part * 100.) as u32
}

fn ago(at_ms: i64, now_ms: i64) -> String {
    match (now_ms - at_ms).max(0) / 60_000 {
        0 => "just now".into(),
        minutes @ 1..60 => format!("{minutes} min ago"),
        minutes if minutes < 24 * 60 => format!("{} h ago", minutes / 60),
        _ => format!("on {}", wording::short_day(at_ms)),
    }
}

/// The devices this one syncs with that no entry of the vault shows: the person sees every device that gets their
/// messages.
pub(super) fn unlisted<'a>(status: &'a SyncStatus, listed: &[VaultDevice]) -> Vec<&'a SyncPeer> {
    let is_listed = |peer: &SyncPeer| listed.iter().any(|device| device.install_id == peer.install_id);
    status.approved.values().filter(|peer| !is_listed(peer)).collect()
}

pub(super) fn name_of(peer: &SyncPeer) -> &str {
    match peer.device_name.trim() {
        "" => "Unnamed device",
        _ => &peer.device_name,
    }
}

/// Up to four names in quotation marks, as the vault has them.
fn names<'a>(vault: &Vault, peers: impl IntoIterator<Item = &'a SyncPeer>) -> Option<(String, bool)> {
    let name = |peer: &SyncPeer| {
        let known = vault.devices.get(&peer.install_id);
        format!("\"{}\"", known.map_or_else(|| name_of(peer), |device| &device.name))
    };
    let names: Vec<_> = peers.into_iter().map(name).collect();
    let (shown, last) = match names.as_slice() {
        [] => return None,
        [one] => return Some((one.clone(), false)),
        [first @ .., last] if first.len() < 4 => (first, last.clone()),
        [first @ .., _] => (&first[..3], format!("{} others", first.len() - 2)),
    };
    Some((format!("{} and {last}", shown.join(", ")), true))
}

/// Which devices this one also stops syncing with when the one with this install id is removed.
pub(super) fn goes_along(app: &App, id: &str) -> Option<String> {
    let shared = &app.core().shared;
    let (names, are_many) = names(&shared.vault.current(), &shared.sync.introduced_through(id))?;
    Some(if are_many {
        format!("{names} were added through it and have to be paired again.")
    } else {
        format!("{names} was added through it and has to be paired again.")
    })
}

/// Stops syncing with one that is not in the person's list of devices.
pub(super) async fn stop(ui: &mut Ui, id: &str) {
    let app = ui.app();
    let sync = app.core().shared.sync.clone();
    let Some(peer) = sync.status().borrow().approved.get(id).cloned() else {
        return;
    };
    let mut text = "Your devices no longer share messages with it. To sync with it again, pair it again.".to_owned();
    if let Some(others) = goes_along(&app, id) {
        text = format!("{text} {others}");
    }
    let title = format!("Stop syncing with \"{}\"?", name_of(&peer));
    if app.confirm(&title, &text, Button::danger("stop", "Stop syncing")).await {
        let forgotten = app.through(async move { sync.forget(Some(&peer.install_id)).await });
        app.report(ui.work(forgotten).await);
    }
}

/// Asks whether to pair the device that calls itself `name`, and whether it gets the messages this one holds. `None`
/// for no.
pub(super) async fn ask_to_pair(app: &Arc<App>, name: &str) -> Option<bool> {
    let title = format!("Pair \"{name}\"?");
    let answer = app.dialog(|mut ui| async move {
        let mut has_history = true;
        loop {
            let read = if has_history {
                "your past and new messages"
            } else {
                "new messages"
            };
            let page = Page::dialog(title.clone())
                .text(format!(
                    "It will be able to sign in to every server you are on, read {read} and pair further devices. Only \
                     continue if this is your device and you are looking at the code on its screen."
                ))
                .row(Row::Switch {
                    id: "history".into(),
                    label: "Copy my message history".into(),
                    detail: Some(
                        "Straight to it over the network both are on. The two then stay the same whenever they meet."
                            .into(),
                    ),
                    on: has_history,
                    enabled: true,
                })
                .action(Button::main("pair", "Pair"))
                .action(Button::cancel());
            ui.show(page);
            match ui.act().await {
                Act::Switched(_, on) => has_history = on,
                Act::Pressed(id) => return (id == "pair").then_some(has_history),
                _ => {}
            }
        }
    });
    answer.await.flatten()
}

/// How far a history has got on its way, on either side of it.
struct Transfer<'a> {
    name: &'a str,
    is_connected: bool,
    part: Option<f64>,
    /// What to say once all of it is there, above and below.
    finished: Option<(&'a str, String)>,
}

impl Transfer<'_> {
    fn page(self, waited_long: bool) -> Page {
        let name = self.name;
        if let Some((title, text)) = self.finished {
            return Page::dialog(title).text(text).action(Button::main("done", "Done"));
        }
        let text = if self.is_connected {
            "Keep Raindrop open on both devices. You can use it meanwhile.".into()
        } else if waited_long {
            format!(
                "Not connected to \"{name}\" yet. Put both devices on the same Wi-Fi and keep Raindrop open on each. If \
                 they ask to use the local network, allow it. Guest and office networks may keep devices apart. Your \
                 messages copy by themselves the next time the two meet."
            )
        } else {
            format!("Looking for \"{name}\". Keep both devices on the same Wi-Fi, with Raindrop open and unlocked.")
        };
        let part = self.part.filter(|_| self.is_connected);
        Page::dialog("Copying your messages")
            .text(text)
            .row(Row::Progress {
                label: "Messages copied".into(),
                part,
            })
            .when(part.is_some(), |page| {
                page.muted(format!("{}%", percent(part.unwrap_or_default())))
            })
            .action(Button::quiet("hide", "Hide"))
    }
}

/// Shows how far it has got until the person puts it away. Closing it changes nothing: the copying goes on, now or the
/// next time the two devices meet.
async fn watch_transfer(app: &Arc<App>, page: impl Fn(&SyncStatus, bool) -> Page) {
    let mut status = app.core().shared.sync.status();
    let watched = app.dialog(|mut ui| async move {
        let patience = Instant::now() + TO_MEET;
        let mut waited_long = false;
        loop {
            let page = page(&status.borrow_and_update(), waited_long);
            ui.show(page.stays());
            tokio::select! {
                _ = ui.pressed() => return,
                Ok(()) = status.changed() => {}
                () = sleep_until(patience), if !waited_long => waited_long = true,
            }
        }
    });
    watched.await;
}

/// On the device that paired another: its history going over. `known` are the devices that were approved before, so the
/// new one is the other.
pub(super) async fn show_going(app: &Arc<App>, name: &str, known: BTreeSet<String>) {
    watch_transfer(app, |status, waited_long| {
        let mut new = status.approved.keys().filter(|id| !known.contains(*id));
        let device = new.find_map(|id| status.connection_of(id));
        let has_everything = device.is_some_and(|device| device.gave_everything);
        let part = device.filter(|device| device.to_give > 0);
        let transfer = Transfer {
            name,
            is_connected: device.is_some(),
            part: part.map(|device| (device.given as f64 / device.to_give as f64).min(1.)),
            finished: has_everything.then(|| {
                let text = format!(
                    "\"{name}\" now has everything this device has. The two stay the same whenever they are on one \
                     network."
                );
                ("Your messages are copied", text)
            }),
        };
        transfer.page(waited_long)
    })
    .await;
}

/// On a device that was just paired: its history arriving from the one with this install id.
pub(crate) async fn show_arriving(app: &Arc<App>, from: &str) {
    watch_transfer(app, |status, waited_long| {
        let device = status.connection_of(from);
        let name = status
            .approved
            .get(from)
            .map_or("your other device", |peer| &peer.device_name);
        let is_finished = device.is_some_and(|device| device.stage == Stage::UpToDate);
        let transfer = Transfer {
            name,
            is_connected: device.is_some_and(|device| device.stage != Stage::WaitingThere),
            part: device.and_then(part),
            finished: is_finished.then(|| {
                let text = match device.map_or(0, |device| device.messages) {
                    0 => format!("This device has everything \"{name}\" has."),
                    1 => format!("One message came over from \"{name}\"."),
                    count => format!("{} messages came over from \"{name}\".", wording::thousands(count)),
                };
                ("Your messages are here", text)
            }),
        };
        transfer.page(waited_long)
    })
    .await;
    app.core().shared.sync.stop_watching();
}

/// Every key that claimed one device's id while the person looked at it.
#[derive(Default)]
struct Claims(BTreeSet<[u8; 32]>);

impl Claims {
    fn note(&mut self, status: &SyncStatus, id: &str) {
        let mut claiming = status.connected_as(id).map(|device| device.key).peekable();
        if claiming.peek().is_some() {
            self.0.extend(claiming);
            // The device approved under that id is here as well: that makes two.
            self.0.extend(status.connection_of(id).map(|device| device.key));
        }
    }

    /// The person cannot tell which of two is theirs, and a device does not show up with two keys while somebody looks
    /// at it.
    fn are_many(&self) -> bool {
        self.0.len() > 1
    }
}

/// Lets a device that was not paired from here share messages with this one. It may have been paired before devices
/// could, or have joined with the recovery words, which somebody else may have: so the person checks that the device
/// found is theirs by comparing a number on both screens.
///
/// For a device that is approved here already it is the other half of that: the number to compare while that one
/// approves this one, or, when it turns this one away, the way to start again.
pub(super) async fn approve(app: &Arc<App>, device: VaultDevice) {
    let sync = app.core().shared.sync.clone();
    let claims = Mutex::new(Claims::default());
    claims.lock().note(&sync.status().borrow(), &device.install_id);
    // Every change counts, also while something is asked over the dialog: a key that came and went is still another.
    let noting = async {
        let mut status = sync.status();
        while status.changed().await.is_ok() {
            claims.lock().note(&status.borrow_and_update(), &device.install_id);
        }
        std::future::pending().await
    };
    let _searching = sync.search();
    let status = sync.status();
    tokio::select! {
        _ = app.dialog(|ui| compare(ui, status, &device, &claims)) => {}
        () = noting => {}
    }
}

async fn compare(mut ui: Ui, mut status: watch::Receiver<SyncStatus>, device: &VaultDevice, claims: &Mutex<Claims>) {
    let app = ui.app();
    let (id, name) = (device.install_id.as_str(), device.name.as_str());
    let mut patience = Instant::now() + TO_BE_FOUND;
    let mut waited_long = false;
    let mut was_banned = false;
    loop {
        let now = status.borrow_and_update().clone();
        claims.lock().note(&now, id);
        let looking = Looking {
            app: &app,
            status: &now,
            id,
            name,
            waited_long,
            was_banned,
        };
        ui.show(if claims.lock().are_many() {
            Page::dialog(looking.title()).text(format!(
                "Another device also says that it is \"{name}\". Do not go on: make new recovery words, and find out \
                 which device has your old ones."
            ))
            .action(Button::quiet("cancel", "Close"))
        } else {
            looking.page()
        });
        let pressed = tokio::select! {
            pressed = ui.pressed() => pressed,
            Ok(()) = status.changed() => continue,
            () = sleep_until(patience), if !waited_long => {
                waited_long = true;
                continue;
            }
        };
        match pressed.as_str() {
            // Of the connection that was on the screen: a new one of the same key brings a new number.
            "same" => {
                let Some(found) = now.connected_as(id).next().cloned() else {
                    continue;
                };
                if !lock::confirm(&app, &format!("Share your messages with {name}")).await {
                    continue;
                }
                let sync = app.core().shared.sync.clone();
                let approving = app.through(async move { sync.approve(&found).await });
                match app.report(ui.work(approving).await) {
                    Some(true) => {
                        // The person has it, and let it in again: it is not lost.
                        if let Err(error) = app.core().shared.lost.found(id) {
                            log::warn!("devices: could not note that one was found: {error}");
                        }
                        return;
                    }
                    Some(false) => was_banned = true,
                    None => {}
                }
            }
            "start again" => {
                if start_again(&mut ui).await {
                    (patience, waited_long) = (Instant::now() + TO_BE_FOUND, false);
                }
            }
            _ => return,
        }
    }
}

/// Asks, and then gives this device a new key. It goes on looking, with it.
async fn start_again(ui: &mut Ui) -> bool {
    let app = ui.app();
    let shared = &app.core().shared;
    let approved = shared.sync.status().borrow().approved.clone();
    let mut text = "Your other devices have to approve this one again, by comparing the number. Your messages and \
                    servers stay."
        .to_owned();
    if let Some((names, _)) = names(&shared.vault.current(), approved.values()) {
        text = format!("{text} It stops syncing with {names} until they approve it again.");
    }
    let yes = Button::main("start again", "Start again");
    if !app.confirm("Start again on this device?", &text, yes).await {
        return false;
    }
    let sync = shared.sync.clone();
    let started = app.through(async move { sync.start_over().await });
    app.report(ui.work(started).await).is_some()
}

/// What the dialog says of the device that is looked for.
struct Looking<'a> {
    app: &'a App,
    status: &'a SyncStatus,
    id: &'a str,
    name: &'a str,
    waited_long: bool,
    /// Its key was removed before, which is a ban on the key, so only a new one brings the device back.
    was_banned: bool,
}

impl Looking<'_> {
    fn title(&self) -> String {
        format!("Sync with \"{}\"", self.name)
    }

    fn page(&self) -> Page {
        let is_approved = self.status.approved.contains_key(self.id);
        let asking = self.status.connected_as(self.id).next();
        let page = Page::dialog(self.title());
        match asking.and_then(|device| device.check_number.as_deref()) {
            Some(number) => self.ask(page, number, is_approved),
            None => {
                let approved = (is_approved && asking.is_none()).then(|| self.of_approved(page.clone()));
                approved.flatten().unwrap_or_else(|| self.look(page, asking.is_some()))
            }
        }
    }

    /// For a device that is approved here, by the key it was approved with: it either has to approve this one, turns
    /// it away, or is in step by now. `None` when there is nothing to say of it but that it is being looked for.
    fn of_approved(&self, page: Page) -> Option<Page> {
        let name = self.name;
        let connected = self.status.connection_of(self.id);
        let number = connected.and_then(|device| device.check_number.as_deref());
        let page = match (connected.map(|device| device.stage), number) {
            (Some(Stage::WaitingThere), Some(number)) => page
                .text(format!(
                    "This device lets \"{name}\" in already, and \"{name}\" has to do the same. Choose Sync… there, and \
                     check that it shows this number:"
                ))
                .row(digits(number))
                .text("If it shows another number, do not continue there, and make new recovery words."),
            (Some(Stage::Copying | Stage::UpToDate), _) => {
                page.text(format!("This device and \"{name}\" keep each other the same now."))
            }
            (None, _) if self.status.is_turned_away_by(self.id) => page
                .text(format!(
                    "\"{name}\" does not let this device in: this one was removed there, or on another device of yours. \
                     Start again on this device. Then choose Sync… on \"{name}\" too, and compare the number."
                ))
                .row(start_again_button()),
            _ => return None,
        };
        Some(page.action(Button::quiet("cancel", "Close")))
    }

    fn look(&self, page: Page, is_there: bool) -> Page {
        let name = self.name;
        let mut page = page.text(format!(
            "On \"{name}\", open Raindrop, then Settings → Identity & devices, and choose Sync… there too. Both have to \
             be on the same network."
        ));
        if self.status.is_unavailable {
            let (text, tone) = (why_unavailable(self.app).into(), Tone::Error);
            page = page.row(Row::Text { text, tone });
        } else {
            page = page.waiting("Looking for it…");
        }
        // A device that connects is not banned, so this is only for one nothing is heard from.
        if !self.status.is_unavailable && !is_there {
            let was_removed = self.status.removed.contains(self.id);
            if was_removed {
                page = page.text(format!(
                    "You removed \"{name}\" before, or another device of yours did. On \"{name}\", choose Sync… and then \
                     Start again on this device."
                ));
            }
            // Also then: the other may know the same of this one, and neither could start again.
            if self.waited_long {
                page = page
                    .text(if was_removed {
                        "If it was this device that was removed, start again here instead."
                    } else {
                        "Not found? If one of the two was removed from your devices before, it has to start again with \
                         a new key. Do this on the one that was removed."
                    })
                    .row(start_again_button());
            }
        }
        page.action(Button::cancel())
    }

    fn ask(&self, page: Page, number: &str, is_approved: bool) -> Page {
        let name = self.name;
        let page = page
            .when(is_approved, |page| {
                page.text(format!(
                    "This is a new key for \"{name}\". It has one only if you chose Start again on it."
                ))
            })
            .text(format!(
                "Does \"{name}\" show this number as well? It is new each time the two connect, so look at both screens \
                 together."
            ))
            .row(digits(number))
            .text(
                "If it does, the two copy each other's messages and stay the same from now on. If it shows another \
                 number, or nothing, this is not your device: do not continue, and make new recovery words.",
            );
        if self.was_banned {
            let error = format!(
                "This device was removed before, so it is not let in again. On \"{name}\", choose Sync… and then Start \
                 again on this device."
            );
            return page.error(&Some(error)).action(Button::quiet("cancel", "Close"));
        }
        page.action(Button::main("same", "It shows the same"))
            .action(Button::cancel())
    }
}

fn digits(number: &str) -> Row {
    Row::Number {
        label: String::new(),
        digits: number.replace(' ', ""),
        detail: String::new(),
        strong: true,
    }
}

fn start_again_button() -> Row {
    Row::Buttons {
        buttons: vec![Button::quiet("start again", "Start again on this device")],
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn devices_are_named_and_the_many_are_counted() {
        let peers: Vec<_> = (1..=6)
            .map(|n| SyncPeer {
                install_id: format!("{n}"),
                key: [n; 32],
                device_name: if n == 2 { " ".into() } else { format!("D{n}") },
                approved_at_ms: 1,
                introduced_by: Vec::new(),
                earlier_keys: Vec::new(),
            })
            .collect();
        let vault = Vault::default().with_device(VaultDevice {
            install_id: "1".into(),
            name: "Phone".into(),
            platform: "ios".into(),
            updated_at: 1,
            device_ids: Default::default(),
            removed: false,
        });
        let say = |count: usize| names(&vault, &peers[..count]).map(|(names, _)| names);
        assert_eq!(say(0), None);
        assert_eq!(say(1).unwrap(), "\"Phone\"");
        assert_eq!(say(2).unwrap(), "\"Phone\" and \"Unnamed device\"");
        assert_eq!(say(4).unwrap(), "\"Phone\", \"Unnamed device\", \"D3\" and \"D4\"");
        assert_eq!(say(5).unwrap(), "\"Phone\", \"Unnamed device\", \"D3\" and 2 others");
        assert_eq!(say(6).unwrap(), "\"Phone\", \"Unnamed device\", \"D3\" and 3 others");
    }

    #[test]
    fn how_long_ago_is_said_in_the_largest_unit_that_fits() {
        let minute = 60_000;
        let now = 1_780_315_200_000;
        for (passed, said) in [
            (-5, "just now"),
            (minute - 1, "just now"),
            (minute, "1 min ago"),
            (60 * minute - 1, "59 min ago"),
            (60 * minute, "1 h ago"),
            (24 * 60 * minute - 1, "23 h ago"),
        ] {
            assert_eq!(ago(now - passed, now), said);
        }
        assert!(ago(now - 48 * 60 * minute, now).starts_with("on May "));
    }
}
