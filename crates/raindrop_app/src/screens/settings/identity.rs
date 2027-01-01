//! Who the person is on this device, their other devices, and the ways back in.

use std::{collections::BTreeSet, sync::Arc};

use raindrop_core::{
    identity::{ClientIdentity, UnlockMethod, recovery_check, vault::VaultDevice},
    servers::OpenServer,
};

use super::{authenticator, cloud, lost_device, pair_another, recovery, text};
use crate::{
    app::App,
    page::{Button, Icon, Link, Notice, Row, Section},
    screen::{Act, Ui},
    screens::{lock, replace_identity, sync},
};

/// Before the install id of the device that a button is about.
const SYNC: &str = "sync ";
const STOP_SYNC: &str = "stop syncing ";

/// What can only be read from the disk and the keystore.
pub struct Kept {
    others: Vec<VaultDevice>,
    unlocks: Option<UnlockMethod>,
}

pub async fn kept(app: &Arc<App>) -> Kept {
    app.blocking(|app| {
        let core = app.core();
        Kept {
            others: core.shared.vault.other_devices().unwrap_or_default(),
            unlocks: core.lock.method(app.platform().can_check_owner()).ok(),
        }
    })
    .await
}

/// This device, and how many others there are.
pub fn summary(app: &App, kept: &Kept) -> String {
    let name = app.core().shared.vault.device_name();
    match kept.others.len() {
        0 => name,
        1 => format!("{name} and 1 other device"),
        others => format!("{name} and {others} other devices"),
    }
}

pub fn sections(app: &App, kept: &Kept) -> Vec<Section> {
    let Some(identity) = app.core().shared.identity.current() else {
        return Vec::new();
    };
    let notices = notices(app, &identity, kept);
    let mut sections = Vec::new();
    if !notices.is_empty() {
        sections.push(Section::of(notices));
    }
    sections.push(devices(app, kept));
    sections.push(ways_back(app, &identity));
    sections.push(lock_section(kept));
    sections
}

/// What the person should do something about.
fn notices(app: &App, identity: &ClientIdentity, kept: &Kept) -> Vec<Row> {
    let core = app.core();
    let mut notices = Vec::new();
    let mut add = |icon, text: String, button| {
        let notice = Notice { icon, text, button };
        notices.push(Row::Notice { notice });
    };
    let waiting = core.waiting_recoveries();
    let lost = core.shared.lost.pending();
    let replacement = core.shared.replacing.current();
    if !waiting.is_empty() {
        let servers: BTreeSet<_> = waiting.into_iter().map(|waiting| waiting.server.name).collect();
        let servers = Vec::from_iter(servers).join(", ");
        let text = format!(
            "A new device is waiting to join your account on {servers} without your authenticator. Not you? Stop it, \
             then replace your identity."
        );
        add(Icon::Warning, text, Button::quiet("stop recoveries", "Stop"));
    }
    if let Some(lost) = lost {
        let (text, action) = if lost.has_new_authenticator {
            let left = lost.servers.len();
            let text = format!(
                "Your lost device is still to be cut off on {left} server(s). That is finished when this device next \
                 reaches them."
            );
            (text, "Try now")
        } else {
            let text = "Your lost device can still add itself back. Set up a new authenticator to finish cutting it \
                        off.";
            (text.to_owned(), "Finish")
        };
        add(Icon::LostDevice, text, Button::quiet("finish lost", action));
    }
    if let Some(replacement) = replacement {
        let text = if replacement.is_finished() {
            "Your identity was replaced. See how it went on each server."
        } else {
            "Your identity is still to be replaced on some servers. That is finished when this device next reaches them."
        };
        add(Icon::Renew, text.into(), Button::quiet("replace", "Show"));
    }
    if identity.recovery_recipient.is_none() {
        let text = "Type your current recovery words once, so that they can win your accounts back if a device is \
                    ever stolen.";
        add(Icon::Shield, text.into(), Button::quiet("check words", "Type them"));
    } else if recovery_check::is_due_here(&core.shared.preferences) {
        let text = "Do you still have your recovery words? Check them now, while this device still works.";
        add(Icon::Key, text.into(), Button::quiet("check words", "Check"));
    }
    if kept.others.is_empty() && !is_elsewhere(app) {
        let text = "This is your only device. If you lose it, only your recovery words get you back in. Pair another \
                    device to be safe.";
        add(Icon::Devices, text.into(), Button::quiet("pair", "Pair"));
    }
    notices
}

/// Whether a server knows of another device of the person's, which the vault may not have heard of yet.
fn is_elsewhere(app: &App) -> bool {
    let has_others =
        |open: Arc<OpenServer>| matches!(&*open.devices().borrow(), Some(Ok(devices)) if devices.len() > 1);
    app.open_servers().into_iter().any(has_others)
}

fn icon_of(platform: &str) -> Icon {
    match platform {
        "ios" | "android" => Icon::Phone,
        "macos" | "windows" | "linux" => Icon::Computer,
        _ => Icon::Devices,
    }
}

