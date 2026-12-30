//! Proving that whoever holds the device is its owner. An identity is enough to sign in to every server the person is
//! on, so nothing is shown before this, once for each start, and it is asked again before what cannot be taken back.

use std::sync::Arc;

use raindrop_core::identity::{IdentityError, UnlockMethod, pin_problem};

use super::settings::Prompt;
use crate::{
    app::App,
    page::{Button, Field, FieldKind, Mark, Page},
    screen::Ui,
};

const WRONG: &str = "That PIN is not right.";

async fn method(app: &Arc<App>) -> Result<UnlockMethod, IdentityError> {
    app.blocking(|app| app.core().lock.method(app.platform().can_check_owner()))
        .await
}

/// Returns once the app is unlocked.
pub async fn run(mut ui: Ui) {
    let app = ui.app();
    ui.show(cover("Raindrop is locked").row(crate::page::Row::Waiting { label: None }));
    loop {
        let unlocked = match method(&app).await {
            Ok(UnlockMethod::System) => by_system(&mut ui).await,
            Ok(UnlockMethod::Pin) => return by_pin(&mut ui).await,
            Ok(UnlockMethod::NothingYet) => return choose_pin(&mut ui).await,
            Err(error) => {
                let page = cover("Raindrop is locked").error(&Some(error.to_string()));
                ui.ask(page.action(Button::main("again", "Try again"))).await;
                false
            }
        };
        if unlocked {
            return;
        }
    }
}

fn cover(heading: &str) -> Page {
    Page::cover().mark(Mark::Drop).heading(heading)
}

/// The system's own prompt is all there is to it, so it comes by itself. Only once it was put away does a button bring
/// it back.
async fn by_system(ui: &mut Ui) -> bool {
    let app = ui.app();
    ui.show(cover("Raindrop is locked").action(Button::main("unlock", "Unlock")));
    loop {
        if ui.work(app.platform().is_owner("Unlock Raindrop".into())).await {
            app.core().lock.unlock();
            return true;
        }
        ui.pressed().await;
        // It may have been turned off in the system's settings meanwhile.
        if !app.blocking(|app| app.platform().can_check_owner()).await {
            return false;
        }
    }
}

fn pin_field(id: &str, label: &str) -> Field {
    Field::new(id, label, FieldKind::Secret)
}

async fn by_pin(ui: &mut Ui) {
    let mut error = None;
    loop {
        let page = cover("Raindrop is locked")
            .text("Enter your PIN.")
            .field(pin_field("pin", "PIN"));
        ui.ask(page.error(&error).action(Button::main("unlock", "Unlock")))
            .await;
        match try_pin(ui).await {
            Ok(true) => return,
            Ok(false) => error = Some(WRONG.to_owned()),
            Err(why) => error = Some(why.to_string()),
        }
        ui.clear("pin");
    }
}

async fn try_pin(ui: &mut Ui) -> Result<bool, IdentityError> {
    let (app, pin) = (ui.app(), ui.typed_exactly("pin"));
    ui.work(app.blocking(move |app| app.core().lock.unlock_with_pin(&pin)))
        .await
}

async fn choose_pin(ui: &mut Ui) {
    let app = ui.app();
    let mut error = None;
    loop {
        let page = cover("Choose a PIN for Raindrop")
            .text(
                "This device has no fingerprint, face or system lock Raindrop can use, so the app asks for a PIN of \
                 its own each time it opens.",
            )
            .field(pin_field("new", "PIN"))
            .field(pin_field("again", "PIN again"));
        ui.ask(page.error(&error).action(Button::main("set", "Set PIN"))).await;
        let pin = ui.typed_exactly("new");
        if let Some(problem) = pin_problem(&pin) {
            error = Some(problem.to_owned());
        } else if pin != ui.typed_exactly("again") {
            error = Some("The two do not match.".to_owned());
        } else {
            match ui.work(app.blocking(move |app| app.core().lock.set_pin(&pin))).await {
                Ok(()) => return,
                Err(why) => error = Some(why.to_string()),
            }
        }
    }
}

/// Asks again before something that cannot be taken back, which `reason` names. Returns whether it is the owner.
pub async fn confirm(app: &Arc<App>, reason: &str) -> bool {
    match method(app).await {
        Ok(UnlockMethod::System) => app.platform().is_owner(reason.into()).await,
        Ok(UnlockMethod::Pin) => app
            .dialog(|ui| confirm_pin(ui, reason.into()))
            .await
            .unwrap_or_default(),
        // Nobody gets this far without a PIN.
        Ok(UnlockMethod::NothingYet) | Err(_) => false,
    }
}

/// Asks for the PIN there is, and then for another.
pub async fn change_pin(app: &Arc<App>) {
    if !confirm(app, "Change your PIN").await {
        return;
    }
    // Shown as it is typed: it is asked for only once, and a slip would lock the person out.
    let prompt = Prompt::new("New PIN", "At least 6 characters", "Set PIN");
    let Some(pin) = prompt.ask(app).await else {
        return;
    };
    if let Some(problem) = pin_problem(&pin) {
        return app.say(problem);
    }
    let set = app.blocking(move |app| app.core().lock.set_pin(&pin)).await;
    app.report(set);
}

async fn confirm_pin(mut ui: Ui, reason: String) -> bool {
    loop {
        let page = Page::dialog(reason.clone())
            .field(pin_field("pin", "PIN"))
            .action(Button::main("confirm", "Confirm"))
            .action(Button::cancel());
        if ui.ask(page).await == "cancel" {
            return false;
        }
        if matches!(try_pin(&mut ui).await, Ok(true)) {
            return true;
        }
        ui.clear("pin");
        ui.complain("pin", WRONG);
    }
}
