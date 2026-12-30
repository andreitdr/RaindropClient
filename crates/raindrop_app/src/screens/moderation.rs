//! Who is out of a server for now, and the invites that let new members in.

use std::sync::Arc;

use futures_util::future::{BoxFuture, FutureExt};
use raindrop_core::{
    error::{ApiError, ApiResult},
    members::{Invite, Removed},
    servers::{OpenServer, permissions},
};

use crate::{
    app::App,
    observe::Changes,
    page::{Button, Icon, Link, Page, Row, Section},
    screen::{Act, Ui},
    wording::moment,
};

const BACK: &str = "back ";
const WITHDRAW: &str = "withdraw ";

pub fn open<'a>(app: &'a Arc<App>, open: &Arc<OpenServer>) -> BoxFuture<'a, ()> {
    let open = open.clone();
    app.page(|ui| run(ui, open)).map(drop).boxed()
}

fn sees_removed(open: &OpenServer) -> bool {
    open.roles().can(permissions::KICK_MEMBERS) || open.roles().can(permissions::BAN_MEMBERS)
}

fn makes_invites(open: &OpenServer) -> bool {
    open.roles().can(permissions::CREATE_INVITES)
}

/// Whether there is anything here for the person.
pub fn is_there(open: &OpenServer) -> bool {
    sees_removed(open) || makes_invites(open)
}

/// What was read last.
#[derive(Default)]
struct Lists {
    removed: Option<ApiResult<Vec<Removed>>>,
    invites: Option<ApiResult<Vec<Invite>>>,
}

async fn read(open: &OpenServer) -> Lists {
    let moderation = open.moderation();
    let removed = async {
        match sees_removed(open) {
            true => Some(moderation.removed().await),
            false => None,
        }
    };
    let invites = async {
        match makes_invites(open) {
            true => Some(moderation.invites().await),
            false => None,
        }
    };
    let (removed, invites) = tokio::join!(removed, invites);
    Lists { removed, invites }
}

async fn run(mut ui: Ui, open: Arc<OpenServer>) {
    let app = ui.app();
    let mut lists = Lists::default();
    let mut is_read = false;
    // The id and the code of an invite made here, as only now anybody knows it.
    let mut made: Option<(String, String)> = None;
    let mut error = None;
    loop {
        let changes = Changes::new()
            .and(open.names().watch())
            .and(open.roles().roles().watch());
        ui.show(page(&open, &lists, is_read, made.as_ref(), &error));
        let act = tokio::select! {
            now = read(&open), if !is_read => {
                (lists, is_read) = (now, true);
                continue;
            }
            () = changes.any() => continue,
            act = ui.act() => act,
        };
        let Act::Pressed(id) = act else {
            continue;
        };
        let moderation = open.moderation();
        let done: ApiResult<()> = if id == "invite" {
            ui.work(moderation.invite()).await.map(|invite| made = Some(invite))
        } else if id == "copy" {
            if let Some((_, code)) = &made {
                app.platform().copy(code.clone());
                app.say("Copied.");
            }
            continue;
        } else if let Some(invite) = id.strip_prefix(WITHDRAW) {
            made.take_if(|(id, _)| id == invite);
            ui.work(moderation.withdraw(invite)).await
        } else if let Some(member) = id.strip_prefix(BACK) {
            let name = name(&open, &lists, member);
            let yes = Button::main("back", "Let back in");
            let text = "They can sign in again straight away.";
            if !app.confirm(&format!("Let {name} back in?"), text, yes).await {
                continue;
            }
            ui.work(moderation.let_back_in(member)).await
        } else {
            continue;
        };
        error = done.err().map(|why: ApiError| why.to_string());
        is_read = false;
    }
}

fn name(open: &OpenServer, lists: &Lists, member: &str) -> String {
    let removed = lists.removed.iter().flatten().flatten();
    let named = removed.into_iter().find(|removed| removed.user_id == member);
    let named = named.and_then(|removed| removed.name.clone());
    named.unwrap_or_else(|| open.names().show(member))
}

fn page(
    open: &OpenServer,
    lists: &Lists,
    is_read: bool,
    made: Option<&(String, String)>,
    error: &Option<String>,
) -> Page {
    let mut sections = Vec::from_iter(Section::error(error));
    let waiting = || vec![Row::Waiting { label: None }];
    if sees_removed(open) {
        let rows = match &lists.removed {
            Some(Ok(removed)) if removed.is_empty() => vec![Row::muted("Nobody is kicked or banned.")],
            Some(Ok(removed)) => removed.iter().map(|removed| out(open, lists, removed)).collect(),
            Some(Err(why)) => vec![Row::muted(format!("The list could not be read: {why}"))],
            None if is_read => Vec::new(),
            None => waiting(),
        };
        sections.push(Section::of(rows).headed("Kicked and banned"));
    }
    if makes_invites(open) {
        let is_closed = open.session.info.registration.as_deref() == Some("invite");
        let intro = match is_closed {
            true => "Nobody new joins this server without an invite. Members who left come back without one.",
            false => "Anyone who can reach this server may join it; an invite only records who brought whom.",
        };
        sections.push(Section::of([Row::muted(intro)]).headed("Invites"));
        if let Some((_, code)) = made {
            let copy = Button::quiet("copy", "Copy").icon(Icon::Copy);
            sections.push(Section::of([
                Row::Code {
                    text: code.clone(),
                    qr: None,
                },
                Row::muted("Give this to the person joining. It is shown only now."),
                Row::Buttons { buttons: vec![copy] },
            ]));
        }
        let make = Link::to("invite", Icon::AddMember, "Make an invite").detail("For any number of people, for a week");
        let mut rows = vec![make.into()];
        match &lists.invites {
            Some(Ok(invites)) => rows.extend(invites.iter().map(invite)),
            Some(Err(why)) => rows.push(Row::muted(format!("The invites could not be read: {why}"))),
            None if is_read => {}
            None => rows.extend(waiting()),
        }
        sections.push(Section::of(rows));
    }
    Page::settings("Removed members and invites", sections)
}

fn out(open: &OpenServer, lists: &Lists, removed: &Removed) -> Row {
    let (icon, lasts) = match removed.until_ms {
        Some(until) => (Icon::Timer, format!("Kicked until {}", moment(until))),
        None => (Icon::Block, "Banned until lifted".into()),
    };
    let detail = match &removed.reason {
        Some(reason) => format!("{lasts} · {reason}"),
        None => lasts,
    };
    let back = Button::quiet(&format!("{BACK}{}", removed.user_id), "Let back in");
    let name = name(open, lists, &removed.user_id);
    Link::about(icon, name).detail(detail).button(back).into()
}

fn invite(invite: &Invite) -> Row {
    let uses = match invite.max_uses {
        Some(most) => format!("{} of {most} joined", invite.uses),
        None => format!("{} joined", invite.uses),
    };
    let until = invite
        .until_ms
        .map_or("until withdrawn".into(), |at| format!("until {}", moment(at)));
    let withdraw = Button::quiet(&format!("{WITHDRAW}{}", invite.id), "Withdraw");
    Link::about(Icon::Code, format!("Made {}", moment(invite.created_at_ms)))
        .detail(format!("{uses} · works {until}"))
        .button(withdraw)
        .into()
}
