//! The first thing a fresh install shows. This device needs the person's identity before it can sign in anywhere: a new
//! one, the one another of their devices holds, or the one their recovery words open.

use std::sync::Arc;

use raindrop_core::identity::IdentityError;
use zeroize::Zeroizing;

use super::{pair, recover, settings::cloud, words};
use crate::{
    app::App,
    page::{Button, Mark, Page},
    screen::Ui,
};

/// Returns once there is an identity.
pub async fn run(mut ui: Ui) {
    let app = ui.app();
    let mut error = None;
    let copy = app.core().shared.cloud.restorable().await;
    loop {
        let page = Page::cover()
            .mark(Mark::FallingDrop)
            .heading("Welcome to Raindrop")
            .muted(
                "There are no passwords here. You are recognised by your devices: this one is unlocked with your \
                 fingerprint, face or PIN, and signs in to your servers for you.",
            )
            .when(copy.is_some(), |page| {
                let store = cloud::store(&app);
                page.text(format!("Your Raindrop identity is backed up in {store}."))
                    .action(Button::main("restore", format!("Restore from {store}")))
            })
            .error(&error)
            .action(match copy {
                Some(_) => Button::outlined("new", "I'm new to Raindrop"),
                None => Button::main("new", "I'm new to Raindrop"),
            })
            .action(Button::outlined("pair", "I use Raindrop on another device"))
            .action(Button::quiet("recover", "Use my recovery words"));
        error = None;
        match ui.ask(page).await.as_str() {
            "new" => match ui.work(create(&app)).await {
                Ok(new) => {
                    words::save(&app, &new, Vec::new()).await;
                    return cloud::offer(&app).await;
                }
                Err(why) => error = Some(format!("Could not set this device up: {why}")),
            },
            "restore" => {
                let Some(copy) = copy.clone() else {
                    continue;
                };
                let restoring = app.clone();
                let restored = app.through(async move { restoring.core().restore(copy).await });
                match ui.work(restored).await {
                    Ok(()) => return,
                    Err(why) => error = Some(format!("Could not restore your identity: {why}")),
                }
            }
            "pair" if app.page(pair::run).await.is_some() => return,
            "recover" if app.page(recover::run).await.is_some() => return,
            _ => {}
        }
    }
}

/// Makes a new person, whom the app is then unlocked for: the system's prompt would only be in the way of their new
/// words. Where the system cannot check them they still choose a PIN.
async fn create(app: &Arc<App>) -> Result<Zeroizing<String>, IdentityError> {
    app.blocking(|app| {
        let words = app.core().shared.identity.create()?;
        if app.platform().can_check_owner() {
            app.core().lock.unlock();
        }
        Ok(words)
    })
    .await
}
