//! Pairing another device from this one: the code it shows says which it is, and the person says that it is theirs.

use raindrop_core::{
    identity::pairing::{PairingCode, PairingPayload},
    servers::pairing::Approving,
};

use super::Prompt;
use crate::{page::Button, screen::Ui, screens::lock};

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
    let text = "It will be able to sign in to every server you are on, read new messages and pair further devices. \
                Only continue if this is your device and you are looking at the code on its screen.";
    let yes = Button::main("pair", "Pair");
    if !app.confirm(&format!("Pair \"{name}\"?"), text, yes).await || !lock::confirm(&app, "Pair a device").await {
        return;
    }
    let vault = app.blocking(|app| app.core().shared.vault.up_to_date()).await;
    let (Some(vault), Some(identity)) = (app.report(vault), app.core().shared.identity.current()) else {
        return;
    };
    let payload = PairingPayload {
        identity: (*identity).clone(),
        vault,
        sync: None,
    };
    let approved = app.through(async move { asking.approve(&payload).await });
    if app.report(ui.work(approved).await).is_some() {
        app.say(format!("\"{name}\" is being paired."));
    }
}
