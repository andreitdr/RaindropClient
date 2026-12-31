//! The authenticator that a device added with the recovery words must have too, and the codes that stand in for it.

use std::{sync::Arc, time::SystemTime};

use raindrop_core::identity::authenticator::{base32, code, new_backup_codes, new_secret, provisioning_uri};
use zeroize::Zeroizing;

use crate::{
    app::App,
    kit::{self, Kit},
    page::{Button, Field, FieldKind, Icon, Page, Row},
    qr::Qr,
    screen::Ui,
    screens::lock,
};

/// How long the app on the phone shows one code.
const STEP: std::time::Duration = std::time::Duration::from_secs(30);

pub async fn set_up(ui: &mut Ui) {
    let app = ui.app();
    if !lock::confirm(&app, "Set up an authenticator").await {
        return;
    }
    let Some(secret) = app.dialog(enter).await.flatten() else {
        return;
    };
    let codes = new_backup_codes();
    let (setting, given) = (app.clone(), codes.clone());
    let set = app.through(async move { setting.core().set_authenticator(secret, &given).await });
    if app.report(ui.work(set).await).is_some() {
        show_codes(&app, codes).await;
    }
}

/// Returns the secret once the person's authenticator has it, which a code from there shows.
pub(in crate::screens) async fn enter(mut ui: Ui) -> Option<Zeroizing<Vec<u8>>> {
    let app = ui.app();
    let secret = new_secret();
    let key = base32(&secret);
    loop {
        let page = Page::dialog("Set up an authenticator")
            .text(
                "Scan this with an authenticator app, or type the key into it. Then enter the 6-digit code the app \
                 shows.",
            )
            .muted(
                "If the app is on your phone, losing the phone loses it too. Keep the backup codes you are shown next \
                 somewhere else.",
            )
            .row(Row::Code {
                qr: Qr::new(&provisioning_uri(&secret)),
                text: key.clone(),
            })
            .row(Row::Buttons {
                buttons: vec![Button::quiet("copy", "Copy key").icon(Icon::Copy)],
            })
            .field(Field::new("code", "Code", FieldKind::Number))
            .stays()
            .action(Button::main("on", "Turn on"))
            .action(Button::cancel());
        match ui.ask(page).await.as_str() {
            "copy" => app.platform().copy(key.clone()),
            "on" => {
                let typed: String = ui.typed("code").split_whitespace().collect();
                let now = SystemTime::now();
                // The one before is still on the screen of somebody who types slowly.
                if [now, now - STEP].into_iter().any(|time| code(&secret, time) == typed) {
                    return Some(secret);
                }
                ui.complain("code", "That code does not match.");
            }
            _ => return None,
        }
    }
}

pub async fn renew_codes(ui: &mut Ui) {
    let app = ui.app();
    let text = "Your current backup codes stop working on every server this device can reach now. A server that \
                cannot be reached keeps the old ones until you do this again.";
    let yes = Button::main("go on", "Continue");
    if !app.confirm("Make new backup codes?", text, yes).await || !lock::confirm(&app, "Make new backup codes").await {
        return;
    }
    let codes = new_backup_codes();
    let (renewing, given) = (app.clone(), codes.clone());
    let renewed = app.through(async move { renewing.core().renew_backup_codes(&given).await });
    match app.report(ui.work(renewed).await) {
        Some(0) => app.say("No server could be reached. Try again when online."),
        Some(_) => show_codes(&app, codes).await,
        None => {}
    }
}

/// Shows them once, with the servers this device knows on the emergency kit.
pub async fn show_codes(app: &Arc<App>, codes: Vec<String>) {
    let servers = kit::servers(app).await;
    show_codes_for(app, codes, servers).await;
}

pub(in crate::screens) async fn show_codes_for(app: &Arc<App>, codes: Vec<String>, servers: Vec<String>) {
    let text = codes.join("\n");
    let kit = Kit {
        backup_codes: codes,
        servers,
        ..Kit::default()
    };
    let page = Page::dialog("Save your backup codes")
        .text(
            "Each works once in place of an authenticator code, if you lose the authenticator and every device. They \
             are not shown again. Keep them apart from your recovery words.",
        )
        .row(Row::Code {
            text: text.clone(),
            qr: None,
        })
        .row(Row::Buttons {
            buttons: vec![Button::quiet("copy", "Copy").icon(Icon::Copy), kit::button()],
        })
        .stays()
        .action(Button::main("saved", "I saved them"));
    app.dialog(|mut ui| async move {
        let (app, mut outcome) = (ui.app(), None);
        loop {
            match ui.ask(kit::told(page.clone(), &outcome)).await.as_str() {
                "copy" => app.platform().copy(text.clone()),
                kit::SAVE => outcome = ui.work(kit::save(&app, &kit)).await,
                _ => return,
            }
        }
    })
    .await;
}

pub async fn remove(ui: &mut Ui) {
    let app = ui.app();
    let text = "Your recovery words alone will then be enough to add a device to your accounts.";
    let yes = Button::danger("remove", "Remove");
    if !app.confirm("Remove the authenticator?", text, yes).await
        || !lock::confirm(&app, "Remove the authenticator").await
    {
        return;
    }
    let removing = app.clone();
    let removed = app.through(async move { removing.core().remove_authenticator().await });
    app.report(ui.work(removed).await);
}
