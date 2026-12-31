//! Replacing the person's identity after a device was stolen while it was unlocked. The old words and, for an account
//! with an authenticator, a code; then new words and a new authenticator, both confirmed before anything changes; then
//! each server in turn.

use std::{collections::BTreeSet, sync::Arc};

use futures_util::future::{BoxFuture, FutureExt};
use raindrop_core::{
    identity::{
        ClientIdentity, authenticator,
        authenticator::new_backup_codes,
        recovery_check::normalize_words,
        replacement::{Replacement, Status},
    },
    person::{Beginning, NoServer},
    servers::{Connection, recover::Stolen},
};
use raindrop_crypto::{
    recovery::RecoveryKey,
    root::{RecoverySeed, RootSecret},
};
use zeroize::Zeroizing;

use super::{lock, settings::authenticator as authenticators, words};
use crate::{
    app::App,
    kit,
    observe::Changes,
    page::{Button, Field, FieldKind, Icon, Link, Page},
    screen::Ui,
    wording,
};

const TYPO: &str = "Those are not 24 valid recovery words. Check for a typo.";
const NOTHING_CHANGED: &str = "Nothing has changed. Your old recovery words still work, and the new ones do not.";

/// For this device's own identity, or for how it went with one that is under way.
///
/// Boxed, as it is opened from deep inside of other screens.
pub fn open(app: &Arc<App>) -> BoxFuture<'_, ()> {
    app.page(|ui| run(ui, None)).map(drop).boxed()
}

/// With `stolen` the person has no device left and came here from their words. Returns once this device has the
/// new identity and they have seen how it goes.
pub async fn run(mut ui: Ui, stolen: Option<Stolen>) {
    let app = ui.app();
    let replacing = app.core().shared.replacing.clone();
    let mut error = None;
    while replacing.current().is_none() {
        ui.show(form(&app, stolen.is_some()).error(&error));
        ui.pressed().await;
        error = match prepare(&mut ui, &stolen).await {
            Ok(()) => None,
            Err(why) => why,
        };
    }
    progress(&mut ui).await;
}

fn form(app: &Arc<App>, is_stolen: bool) -> Page {
    let needs_code = is_stolen
        || app
            .core()
            .shared
            .identity
            .current()
            .is_none_or(|identity| identity.authenticator.is_none());
    let left = if is_stolen { Vec::new() } else { left_out(app) };
    Page::card("Replace my identity")
        .text(
            "Use this if a device was stolen while it was unlocked. Whoever has it holds your identity for good, and \
             signing it out does not take that back. This gives you a new one on every server. You keep your accounts, \
             names and roles.",
        )
        .muted("What the stolen device has already read stays on it.")
        .when(!left.is_empty(), |page| {
            page.text(format!(
                "Not on this device: {}. Your account there would keep the old identity, and whoever has the stolen \
                 device could still use it. If you still use one, add the server back before you go on.",
                left.join(", ")
            ))
        })
        .when(!is_stolen, |page| {
            page.field(Field::new("words", "Current recovery words", FieldKind::Lines))
        })
        .when(needs_code, |page| {
            let field = Field::new("code", "Backup code or authenticator code", FieldKind::Exact);
            page.field(field.detail(
                "Leave empty if you never set up an authenticator. A backup code is better: the other kind lapses while \
                 you save your new words.",
            ))
        })
        .action(Button::main("go on", "Continue"))
}

/// The servers where the account would keep the old identity: hidden here, or removed from all the person's devices,
/// and not listed here. Each by its name and address when the vault knows a name.
fn left_out(app: &App) -> Vec<String> {
    let shared = &app.core().shared;
    let vault = shared.vault.current();
    let listed: BTreeSet<_> = shared.list.all().iter().map(|server| server.address()).collect();
    let removed = vault.servers.values().filter(|server| server.removed);
    let keys: BTreeSet<_> = removed.map(|server| server.key()).chain(shared.list.hidden()).collect();
    let mut left: Vec<_> = keys
        .into_iter()
        .filter(|key| !listed.contains(key))
        .map(|key| match vault.servers.get(&key) {
            Some(known) if !known.name.is_empty() && known.name != known.host => format!("{} ({key})", known.name),
            _ => key,
        })
        .collect();
    left.sort_by_key(|name| name.to_lowercase());
    left
}

