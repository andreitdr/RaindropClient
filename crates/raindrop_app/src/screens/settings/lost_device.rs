//! *I lost a device*: which one, removed everywhere at once, then a new authenticator so that it cannot add itself back.

use std::sync::Arc;

use raindrop_core::{
    identity::{authenticator::new_backup_codes, vault::VaultDevice},
    person::LostResult,
    servers::LostRemoved,
};

use super::authenticator;
use crate::{
    app::App,
    page::{Button, Icon, Link, Page, Row},
    screens::{lock, replace_identity, sync},
};

const DEVICE: &str = "device ";
const ALL: &str = "all";

pub async fn start(app: &Arc<App>) {
    let others = app.blocking(|app| app.core().shared.vault.other_devices()).await;
    let Some(others) = app.report(others) else {
        return;
    };
    let page = which(app, &others);
    let answer = app.dialog(|mut ui| async move { ui.ask(page).await }).await;
    let lost = match answer.as_deref() {
        Some(ALL) => None,
        Some(id) if id.starts_with(DEVICE) => id.strip_prefix(DEVICE).map(str::to_owned),
        _ => return,
    };
    if !lock::confirm(app, "Remove a lost device").await {
        return;
    }
    let removing = app.clone();
    let removed = app.through(async move { removing.core().remove_lost(lost).await });
    let Some(results) = app.report(app.wait("Signing it out…", removed).await) else {
        return;
    };
    if show(app, &results, false).await {
        finish(app).await;
    }
}

fn which(app: &App, others: &[VaultDevice]) -> Page {
    let device = |device: &VaultDevice| {
        let mut link = Link::to(&format!("{DEVICE}{}", device.install_id), Icon::Devices, &device.name);
        // What goes along with it, said before it is chosen.
        link.detail = sync::goes_along(app, &device.install_id);
        Row::from(link)
    };
    let page = Page::dialog("Which device did you lose?").text(
        "It is signed out of every server this device can reach. You then set up a new authenticator, which your other \
         devices stop holding.",
    );
    others
        .iter()
        .map(device)
        .fold(page, Page::row)
        .row(
            Link::to(ALL, Icon::LostDevice, "Every device but this one")
                .detail("The safest choice if you are not sure. Pair the ones you still have again afterwards.")
                .into(),
        )
        .action(Button::cancel())
}

/// The second half: the new authenticator, or, once there is one, the servers that could not be reached before.
pub async fn finish(app: &Arc<App>) {
    let lost = &app.core().shared.lost;
    if lost.pending().is_none() {
        return;
    }
    let results = if lost.new_authenticator().is_some() {
        let trying = app.clone();
        let tried = app.through(async move { trying.core().retry_lock_out().await });
        app.wait("Trying again…", tried).await
    } else {
        let Some(secret) = app.dialog(authenticator::enter).await.flatten() else {
            return;
        };
        let codes = new_backup_codes();
        let (locking, given) = (app.clone(), codes.clone());
        let locked = app.through(async move { locking.core().lock_out(secret, &given).await });
        let Some(results) = app.report(app.wait("Locking it out…", locked).await) else {
            return;
        };
        authenticator::show_codes(app, codes).await;
        results
    };
    if !results.is_empty() && show(app, &results, true).await {
        replace_identity::open(app).await;
    }
}

fn describe(result: &LostResult) -> String {
    let LostRemoved { devices, unidentified } = match &result.done {
        Ok(removed) => *removed,
        Err(why) => return format!("Not done yet: {why} It is tried again when this device next reaches it."),
    };
    let removed = match devices {
        0 => "It was not signed in there.".to_owned(),
        1 => "Signed out.".to_owned(),
        count => format!("{count} devices signed out."),
    };
    match unidentified {
        0 => removed,
        count => {
            format!("{removed} {count} other device(s) could not be told apart, and the lost one may be among them.")
        }
    }
}

/// What happened on each server. Returns whether the person goes on: to the new authenticator, or once the device is
/// locked out, to replacing their identity too.
async fn show(app: &Arc<App>, results: &[LostResult], is_locked_out: bool) -> bool {
    let is_unsure = |result: &LostResult| result.done.as_ref().is_ok_and(|removed| removed.unidentified > 0);
    let title = if is_locked_out {
        "Lost device cut off"
    } else {
        "One more step"
    };
    let mut page = Page::dialog(title).when(!is_locked_out, |page| {
        page.text(
            "The lost device knows your current authenticator and could add itself back. Set up a new one now to stop \
             that.",
        )
    });
    for result in results {
        let is_well = result.done.is_ok() && !is_unsure(result);
        let icon = if is_well { Icon::Done } else { Icon::Error };
        page = page.row(Link::about(icon, &result.server.name).detail(describe(result)).into());
    }
    let page = page
        .when(results.iter().any(is_unsure), |page| {
            page.text("To be sure, choose I lost a device again and remove every device but this one.")
        })
        .stays();
    let page = if is_locked_out {
        page.text(
            "Was it unlocked when it was taken? Then whoever has it also holds your identity. Replace that as well.",
        )
        .action(Button::main("done", "Done"))
        .action(Button::quiet("go on", "Replace my identity"))
    } else {
        page.action(Button::main("go on", "Set up a new authenticator"))
            .action(Button::quiet("done", "Later"))
    };
    let answer = app.dialog(|mut ui| async move { ui.ask(page).await }).await;
    answer.as_deref() == Some("go on")
}
