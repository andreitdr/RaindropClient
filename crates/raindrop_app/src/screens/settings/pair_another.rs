//! Pairing another device from this one: the code it shows says which it is, and the person says that it is theirs.

use std::{collections::BTreeSet, sync::Arc};

use raindrop_core::{
    identity::pairing::{PairingCode, PairingPayload},
    servers::pairing::Approving,
};

use super::Prompt;
use crate::{
    app::App,
    screen::Ui,
    screens::{lock, sync},
};

pub async fn run(ui: &mut Ui) {
    let app = ui.app();
    let prompt = Prompt::new("Pair a device", "Pairing code", "Continue");
    let Some(typed) = prompt
        .or_scan(|text| PairingCode::parse(text).is_some())
        .ask(&app)
        .await
    else {
        return;
    };
    let Some(code) = PairingCode::parse(&typed) else {
        return app.say("That is not a pairing code.");
    };
    let finding = async {
        let servers = app.core().reach_all().await;
        let servers: Vec<_> = servers.iter().map(|open| open.session.api.clone()).collect();
        Approving::find(code, servers).await
    };
    let Some(asking) = app.report(ui.work(finding).await) else {
        return;
    };
    let name = asking.device_name.clone();
    let Some(with_history) = sync::ask_to_pair(&app, &name).await else {
        return;
    };
    let reason = if with_history {
        "Pair a device and share your messages"
    } else {
        "Pair a device"
    };
    if !lock::confirm(&app, reason).await {
        return;
    }
    let known: BTreeSet<_> = app
        .core()
        .shared
        .sync
        .status()
        .borrow()
        .approved
        .keys()
        .cloned()
        .collect();
    let approving = app.clone();
    let approved = app.through(async move { approve(&approving, asking, with_history).await });
    match ui.work(approved).await {
        Err(why) => app.say(why),
        Ok(()) if with_history => sync::show_going(&app, &name, known).await,
        Ok(()) => app.say(format!("\"{name}\" is being paired.")),
    }
}

/// Hands the person's identity to the device that asks, and with `with_history` what lets it fetch their messages.
async fn approve(app: &Arc<App>, asking: Approving, with_history: bool) -> Result<(), String> {
    let said = |error: &dyn std::fmt::Display| error.to_string();
    let sync = &app.core().shared.sync;
    let invitation = if with_history {
        sync.invite().await.map_err(|error| said(&error))?
    } else {
        None
    };
    let vault = app.blocking(|app| app.core().shared.vault.up_to_date()).await;
    let approved = match (vault, app.core().shared.identity.current()) {
        (Ok(vault), Some(identity)) => {
            let payload = PairingPayload {
                identity: (*identity).clone(),
                vault,
                sync: invitation.clone(),
            };
            asking.approve(&payload).await.map_err(|error| said(&error))
        }
        (Err(error), _) => Err(said(&error)),
        (_, None) => Err("This device has no identity.".into()),
    };
    if approved.is_err()
        && let Some(invitation) = &invitation
        // Nothing was handed over, so nobody may use the ticket.
        && let Err(error) = sync.take_back(invitation).await
    {
        log::warn!("pairing: the ticket is still good: {error}");
    }
    approved
}
