//! One server's settings: the person's name there, its encryption, and the ways out.

use std::sync::Arc;

use chrono::{DateTime, Local};
use raindrop_core::servers::{Connection, OpenServer, ServerProfile, capabilities, device::DeviceState};
use raindrop_proto::v1::Device;

use super::username;
use crate::{
    app::App,
    page::{Button, Icon, Link, Row, Section},
    screen::{Act, Ui},
    screens::{identity_change, moderation, remove, reports, roles},
    wording::fingerprint,
};

const REVOKE: &str = "revoke ";

fn open_one(app: &App, server: &ServerProfile) -> Option<Arc<OpenServer>> {
    app.core().server(&server.id)?.open()
}

pub fn sections(app: &App, server: &ServerProfile) -> Vec<Section> {
    let about = Link::about(Icon::Server, &server.name).detail(server.address());
    let mut sections = vec![Section::of([about.into()])];
    let open = open_one(app, server);
    if let Some(open) = &open {
        let username = Link::to("username", Icon::Account, "Username").detail(&*open.username().borrow());
        sections.push(Section::of([username.into()]).headed("Your account"));
        if roles::is_there(open) {
            sections.push(Section::of(members(open)).headed("Members"));
        }
    }
    sections.push(Section::of(encryption(app, server, open.as_deref())).headed("Encryption"));
    let leave = Link::to("leave", Icon::Leave, "Leave server")
        .detail("Leave for good, keeping or erasing your account there.")
        .danger();
    let remove = Link::to("remove", Icon::Remove, "Remove server…")
        .detail("This device forgets it, or all of yours do. Your account stays on the server.");
    sections.push(Section::of([leave.into(), remove.into()]).headed("Leave this server"));
    sections
}

fn members(open: &OpenServer) -> Vec<Row> {
    let roles = Link::to("roles", Icon::Shield, "Roles")
        .detail("What members of this server may do, and who holds which role.");
    let mut rows = vec![roles.into()];
    if moderation::is_there(open) {
        let link = Link::to("moderation", Icon::Block, "Removed members and invites")
            .detail("Who is kicked or banned, and the invites that let new members in.");
        rows.push(link.into());
    }
    if open.reports(true).is_some() {
        let detail = match reports::waiting(open) {
            Some(waiting) => format!(
                "Messages members reported to the administrators. {}.",
                waiting.description
            ),
            None => "Messages members reported to the administrators.".into(),
        };
        rows.push(
            Link::to("reports", Icon::Flag, "Reported messages")
                .detail(detail)
                .into(),
        );
    }
    rows
}

fn encryption(app: &App, server: &ServerProfile, open: Option<&OpenServer>) -> Vec<Row> {
    let name = &server.name;
    let Some(open) = open else {
        let standing = app
            .core()
            .server(&server.id)
            .map(|server| server.standing().borrow().connection.clone());
        return vec![
            match standing {
                Some(Connection::Failed(why)) => {
                    Link::about(Icon::Error, format!("Encryption on {name} is unavailable")).detail(why.to_string())
                }
                Some(Connection::SignedOut(_)) => not_set_up(name),
                _ => return vec![Row::Waiting { label: None }],
            }
            .into(),
        ];
    };
    if !open.session.offers(capabilities::DEVICES) {
        let label = format!("{name} does not offer end-to-end encryption");
        return vec![Link::about(Icon::Unlocked, label).into()];
    }
    let device = match &*open.device().borrow() {
        Some(DeviceState::Ready(device)) => device.clone(),
        Some(DeviceState::Replaced { .. }) => return vec![not_set_up(name).into()],
        None => return vec![Row::Waiting { label: None }],
    };
    let identity = format!("Your identity: {}", fingerprint(&device.user_identity_key));
    let mut rows = vec![
        Link::about(Icon::Lock, format!("End-to-end encrypted on {name}"))
            .detail(identity)
            .into(),
    ];
    if let Some(groups) = &*open.groups().borrow() {
        let changes = groups.identity_changes();
        let changes = changes.borrow();
        for change in &*changes {
            let name = open.names().show(&change.user_id);
            rows.push(identity_change::link(&name, change).into());
        }
    }
    match &*open.devices().borrow() {
        None => rows.push(Row::Waiting { label: None }),
        Some(Err(error)) => rows.push(Row::muted(format!("Could not list devices: {error}"))),
        Some(Ok(devices)) => rows.extend(devices.iter().map(|listed| {
            let is_this = listed.device_id == device.device_id;
            let link = Link::about(Icon::Devices, device_label(listed, is_this)).detail(added(listed));
            if is_this {
                link.into()
            } else {
                let remove = Button::quiet(&format!("{REVOKE}{}", listed.device_id), "Remove");
                link.button(remove).into()
            }
        })),
    }
    rows
}

fn not_set_up(name: &str) -> Link {
    Link::about(Icon::Lock, "This device is not set up yet").detail(format!("Open {name} to set it up."))
}

fn device_label(device: &Device, is_this: bool) -> String {
    if is_this {
        return "This device".into();
    }
    let short: String = device.device_id.chars().take(8).collect();
    format!("Device {short}")
}

fn added(device: &Device) -> String {
    let at = device.created_at.unwrap_or_default();
    let at = DateTime::from_timestamp(at.seconds, 0).unwrap_or_default();
    format!("Added {}", at.with_timezone(&Local).format("%Y-%m-%d"))
}

pub async fn act(ui: &mut Ui, server: &ServerProfile, act: &Act) {
    let Act::Pressed(id) = act else {
        return;
    };
    let app = ui.app();
    match id.as_str() {
        "username" => {
            if let Some(open) = open_one(&app, server) {
                username::change(&app, open).await;
            }
        }
        "roles" | "moderation" | "reports" => {
            if let Some(open) = open_one(&app, server) {
                match id.as_str() {
                    "roles" => roles::open(&app, &open).await,
                    "moderation" => moderation::open(&app, &open).await,
                    _ => reports::open(&app, &open).await,
                }
            }
        }
        "leave" => remove::leave(&app, server.clone()).await,
        "remove" => remove::remove(&app, server.clone()).await,
        _ => {
            if let Some(device) = id.strip_prefix(REVOKE) {
                revoke(ui, server, device).await;
            } else if let Some((user, open)) = id.strip_prefix(identity_change::REVIEW).zip(open_one(&app, server)) {
                identity_change::review(&app, &open, user).await;
            }
        }
    }
}

async fn revoke(ui: &mut Ui, server: &ServerProfile, device: &str) {
    let app = ui.app();
    let text = format!(
        "It will be signed out and lose access to encrypted messages on {}.",
        server.name
    );
    let yes = Button::danger("remove", "Remove");
    if !app.confirm("Remove this device?", &text, yes).await {
        return;
    }
    if let Some(open) = open_one(&app, server) {
        app.report(ui.work(open.revoke_device(device)).await);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_fingerprint_is_eight_groups_of_four() {
        let key: Vec<u8> = (0..32).collect();
        assert_eq!(fingerprint(&key), "0001 0203 0405 0607 0809 0A0B 0C0D 0E0F");
    }
}
