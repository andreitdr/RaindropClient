//! Somebody's identity key changed: what there is to judge the new one by, and accepting it.

use std::sync::Arc;

use raindrop_core::{
    messages::evidence::{self, Evidence, Listed, Replaced},
    servers::OpenServer,
};

use crate::{
    app::App,
    page::{Button, Icon, Link, Page, Row, Tone},
    screen::Ui,
    wording::{counted, day, fingerprint},
};

/// Before the member's id, in the id of a link here.
pub const REVIEW: &str = "identity ";

/// Shows what is known about the change of `user`'s key, and accepts the new one if the person says so.
pub async fn review(app: &Arc<App>, open: &Arc<OpenServer>, user: &str) {
    app.dialog(|ui| run(ui, open.clone(), user.to_owned())).await;
}

async fn run(mut ui: Ui, open: Arc<OpenServer>, user: String) {
    let Some(groups) = open.groups().borrow().clone() else {
        return;
    };
    let changes = groups.identity_changes();
    let change = changes.borrow().iter().find(|change| change.user_id == user).cloned();
    let Some(change) = change else {
        return;
    };
    let name = open.names().show(&user);
    let page = |evidence: Option<&Evidence>| {
        let mut page = Page::dialog(format!("{name}'s security key changed")).text(format!(
            "This device trusted one key for {name} since it first saw them. They now present a different one. That \
             happens when they replace their identity because a device was stolen, and it is also what somebody \
             pretending to be them would look like."
        ));
        page = match evidence {
            Some(evidence) => rows(evidence, &change, &name).into_iter().fold(page, Page::row),
            None => page.row(Row::Waiting { label: None }),
        };
        page.muted(format!(
            "Compare the new safety number with {name} in person or over a call you trust, or ask them to read you \
             the \"Your identity\" line under Encryption in their server settings, which should match the new key's \
             fingerprint."
        ))
        .text(consequences(&name, change.held_messages, change.left_group_ids.len()))
    };
    let later = || Button::quiet("later", "Not now");
    let mut accept = Button::main("accept", "Accept new key");
    accept.enabled = false;
    ui.show(page(None).action(accept).action(later()));

    let device = open.device().borrow().clone();
    let gathering = evidence::gather(&open.session, device.as_ref(), &change);
    let evidence = tokio::select! {
        evidence = gathering => evidence,
        _ = ui.pressed() => return,
    };
    let Some(evidence) = evidence else {
        let page = page(None).error(&Some("This device is not set up on this server.".into()));
        ui.ask(page.action(later())).await;
        return;
    };
    let accept = match evidence.listed {
        Listed::Another(_) => Button::danger("accept", "Accept new key"),
        _ => Button::main("accept", "Accept new key"),
    };
    if ui.ask(page(Some(&evidence)).action(accept).action(later())).await != "accept" {
        return;
    }
    let accepted = ui.work(groups.accept_identity(&user, &change.presented_key)).await;
    // What the person's other devices offered under this key was passed over, and comes in now.
    ui.core().shared.sync.compare_again();
    ui.say(match accepted {
        Ok(()) => format!("You now trust {name}'s new key."),
        Err(error) => format!("Could not accept the new key: {error}"),
    });
}

fn rows(evidence: &Evidence, change: &raindrop_crypto::store::PendingIdentityChange, name: &str) -> Vec<Row> {
    let mut rows = Vec::new();
    match evidence.trusted_number.clone().zip(change.pinned_key.as_deref()) {
        Some((digits, key)) => rows.push(number("Safety number you trusted until now", digits, key, false)),
        None => rows.push(Row::muted(format!("This device had no key for {name}."))),
    }
    let digits = evidence.presented_number.clone();
    rows.push(number(
        "Safety number with the new key",
        digits,
        &change.presented_key,
        true,
    ));
    rows.push(match &evidence.listed {
        Listed::Another(key) => Row::Text {
            text: format!(
                "The server lists a different key for {name} ({}). Do not accept this one unless {name} confirms it \
                 to you directly.",
                fingerprint(key)
            ),
            tone: Tone::Error,
        },
        Listed::Same => Row::muted(format!(
            "The server lists this same key for {name}. That alone proves nothing: the server could list any key."
        )),
        Listed::Nothing => Row::muted(format!("The server lists no key for {name}.")),
        Listed::Unknown => Row::muted(format!("The server could not be asked which key it lists for {name}.")),
    });
    if let Some((at, how)) = evidence.replaced {
        let what = match how {
            Replaced::WithRecoveryWords => "they replaced their identity with their recovery words",
            Replaced::ByTheOwner => "whoever runs it gave the account to a new identity",
        };
        rows.push(Row::muted(format!(
            "The server says {what} on {}. Ask them whether that is so.",
            day(at)
        )));
    }
    rows
}

fn number(label: &str, digits: String, key: &[u8], strong: bool) -> Row {
    Row::Number {
        label: label.into(),
        digits,
        detail: format!("Key {}", fingerprint(key)),
        strong,
    }
}

fn consequences(name: &str, held: usize, left: usize) -> String {
    let mut text = format!("Accepting trusts this key for {name} from now on");
    if held > 0 {
        let is = if held == 1 { "is" } else { "are" };
        text += &format!(
            ", shows the {} from them that {is} being held",
            counted(held, "message")
        );
    }
    if left > 0 {
        text += &format!(
            ", and puts this device back into {} it was taken out of",
            counted(left, "channel")
        );
    }
    text + ". Not now changes nothing: their messages stay hidden and you stay out of those channels until you decide."
}

/// Leads to the review, from the server's settings.
pub fn link(name: &str, change: &raindrop_crypto::store::PendingIdentityChange) -> Link {
    let mut channels: Vec<_> = change.held_group_ids.iter().chain(&change.left_group_ids).collect();
    channels.sort();
    channels.dedup();
    let held = (change.held_messages > 0).then(|| format!("{} waiting", counted(change.held_messages, "message")));
    let where_ = (!channels.is_empty()).then(|| format!("in {}", counted(channels.len(), "channel")));
    let what: Vec<_> = held.into_iter().chain(where_).collect();
    let review = "Review the new safety number.";
    let detail = match what.join(" ") {
        what if what.is_empty() => review.into(),
        what => format!("{what}. {review}"),
    };
    let id = format!("{REVIEW}{}", change.user_id);
    Link::to(&id, Icon::Warning, format!("{name}'s security key changed"))
        .detail(detail)
        .danger()
}
