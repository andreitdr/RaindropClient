//! What the app asks by itself over the main view: whether a device that wants in is the person's, and whether what
//! they erased on another of their devices goes from here too. Each waits until nothing else is open.

use std::{collections::BTreeSet, sync::Arc};

use raindrop_core::{person::Waiting, servers::Question};

use crate::{
    app::App,
    observe::Changes,
    page::{Button, Page},
    screens::{replace_identity, sync},
    wording::{day_and_time, keep_label},
};

/// Goes on for as long as the app does.
pub(crate) async fn run(app: Arc<App>) {
    loop {
        let changes = Changes::of(&app).and(app.watch_window());
        if app.is_clear() {
            let unknown = app.core().unknown_recoveries();
            if !unknown.is_empty() {
                about_recoveries(&app, unknown).await;
                continue;
            }
            let arriving = app.core().shared.sync.status().borrow().arriving.clone();
            if let Some(from) = arriving {
                sync::show_arriving(&app, &from).await;
                continue;
            }
            if let Some(question) = next(&app).await {
                about_vault(&app, question).await;
                continue;
            }
        }
        changes.any().await;
    }
}

async fn next(app: &App) -> Option<Question> {
    let questions = app.core().shared.follower.questions().await;
    questions
        .inspect_err(|error| log::warn!("vault: could not tell what to ask: {error}"))
        .ok()?
        .into_iter()
        .next()
}

/// Somebody with the recovery words said that the authenticator is lost, which the person must hear of in time.
async fn about_recoveries(app: &Arc<App>, waiting: Vec<Waiting>) {
    let servers: BTreeSet<_> = waiting.iter().map(|waiting| waiting.server.name.clone()).collect();
    let servers = Vec::from_iter(servers).join(", ");
    // The first gets in soonest.
    let soonest = waiting.first().and_then(|waiting| waiting.recovery.eligible_at);
    let when = soonest
        .and_then(|at| at.try_into().ok())
        .map(day_and_time)
        .unwrap_or_default();
    let page = Page::question("Is a new device yours?")
        .text(format!(
            "Someone used your recovery words on a new device and said they lost your authenticator. Unless you stop \
             it, that device joins your account on {servers} on {when}."
        ))
        .text(
            "If it was not you, stop it now and replace your identity: only that stops the leaked words from working. \
             New words alone do not.",
        )
        .stays()
        .action(Button::danger("stop", "Stop it"))
        .action(Button::quiet("mine", "It was me"));
    let answer = app.dialog(|mut ui| async move { ui.ask(page).await }).await;
    if answer.as_deref() == Some("mine") {
        let noted = app.blocking(move |app| app.core().acknowledge(&waiting)).await;
        app.report(noted);
        return;
    }
    let stopping = app.clone();
    let stopped = app.through(async move { stopping.core().cancel_recoveries().await });
    let text = match stopped.await {
        0 => "Your recovery words are known to someone else: replace your identity now.".to_owned(),
        failed => format!(
            "It is not stopped on {failed} server(s) that could not be reached; try again from Identity & devices. \
             Replace your identity now."
        ),
    };
    if app
        .confirm("Stopped", &text, Button::main("replace", "Replace my identity"))
        .await
    {
        replace_identity::open(app).await;
    }
}

async fn about_vault(app: &Arc<App>, question: Question) {
    let (title, text, yes, no) = match &question {
        Question::RemoveHereToo(server) => {
            let name = &server.name;
            (
                format!("Remove {name} here too?"),
                format!(
                    "{name} was removed on another of your devices. Removing it here erases its messages from this \
                     device. If that was not you, choose Keep and replace your identity in Settings."
                ),
                "Remove",
                "Keep",
            )
        }
        Question::KeepLessHereToo(days) => (
            format!("Keep messages for {} here too?", keep_label(*days)),
            "You chose this on another of your devices. Messages older than that are erased from this device.".into(),
            "Erase older messages",
            "Keep them here",
        ),
    };
    let page = Page::question(title)
        .text(text)
        .stays()
        .action(Button::danger("yes", yes))
        .action(Button::quiet("no", no));
    // It is withdrawn when another device takes back what it did.
    let withdrawn = async {
        loop {
            let changes = Changes::of(app);
            let still = app.core().shared.follower.questions().await;
            if still.is_ok_and(|still| !still.contains(&question)) {
                return;
            }
            changes.any().await;
        }
    };
    let answer = tokio::select! {
        answer = app.dialog(|mut ui| async move { ui.ask(page).await }) => answer,
        () = withdrawn => return,
    };
    let yes = answer.as_deref() == Some("yes");
    let answering = app.clone();
    let answered = app.through(async move { answering.core().answer(question, yes).await });
    app.report(answered.await);
}