fn devices(app: &App, kept: &Kept) -> Section {
    let name = app.core().shared.vault.device_name();
    let this = Link::about(icon_of(app.host().system.id()), name)
        .detail("This device")
        .button(Button::quiet("rename device", "Rename"));
    let status = app.core().shared.sync.status().borrow().clone();
    let others = kept.others.iter().map(|device| {
        let (text, offers_sync) = sync::describe(app, &status, &device.install_id);
        let link = Link::about(icon_of(&device.platform), &device.name).detail(text);
        if offers_sync {
            link.button(Button::quiet(&format!("{SYNC}{}", device.install_id), "Sync…"))
        } else {
            link
        }
    });
    let unlisted = sync::unlisted(&status, &kept.others).into_iter().map(|peer| {
        let stop = Button::quiet(&format!("{STOP_SYNC}{}", peer.install_id), "Stop syncing");
        Link::about(Icon::Devices, sync::name_of(peer))
            .detail("Not in your device list")
            .button(stop)
    });
    let pair = Link::to("pair", Icon::Pair, "Pair a device").detail("Enter or scan the code the new device shows");
    let lost = Link::to("lost", Icon::LostDevice, "I lost a device")
        .detail("Sign a lost or stolen device out everywhere and stop it from coming back.");
    let replace = Link::to("replace", Icon::Renew, "Replace my identity")
        .detail("For a device stolen while it was unlocked. Needs your recovery words.");
    let links = [this]
        .into_iter()
        .chain(others)
        .chain(unlisted)
        .chain([pair, lost, replace]);
    Section::of(links.map(Row::from)).headed("Your devices")
}

fn ways_back(app: &App, identity: &ClientIdentity) -> Section {
    let core = app.core();
    let names = core.server_names();
    let older = core.shared.older_words().borrow().clone();
    let older: Vec<_> = older.iter().filter_map(|id| names.get(id).cloned()).collect();
    let holds_authenticator = identity.authenticator.is_some();
    let has_authenticator = !core.shared.vault.current().authenticator_id.is_empty();

    let mut links = vec![
        Link::to("new words", Icon::Key, "New recovery words")
            .detail("The way back in if every device is lost. Replaces your current words."),
    ];
    if !older.is_empty() {
        let detail = format!(
            "Other words than your current ones can still replace your identity on {}. Type them to stop that.",
            older.join(", ")
        );
        links.push(Link::to("retire words", Icon::KeyOff, "Retire older recovery words").detail(detail));
    }
    links.push(
        Link::to("check words", Icon::Check, "Check my recovery words")
            .detail("Type them in to make sure what you saved still works. Nothing is sent anywhere."),
    );
    let authenticator = Link::to("authenticator", Icon::Shield, "Authenticator");
    links.push(if holds_authenticator {
        authenticator
            .detail("On. A device added with your recovery words needs a code.")
            .button(Button::quiet("remove authenticator", "Remove"))
    } else if has_authenticator {
        authenticator.detail("On, but this device does not hold it. Replace it to manage it from here.")
    } else {
        authenticator.detail("Off. Anyone who learns your recovery words could add a device.")
    });
    if holds_authenticator {
        links.push(Link::to("backup codes", Icon::Code, "New backup codes").detail(
            "Codes that stand in for the authenticator if it is lost with your devices. Replaces your current \
                 ones.",
        ));
    }
    let links = links.into_iter().map(Row::from).chain([cloud::row(app)]);
    Section::of(links).headed("Getting back in")
}

fn lock_section(kept: &Kept) -> Section {
    let lock = Link::about(Icon::Lock, "App lock");
    let lock = match kept.unlocks {
        Some(UnlockMethod::System) => lock.detail("Unlocked with this device's fingerprint, face or passcode."),
        Some(UnlockMethod::Pin) => lock
            .detail("Unlocked with your Raindrop PIN.")
            .button(Button::quiet("change pin", "Change PIN")),
        Some(UnlockMethod::NothingYet) | None => lock.detail("Checking…"),
    };
    Section::of([lock.into()])
}

pub async fn act(ui: &mut Ui, act: &Act) {
    let app = ui.app();
    let id = match act {
        Act::Pressed(id) => id,
        Act::Switched(id, on) if id == cloud::SWITCH => return cloud::switch(&app, *on).await,
        _ => return,
    };
    if let Some(device) = id.strip_prefix(SYNC) {
        let others = kept(&app).await.others;
        if let Some(device) = others.into_iter().find(|other| other.install_id == device) {
            sync::approve(&app, device).await;
        }
        return;
    }
    if let Some(device) = id.strip_prefix(STOP_SYNC) {
        return sync::stop(ui, device).await;
    }
    match id.as_str() {
        "rename device" => rename(ui).await,
        "pair" => pair_another::run(ui).await,
        "lost" => lost_device::start(&app).await,
        "finish lost" => lost_device::finish(&app).await,
        "replace" => replace_identity::open(&app).await,
        "stop recoveries" => recovery::stop(ui).await,
        "check words" => recovery::check(&app).await,
        "new words" => recovery::renew(ui).await,
        "retire words" => recovery::retire(ui).await,
        "authenticator" => authenticator::set_up(ui).await,
        "backup codes" => authenticator::renew_codes(ui).await,
        "remove authenticator" => authenticator::remove(ui).await,
        "change pin" => lock::change_pin(&app).await,
        _ => {}
    }
}

async fn rename(ui: &mut Ui) {
    let app = ui.app();
    let name = app.core().shared.vault.device_name();
    let prompt = text::Prompt::new("Name this device", "Name", "Save").starting_as(name);
    let Some(name) = prompt.ask(&app).await.filter(|name| !name.is_empty()) else {
        return;
    };
    let renaming = app.clone();
    let renamed = app.through(async move { renaming.core().rename_device(name).await });
    app.report(renamed.await);
}
