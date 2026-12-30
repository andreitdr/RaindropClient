//! A member's card: who they are, writing to them, their roles, and sending them away.

use std::sync::Arc;

use raindrop_core::{
    members::roles::{self, Kind, Role},
    servers::{OpenServer, permissions},
};

use super::removal;
use crate::{
    app::App,
    observe::Changes,
    page::{Button, Icon, Page, Row, Section},
    screen::{Act, Ui},
};

const ROLE: &str = "role ";

pub async fn open(app: &Arc<App>, open: &Arc<OpenServer>, member: String) {
    app.dialog(|ui| run(ui, open.clone(), member)).await;
}

struct Card {
    member: String,
    name: String,
    is_me: bool,
    /// The ids of the roles they have. `None` until they were read.
    held: Option<Vec<String>>,
    could_not_read: bool,
    error: Option<String>,
}

async fn run(mut ui: Ui, open: Arc<OpenServer>, member: String) {
    let app = ui.app();
    let mut card = Card {
        name: open.names().show(&member),
        is_me: member == open.session.user.user_id,
        member,
        held: None,
        could_not_read: false,
        error: None,
    };
    let mut roles_changed = open.all_roles().watch();
    let mut reading = true;
    loop {
        let mut changes = Changes::new()
            .and(open.names().watch())
            .and(open.roster().watch())
            .and(open.roles().roles().watch())
            .and(open.all_roles().all().watch());
        if let Some(profiles) = open.profiles() {
            changes = changes.and(profiles.watch());
        }
        if let Some(blocked) = open.blocked() {
            changes = changes.and(blocked.members().watch());
        }
        card.name = open.names().show(&card.member);
        ui.show(page(&app, &open, &card));
        let act = tokio::select! {
            held = open.all_roles().of(&card.member), if reading => {
                reading = false;
                card.could_not_read = held.is_err();
                card.held = held.ok().or(card.held.take());
                continue;
            }
            Ok(()) = roles_changed.changed() => {
                reading = true;
                continue;
            }
            () = changes.any() => continue,
            act = ui.act() => act,
        };
        card.error = None;
        let done = match act {
            Act::Pressed(id) => match id.as_str() {
                "message" => match ui.work(open.channels().open_direct(&card.member)).await {
                    Ok(channel) => {
                        app.choose_channel(&open.session.server.id, channel);
                        app.show_members(false);
                        return;
                    }
                    Err(error) => Err(error),
                },
                "block" | "unblock" => set_blocked(&mut ui, &open, &card, id == "block").await,
                "kick" | "ban" => {
                    let removal = match id.as_str() {
                        "kick" => removal::ask_kick(&app, &card.name).await,
                        _ => removal::ask_ban(&app, &card.name).await,
                    };
                    let Some(removal) = removal else {
                        continue;
                    };
                    match ui.work(open.moderation().remove(&card.member, removal)).await {
                        Ok(()) => return,
                        Err(error) => Err(error),
                    }
                }
                _ => return,
            },
            Act::Switched(id, on) => {
                let Some(role) = id.strip_prefix(ROLE) else {
                    continue;
                };
                let roles = open.all_roles();
                let done = match on {
                    true => ui.work(roles.give(role, &card.member)).await,
                    false => ui.work(roles.take(role, &card.member)).await,
                };
                reading = true;
                done
            }
            _ => Ok(()),
        };
        card.error = done.err().map(|error| error.to_string());
    }
}

async fn set_blocked(ui: &mut Ui, open: &OpenServer, card: &Card, block: bool) -> raindrop_core::error::ApiResult<()> {
    let Some(blocked) = open.blocked() else {
        return Ok(());
    };
    if block {
        let text = "Neither of you will be able to write to the other in direct messages. What was said stays. They are \
                    not told.";
        let title = format!("Block {}?", card.name);
        if !ui.app().confirm(&title, text, Button::danger("block", "Block")).await {
            return Ok(());
        }
    }
    ui.work(blocked.set(&card.member, block)).await
}

fn page(app: &App, open: &OpenServer, card: &Card) -> Page {
    let profile = open.profiles().and_then(|profiles| profiles.get(&card.member));
    let about = profile.map(|profile| profile.about.trim().to_owned());
    let mut page = Page::dialog("").row(Row::Person {
        avatar: app.avatar(open, &card.member, &card.name),
        name: card.name.clone(),
        about: about.filter(|about| !about.is_empty()),
    });
    if let Some(blocked) = open.blocked().filter(|_| !card.is_me) {
        let is_blocked = blocked
            .members()
            .get()
            .is_some_and(|blocked| blocked.contains(&card.member));
        let message = Button::outlined("message", "Message").icon(Icon::Direct);
        let (id, label, icon) = match is_blocked {
            true => ("unblock", "Unblock", Icon::Unlocked),
            false => ("block", "Block", Icon::Block),
        };
        page = page.row(Row::Buttons {
            buttons: vec![message.enabled(!is_blocked), Button::quiet(id, label).icon(icon)],
        });
    }
    let mine = open
        .roles()
        .roles()
        .get()
        .map(|mine| mine.permissions)
        .unwrap_or_default();
    let roles: Vec<_> = match (open.all_roles().all().get(), &card.held) {
        (Some(all), Some(held)) => {
            // Everybody has the other one already.
            let given = all.iter().filter(|role| role.kind != Kind::Everyone);
            let note = || Row::muted("Changing roles needs the Manage roles permission.");
            let note = (!roles::can_manage(&mine)).then(note);
            given.map(|role| switch(role, held, &mine)).chain(note).collect()
        }
        _ if card.could_not_read => vec![Row::muted("Their roles could not be read.")],
        _ => vec![Row::Waiting { label: None }],
    };
    page = page.section(Section::of(roles).headed("Roles"));
    let can = |permission| !card.is_me && open.roles().can(permission);
    let kick = can(permissions::KICK_MEMBERS).then(|| Button::outlined("kick", "Kick…").icon(Icon::Timer));
    let ban = can(permissions::BAN_MEMBERS).then(|| Button::quiet_danger("ban", "Ban…").icon(Icon::Block));
    let away: Vec<_> = kick.into_iter().chain(ban).collect();
    page.when(!away.is_empty(), |page| {
        page.section(Section::of([Row::Buttons { buttons: away }]))
    })
    .error(&card.error)
    .action(Button::quiet("close", "Close"))
}

fn switch(role: &Role, held: &[String], mine: &[String]) -> Row {
    Row::Switch {
        id: format!("{ROLE}{}", role.id),
        label: role.name.clone(),
        detail: (role.kind == Kind::Owner).then(|| "Administers this server".into()),
        on: held.contains(&role.id),
        enabled: roles::can_give(mine, &role.permissions),
    }
}
