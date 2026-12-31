//! The recovery words: checking them, making new ones, and having the ones before stop working everywhere.

use std::{collections::BTreeSet, sync::Arc};

use raindrop_core::{
    identity::{IdentityError, recovery_check::normalize_words},
    servers::{capabilities, device::Authority},
};
use raindrop_crypto::recovery::RecoveryKey;
use zeroize::Zeroizing;

use super::Prompt;
use crate::{
    app::App,
    kit,
    page::{Button, Field, FieldKind, Page},
    screen::Ui,
    screens::{lock, words},
};

const TYPO: &str = "Those are not 24 valid recovery words. Check for a typo.";

fn words_field() -> Field {
    Field::new("words", "Recovery words", FieldKind::Lines)
}

pub async fn check(app: &Arc<App>) {
    let Some(words) = app.dialog(type_current).await.flatten() else {
        return;
    };
    let checking = app.clone();
    let checked = app.through(async move { checking.core().words_checked(words).await });
    app.say("Those are your current recovery words.");
    app.report(checked.await);
}

/// Returns the current words, once the person typed them.
async fn type_current(mut ui: Ui) -> Option<Zeroizing<String>> {
    let app = ui.app();
    loop {
        let page = Page::dialog("Check my recovery words")
            .text("Type the 24 words you saved. They are checked on this device only.")
            .field(words_field())
            .action(Button::main("check", "Check"))
            .action(Button::cancel());
        if ui.ask(page).await != "check" {
            return None;
        }
        let words = Zeroizing::new(normalize_words(&ui.typed("words")));
        if words.split(' ').count() != 24 {
            ui.complain("words", "Enter all 24 words.");
            continue;
        }
        let typed = words.clone();
        let matching = app.blocking(move |app| app.core().shared.identity.words_match(&typed));
        let problem = match ui.work(matching).await {
            Ok(true) => return Some(words),
            Ok(false) => {
                "These are not your current recovery words. If you made new ones since, use those. If you have lost \
                 them, make new ones now."
                    .into()
            }
            Err(IdentityError::Words(_)) => TYPO.into(),
            Err(error) => error.to_string(),
        };
        ui.complain("words", &problem);
    }
}

enum Old {
    Words(Zeroizing<String>),
    Lost,
}

/// Asks for the words that are to stop working. `are_current` when it is before making new ones, which can also be done
/// without them.
async fn type_old(mut ui: Ui, are_current: bool) -> Option<Old> {
    let (title, text) = if are_current {
        (
            "Your current recovery words",
            "Type them so that they stop working. Without them you can still make new words, but whoever has the old \
             ones can use them to replace your identity.",
        )
    } else {
        ("Older recovery words", "Type the 24 words that are to stop working.")
    };
    loop {
        let page = Page::dialog(title)
            .text(text)
            .field(words_field())
            .action(Button::main("go on", "Continue"))
            .when(are_current, |page| {
                page.action(Button::quiet("lost", "I don't have them"))
            })
            .action(Button::cancel());
        match ui.ask(page).await.as_str() {
            "go on" => {
                let words = Zeroizing::new(normalize_words(&ui.typed("words")));
                if RecoveryKey::from_words(&words).is_ok() {
                    return Some(Old::Words(words));
                }
                ui.complain("words", TYPO);
            }
            "lost" => return Some(Old::Lost),
            _ => return None,
        }
    }
}

pub async fn renew(ui: &mut Ui) {
    let app = ui.app();
    let text = "You are asked for your current words first, so that they stop working on every server this device can \
                reach now. Keep them until the others have been reached too.\n\nIf somebody else may have used them \
                already, replace your identity instead.";
    let yes = Button::main("go on", "Continue");
    if !app.confirm("Make new recovery words?", text, yes).await || !lock::confirm(&app, "Show recovery words").await {
        return;
    }
    let Some(old) = app.dialog(|ui| type_old(ui, true)).await.flatten() else {
        return;
    };
    // Words another device made meanwhile are followed first, so that these are newer.
    ui.work(app.core().sync_all()).await;
    let recovery = RecoveryKey::generate();
    let servers = kit::servers(&app).await;
    words::save(&app, &Zeroizing::new(recovery.to_words()), servers).await;
    let changing = app.clone();
    let changed = app.through(async move { changing.core().change_recovery_key(recovery).await });
    let Some(changed) = app.report(ui.work(changed).await) else {
        return;
    };
    if changed.overtaken {
        let text = "Another of your devices changed your recovery words after you made these, so these new words are \
                    not the ones that work. Do not rely on them. Check the words on this device again under Identity \
                    & devices. If it was not you who changed them, replace your identity.";
        return app.tell("The new words did not take effect", [text.to_owned()]).await;
    }
    hand_over(ui, old, changed.unsealed).await;
}