/// Everything up to the point of no return, and that. When nothing has changed it fails with what to tell the person, if
/// there is anything.
async fn prepare(ui: &mut Ui, stolen: &Option<Stolen>) -> Result<(), Option<String>> {
    let app = ui.app();
    let shared = &app.core().shared;
    let vault = stolen
        .as_ref()
        .map_or_else(|| shared.vault.current(), |stolen| stolen.vault.clone());
    // Replacing refuses it too, but the person would have new words by then.
    if !shared.vault.has_servers_with(&vault) {
        return Err(Some(NoServer.to_string()));
    }
    let current = shared.identity.current();
    let old_words = match stolen {
        Some(stolen) => stolen.words.clone(),
        None => typed_words(ui, current.as_deref()).await.map_err(Some)?,
    };
    if stolen.is_none() && !ui.work(lock::confirm(&app, "Replace your identity")).await {
        return Err(None);
    }

    let mut servers: BTreeSet<_> = vault.active_servers().map(|server| server.key()).collect();
    // What this device lists counts too: another device may have removed a server that is kept here.
    servers.extend(kit::servers(&app).await);
    let servers = Vec::from_iter(servers);
    let (root, recovery) = (RootSecret::generate(), RecoveryKey::generate());
    words::save(&app, &Zeroizing::new(recovery.to_words()), servers.clone()).await;
    let Some(secret) = app.dialog(authenticators::enter).await.flatten() else {
        return Err(Some(NOTHING_CHANGED.into()));
    };
    let backup_codes = new_backup_codes();
    authenticators::show_codes_for(&app, backup_codes.clone(), servers).await;
    let text = "Every other device is signed out and has to be paired again, and your contacts are told that your \
                security key changed. Your old recovery words and authenticator stop working. This cannot be undone.";
    let yes = Button::danger("replace", "Replace");
    if !app.confirm("Replace your identity now?", text, yes).await {
        return Err(Some(NOTHING_CHANGED.into()));
    }

    let next = ClientIdentity {
        root: Zeroizing::new(*root.as_bytes()),
        recovery_seed: Zeroizing::new(*RecoverySeed::from_recovery_key(&recovery).as_bytes()),
        recovery_updated_at_ms: wording::now_ms(),
        recovery_recipient: Some(*recovery.recipient().as_bytes()),
        authenticator: Some(secret),
    };
    let (old_root, old_authenticator) = match &stolen {
        Some(stolen) => (stolen.root.clone(), None),
        None => match &current {
            Some(current) => (Some(current.root.clone()), current.authenticator.clone()),
            None => (None, None),
        },
    };
    let beginning = Beginning {
        words: old_words,
        next,
        backup_codes,
        old_root,
        old_authenticator,
        code: Some(ui.typed("code")),
        vault,
    };
    let beginning_it = app.clone();
    let begun = app.through(async move { beginning_it.core().begin_replacing(beginning).await });
    let begun = ui.work(begun).await;
    begun.map_err(|error| Some(format!("Could not replace your identity: {error}")))
}

/// The person's old words: the current ones, or an earlier set that some server still knows.
async fn typed_words(ui: &mut Ui, current: Option<&ClientIdentity>) -> Result<Zeroizing<String>, String> {
    let app = ui.app();
    let words = Zeroizing::new(normalize_words(&ui.typed("words")));
    if words.split(' ').count() != 24 {
        return Err("Enter all 24 words.".into());
    }
    let key = RecoveryKey::from_words(&words).map_err(|_| TYPO.to_owned())?;
    let seed = RecoverySeed::from_recovery_key(&key);
    let are_current = current.is_some_and(|identity| identity.recovery_seed.as_slice() == seed.as_bytes());
    if !are_current && !ui.work(app.core().is_guarded_by(&seed)).await {
        return Err(
            "None of your servers knows those words. Use the ones you saved last, or the set before them.".into(),
        );
    }
    Ok(words)
}

