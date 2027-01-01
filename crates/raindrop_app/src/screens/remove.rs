//! Taking a server off this device, and leaving one for good.

use std::sync::Arc;

use raindrop_core::{
    app::{Removal, Removed},
    servers::{Connection, OpenServer, ServerProfile},
};

use super::lock;
use crate::{
    app::App,
    page::{Button, Page, Row},
    screen::{Act, Ui},
};

/// Asks, and then removes `server`: from this device, or from all of the person's when they have others. It needs
/// nothing from the server, so it works when that is gone. The account stays there.
pub async fn remove(app: &Arc<App>, server: ServerProfile) {
    let others = app.blocking(|app| app.core().shared.vault.other_devices()).await;
    let has_others = others.is_ok_and(|others| !others.is_empty());
    let page = Page::question(format!("Remove {}?", server.name))
        .text(
            "This takes the server off this device, along with the messages stored here for it. Your account stays on \
             the server: only your paired devices or your recovery words can sign back in to it, and you can add the \
             server again at any time.",
        )
        .when(has_others, |page| {
            page.text(
                "Removing it from all your devices erases its messages on each of them too, once you say so there. \
                 Nothing brings those back.",
            )
        })
        .action(Button::danger(
            "here",
            if has_others { "Only this device" } else { "Remove" },
        ))
        .when(has_others, |page| {
            page.action(Button::quiet_danger("everywhere", "All my devices"))
        })
        .action(Button::cancel());
    let answer = app.dialog(|mut ui| async move { ui.ask(page).await }).await;
    let removal = match answer.as_deref() {
        Some("here") => Removal::Here,
        Some("everywhere") => Removal::Everywhere,
        _ => return,
    };
    let removing = app.clone();
    let removed = app.through(async move { removing.core().remove(&server.id, removal).await });
    match removed.await {
        Ok(Removed::NobodyTold) => {
            app.say("Your other devices hear of this when they are next on the same network.");
        }
        Ok(Removed::Done | Removed::UnderWay) => {}
        Err(error) => app.say(format!("Could not remove the server: {error}")),
    }
}

/// Asks whether the account is to be erased, has the person prove that it is them, and leaves `server`. It stays open
/// when the server refuses, and says why.
pub async fn leave(app: &Arc<App>, server: ServerProfile) {
    app.dialog(|ui| leave_dialog(ui, server)).await;
}

async fn leave_dialog(mut ui: Ui, server: ServerProfile) {
    let app = ui.app();
    let (mut erase, mut error) = (false, None);
    loop {
        let page = Page::dialog(format!("Leave {}?", server.name))
            .text(if erase {
                "Your username is erased on the server right away. Messages you sent stay, shown as from an unknown \
                 member."
            } else {
                "The server keeps your account, inactive, for as long as its owner retains data, then erases it. Your \
                 username stays reserved until then."
            })
            .muted("The server is removed from this device either way.")
            .row(Row::Switch {
                id: "erase".into(),
                label: "Erase my account".into(),
                detail: None,
                on: erase,
                enabled: true,
            })
            .error(&error)
            .action(Button::danger("leave", "Leave server"))
            .action(Button::cancel());
        ui.show(page);
        match ui.act().await {
            Act::Switched(_, on) => {
                erase = on;
                continue;
            }
            Act::Pressed(id) if id == "leave" => {}
            Act::Pressed(_) => return,
            _ => continue,
        }
        let Some(open) = ui.work(session(&app, &server.id)).await else {
            error = Some(
                "This device is not signed in to this server. Sign in to leave it, or remove it from this device."
                    .into(),
            );
            continue;
        };
        if !ui.work(lock::confirm(&app, &format!("Leave {}", server.name))).await {
            continue;
        }
        let leaving = app.clone();
        let left = app.through(async move { leaving.core().leave(&open.session, erase).await });
        match ui.work(left).await {
            Ok(()) => return,
            Err(why) => error = Some(why.to_string()),
        }
    }
}

/// The server's session, once it is known whether there is one: right after a start it is still being opened.
async fn session(app: &Arc<App>, id: &str) -> Option<Arc<OpenServer>> {
    let server = app.core().server(id)?;
    let mut standing = server.standing();
    let settled = standing.wait_for(|standing| !standing.trying).await.ok()?;
    match &settled.connection {
        Connection::Open(open) => Some(open.clone()),
        _ => None,
    }
}