pub async fn retire(ui: &mut Ui) {
    let app = ui.app();
    let identity = app.core().shared.identity.current();
    if identity.is_none_or(|identity| identity.recovery_recipient.is_none()) {
        return app.say("Check your current recovery words first.");
    }
    let Some(old) = app.dialog(|ui| type_old(ui, false)).await.flatten() else {
        return;
    };
    let unsealed = ui.work(app.core().sync_all()).await;
    hand_over(ui, old, unsealed).await;
}

/// Has every server that can be reached take the current words in the place of the `old` ones, and says where those
/// still work.
async fn hand_over(ui: &mut Ui, old: Old, unsealed: BTreeSet<String>) {
    let app = ui.app();
    let core = app.core();
    let old = match &old {
        Old::Words(words) => Some(words.as_str()),
        Old::Lost => None,
    };
    let mut unreached = core.server_names();
    let mut left = Vec::new();
    for open in ui.work(core.reach_ready()).await {
        let id = &open.session.server.id;
        let name = unreached.remove(id).unwrap_or_default();
        if !open.session.offers(capabilities::IDENTITY_REPLACEMENT) {
            continue;
        }
        let mut code: Option<String> = None;
        let authority = loop {
            if let Ok(authority) = ui.work(core.hand_over(&open, old, code.as_deref())).await {
                break authority;
            }
            let title = match code {
                None => format!("Code for {name}"),
                Some(_) => "That code is not right".into(),
            };
            let typed = Prompt::new(title, "Authenticator or backup code", "Continue");
            code = typed.ask(&app).await.filter(|code| !code.is_empty());
            if code.is_none() {
                break Authority::Other;
            }
        };
        if authority != Authority::Current {
            left.push(name);
        }
    }

    let names = core.server_names().into_iter();
    let unsealed: Vec<_> = names
        .filter(|(id, _)| unsealed.contains(id) && !unreached.contains_key(id))
        .map(|(_, name)| name)
        .collect();
    let unreached: Vec<_> = unreached.into_values().collect();
    if left.is_empty() && unreached.is_empty() && unsealed.is_empty() {
        return app.say("Your older recovery words no longer work anywhere.");
    }
    let mut paragraphs = Vec::new();
    if !left.is_empty() {
        paragraphs.push(format!(
            "Older words can still replace your identity on {}. Use \"Retire older recovery words\" with the words that \
             server knows.",
            left.join(", ")
        ));
    }
    if !unsealed.is_empty() {
        paragraphs.push(format!(
            "Your older recovery words can still recover your account on {}, until this device next reaches them.",
            unsealed.join(", ")
        ));
    }
    if !unreached.is_empty() {
        paragraphs.push(format!(
            "These could not be reached: {}. When they can be, \"Retire older recovery words\" appears under Identity & \
             devices.",
            unreached.join(", ")
        ));
    }
    paragraphs.push("If somebody else knows your older words, replace your identity.".into());
    app.tell("Older words still work in some places", paragraphs).await;
}

/// Stops every device that waits to be added without an authenticator code.
pub async fn stop(ui: &mut Ui) {
    let app = ui.app();
    let text = "It will never be let in without a code. If you started it on a new device yourself, that device then \
                needs a code from your authenticator, a backup code, or pairing from this one.";
    let yes = Button::danger("stop", "Stop it");
    if !app.confirm("Stop the waiting device?", text, yes).await {
        return;
    }
    let stopping = app.clone();
    let stopped = app.through(async move { stopping.core().cancel_recoveries().await });
    app.say(match ui.work(stopped).await {
        0 => "Stopped. If it was not you, replace your identity.".to_owned(),
        failed => format!("Stopped, except on {failed} server(s) that could not be reached."),
    });
}