/// How far it is, server by server, until the person has seen how it ended, or leaves it to carry on by itself.
async fn progress(ui: &mut Ui) {
    let app = ui.app();
    let core = app.core();
    loop {
        let changes = Changes::of(&app).and(core.shared.replacing.watch());
        let Some(replacement) = core.shared.replacing.current() else {
            return;
        };
        ui.show(how_it_goes(&app, &replacement));
        let pressed = tokio::select! {
            pressed = ui.pressed() => pressed,
            () = changes.any() => continue,
        };
        match pressed.as_str() {
            "done" => {
                let done = app.blocking(|app| app.core().shared.replacing.dismiss()).await;
                app.report(done);
                return;
            }
            "again" => core.retry_replacing(),
            "close" => return,
            other => {
                let Some(id) = other.strip_prefix("words ").map(str::to_owned) else {
                    continue;
                };
                let name = core.shared.list.get(&id).map(|server| server.name).unwrap_or_default();
                if let Some(words) = app.dialog(|ui| other_words(ui, name)).await.flatten() {
                    let trying = app.clone();
                    let tried = app.through(async move { trying.core().replace_with_words(&id, words).await });
                    app.report(ui.work(tried).await);
                }
            }
        }
    }
}

fn how_it_goes(app: &App, replacement: &Replacement) -> Page {
    let is_finished = replacement.is_finished();
    let mut page = Page::card("Replace my identity").text(if is_finished {
        "You have a new identity. Pair your other devices again, and tell the people you talk to that your security key \
         changed because of this."
    } else {
        "You have a new identity, and your servers are taking it on. You can leave this page: it carries on by itself."
    });
    for server in app.core().shared.list.all() {
        let Some(status) = replacement.servers.get(&server.id) else {
            continue;
        };
        let icon = match status {
            Status::Done => Icon::Done,
            Status::Pending => Icon::Timer,
            Status::Unsupported | Status::Refused => Icon::Error,
        };
        let mut link = Link::about(icon, &server.name).detail(describe(app, &server.id, *status));
        if *status == Status::Refused {
            link = link.button(Button::quiet(&format!("words {}", server.id), "Other words"));
        }
        page = page.row(link.into());
    }
    if is_finished {
        page.action(Button::main("done", "Done"))
    } else {
        page.action(Button::main("again", "Try again now"))
            .action(Button::quiet("close", "Close"))
    }
}

fn describe(app: &App, id: &str, status: Status) -> String {
    match status {
        Status::Done => "Replaced. Your old identity is shut out.".into(),
        Status::Unsupported => {
            "Not protected: this server is too old to replace an identity. Use I lost a device to sign the stolen \
             device out there, and ask whoever runs it to update it."
                .into()
        }
        Status::Refused => {
            "Not protected: these recovery words do not guard your account here. Try an earlier set, or ask whoever \
             runs the server for a claim code."
                .into()
        }
        Status::Pending => {
            let server = app.core().server(id);
            let connection = server.map(|server| server.standing().borrow().connection.clone());
            match connection {
                Some(Connection::SignedOut(error)) if authenticator::is_wanted_by(&error.code) => {
                    "Needs a code from your old authenticator, or an old backup code. Open the server to enter it."
                        .into()
                }
                Some(Connection::SignedOut(error)) => format!("Not yet: {error}"),
                Some(Connection::Failed(error)) => format!("Not yet: {error}"),
                _ => "Waiting to reach it. It is done as soon as this device does.".into(),
            }
        }
    }
}

async fn other_words(mut ui: Ui, server: String) -> Option<Zeroizing<String>> {
    loop {
        let page = Page::dialog(format!("Words for {server}"))
            .field(Field::new(
                "words",
                "An earlier set of recovery words",
                FieldKind::Lines,
            ))
            .action(Button::main("try", "Try"))
            .action(Button::cancel());
        if ui.ask(page).await != "try" {
            return None;
        }
        let words = Zeroizing::new(normalize_words(&ui.typed("words")));
        if RecoveryKey::from_words(&words).is_ok() {
            return Some(words);
        }
        ui.complain("words", "Those are not 24 valid recovery words.");
    }
}
