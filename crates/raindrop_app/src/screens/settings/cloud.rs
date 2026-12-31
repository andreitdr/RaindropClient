//! The opt-in copy of the identity in iCloud Keychain or Google's Block Store. Turning it on is a trade that the person
//! makes knowingly: no words are needed on a new phone, in exchange for trusting that account.

use std::sync::Arc;

use raindrop_core::person::cloud::CloudStatus;

use crate::{
    app::App,
    page::{Button, Icon, Link, Row},
    platform::System,
    screens::lock,
};

pub const SWITCH: &str = "cloud backup";

/// What the place is called in the middle of a sentence.
pub fn store(app: &App) -> &'static str {
    match app.host().system {
        System::Android => "your Google Account",
        _ => "iCloud Keychain",
    }
}

pub fn row(app: &App) -> Row {
    let store = store(app);
    let status = app.core().shared.cloud.status().borrow().clone();
    let detail = match &status {
        CloudStatus::Unsupported => {
            return Link::about(Icon::Cloud, "Cloud backup")
                .detail(
                    "Not available on this computer. Your recovery words, and the emergency kit, are the way back in \
                     here.",
                )
                .into();
        }
        CloudStatus::On => {
            "On. A new device signed in to the same account gets your identity back without the recovery \
                            words."
                .to_owned()
        }
        CloudStatus::Off => "Off. With it on, a new device signed in to the same account gets your identity back \
                             without the recovery words."
            .into(),
        CloudStatus::OtherIdentity => "A different Raindrop identity is backed up there. Turning this on replaces it \
                                       with this one."
            .into(),
        CloudStatus::NeedsScreenLock => {
            "Set a screen lock on this phone first: without one, Google cannot encrypt the \
                                         backup end to end, so none is kept."
                .into()
        }
        CloudStatus::Unavailable(why) => {
            let store = capitalized(store);
            match why.trim() {
                "" => format!("{store} is not available to Raindrop here."),
                why => format!(
                    "{store} is not available to Raindrop here: {}.",
                    why.trim_end_matches('.')
                ),
            }
        }
    };
    Row::Switch {
        id: SWITCH.into(),
        label: format!("Back up to {store}"),
        detail: Some(detail),
        on: status == CloudStatus::On,
        enabled: true,
    }
}

fn capitalized(text: &str) -> String {
    match text.strip_prefix("your ") {
        Some(rest) => format!("Your {rest}"),
        None => text.to_owned(),
    }
}

pub async fn switch(app: &Arc<App>, on: bool) {
    if on {
        turn_on(app).await;
        return;
    }
    let text = format!(
        "Your identity is removed from {}, on this device and the others signed in to it. Your recovery words still \
         work.",
        store(app)
    );
    if app
        .confirm("Delete the backup?", &text, Button::danger("delete", "Delete"))
        .await
    {
        let turning = app.clone();
        app.through(async move { turning.core().shared.cloud.turn_off().await })
            .await;
    }
}

async fn turn_on(app: &Arc<App>) {
    let text = explanation(app, app.core().was_replaced());
    let title = format!("Back up to {}?", store(app));
    let yes = Button::main("back up", "Back up");
    if app.confirm(&title, &text, yes).await && lock::confirm(app, "Back up your identity").await {
        let turning = app.clone();
        app.through(async move { turning.core().shared.cloud.turn_on().await })
            .await;
    }
}

/// Offered once, right after the first words: the person decides while it is in front of them, and can change it later.
pub async fn offer(app: &Arc<App>) {
    let status = app.core().shared.cloud.look().await;
    if matches!(status, CloudStatus::Unsupported | CloudStatus::Unavailable(_)) {
        return;
    }
    let title = format!("Also back up to {}?", store(app));
    let yes = Button::main("back up", "Back up");
    if app.confirm(&title, &explanation(app, false), yes).await {
        app.core().shared.cloud.turn_on().await;
    }
}

/// What the person is agreeing to, said the same way wherever it is offered.
fn explanation(app: &App, was_replaced: bool) -> String {
    let mut text = format!(
        "A copy of your identity is kept in {}, end-to-end encrypted, and a new phone or computer signed in to the same \
         account can restore it — no recovery words needed. That makes your Raindrop accounts as safe as that account: \
         anyone who gets into it can restore your identity too. An authenticator, if you set one up, still guards \
         adding the device.",
        store(app)
    );
    if was_replaced {
        text.push_str(
            "\n\nYou replaced your identity. If a stolen device is still signed in to that account, take it off the \
             account first: it would be given the new identity too.",
        );
    }
    if *app.core().shared.cloud.status().borrow() == CloudStatus::OtherIdentity {
        text.push_str("\n\nA different Raindrop identity is backed up there now; this replaces it.");
    }
    text
}
