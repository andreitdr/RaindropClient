//! Getting an identity back with the 24 recovery words, when every device is gone.

use std::{collections::BTreeSet, sync::Arc};

use futures_util::future::FutureExt;
use raindrop_core::{
    identity::{recovery_check::normalize_words, vault::VaultServer},
    servers::recover::{Stolen, find_stolen, recover},
};

use super::{address, replace_identity};
use crate::{
    app::App,
    page::{Button, Field, FieldKind, Page, Row},
    screen::{Act, Ui},
};

/// Returns once this device holds the identity. A server may then still ask for an authenticator code: the words alone
/// are not the account.
pub async fn run(mut ui: Ui) {
    let app = ui.app();
    let (mut error, mut was_stolen) = (None, false);
    loop {
        let page = Page::card("Recover your identity")
            .text("Enter one server you were on and the 24 words you saved when you set Raindrop up.");
        let page = address::fields(page)
            .field(Field::new("words", "Recovery words", FieldKind::Lines))
            .row(Row::Switch {
                id: "stolen".into(),
                label: "A device of mine was stolen".into(),
                detail: Some("You get a new identity, and whoever has the device is shut out of your accounts.".into()),
                on: was_stolen,
                enabled: true,
            })
            .error(&error)
            .action(Button::main("recover", "Recover"));
        ui.show(page);
        match ui.act().await {
            Act::Pressed(_) => {}
            Act::Switched(_, on) => {
                was_stolen = on;
                continue;
            }
            _ => continue,
        }
        error = None;
        let address = address::read(&ui);
        let words = ui.typed("words");
        if normalize_words(&words).split(' ').count() != 24 {
            ui.complain("words", "Enter all 24 words");
            continue;
        }
        let Some((host, port)) = address else {
            continue;
        };
        app.platform().allow_reaching(host.clone()).await;
        if was_stolen {
            match ui.work(find_stolen(&host, port, &words)).await {
                Ok(stolen) => {
                    if replace(&mut ui, stolen).await {
                        return;
                    }
                }
                Err(why) => error = Some(why.to_string()),
            }
            continue;
        }
        let recovered = match ui.work(recover(&host, port, &words)).await {
            Ok(recovered) => recovered,
            Err(why) => {
                error = Some(why.to_string());
                continue;
            }
        };
        let taking = app.clone();
        let taken = app.through(async move { taking.core().take_recovered(recovered).await });
        match ui.work(taken).await {
            Ok(()) => return,
            Err(why) => error = Some(why.to_string()),
        }
    }
}

/// The old identity is not taken on at all: what can be had of it goes straight to being replaced. Returns whether this
/// device has the new one.
async fn replace(ui: &mut Ui, stolen: Stolen) -> bool {
    let app = ui.app();
    let others = stolen.others();
    let chosen = if others.is_empty() {
        Some(BTreeSet::new())
    } else {
        app.dialog(|ui| ask_which_are_theirs(ui, others)).await.flatten()
    };
    let Some(chosen) = chosen else {
        return false;
    };
    let Some(stolen) = app.report(ui.work(stolen.keep(&chosen)).await) else {
        return false;
    };
    app.page(|ui| replace_identity::run(ui, Some(stolen))).boxed().await;
    // Also when they left while the servers were still at it.
    has_identity(&app)
}

fn has_identity(app: &Arc<App>) -> bool {
    app.core().shared.identity.current().is_some()
}

/// Which of the servers that a recovered copy lists are the person's own. The copy came from a place that the stolen
/// device could have written to, so one that they do not know may be somebody else's. Returns the `host:port` of each
/// that is left on.
async fn ask_which_are_theirs(mut ui: Ui, servers: Vec<VaultServer>) -> Option<BTreeSet<String>> {
    let mut kept: BTreeSet<_> = servers.iter().map(VaultServer::key).collect();
    loop {
        let mut page = Page::dialog("Are these your servers?").text(
            "These servers come from a copy that the stolen device could have changed. Turn off any you do not \
             recognise: your new authenticator and backup codes are not sent to them.",
        );
        for server in &servers {
            let key = server.key();
            page = page.row(Row::Switch {
                label: if server.name.is_empty() {
                    key.clone()
                } else {
                    server.name.clone()
                },
                detail: Some(if server.removed {
                    format!("{key}. Removed from all your devices")
                } else {
                    key.clone()
                }),
                on: kept.contains(&key),
                enabled: true,
                id: key,
            });
        }
        ui.show(
            page.stays()
                .action(Button::main("go on", "Continue"))
                .action(Button::cancel()),
        );
        match ui.act().await {
            Act::Switched(key, true) => drop(kept.insert(key)),
            Act::Switched(key, false) => drop(kept.remove(&key)),
            Act::Pressed(id) => return (id == "go on").then_some(kept),
            _ => {}
        }
    }
}
