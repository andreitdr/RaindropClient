//! The new device's side of pairing: it shows a code, and a device the person already uses hands their identity over.

use raindrop_core::{
    identity::pairing::PairingPayload,
    net::{Api, ServerChannel},
    servers::pairing::{Asking, PairingError},
};

use super::address;
use crate::{
    page::{Button, Icon, Page, Row},
    qr::Qr,
    screen::Ui,
};

/// Returns once this device is paired.
pub async fn run(mut ui: Ui) {
    let app = ui.app();
    let mut error = None;
    loop {
        let page = Page::card("Pair this device")
            .text("Enter one server you already use on your other device. The rest follow once the two are paired.");
        let page = address::fields(page)
            .error(&error)
            .action(Button::main("start", "Show pairing code"));
        ui.ask(page).await;
        error = None;
        let Some((host, port)) = address::read(&ui) else {
            continue;
        };
        app.platform().allow_reaching(host.clone()).await;
        let name = app.core().shared.vault.device_name();
        let api = Api::anonymous(ServerChannel::new(host, port, None));
        let asking = match ui.work(Asking::start(api, &name, app.host().system.id())).await {
            Ok(asking) => asking,
            Err(why) => {
                error = Some(why.to_string());
                continue;
            }
        };
        let payload = match wait(&mut ui, &asking).await {
            Some(Ok(payload)) => payload,
            Some(Err(why)) => {
                error = Some(why.to_string());
                continue;
            }
            None => continue,
        };
        if !is_own(&ui, &payload).await {
            error = Some("Nothing was changed on this device. Start again to pair it.".into());
            continue;
        }
        let taking = app.clone();
        let taken = app.through(async move { taking.core().take_pairing(payload).await });
        match ui.work(taken).await {
            Ok(()) => return,
            Err(why) => error = Some(why.to_string()),
        }
    }
}

/// `None` when the person gave up.
async fn wait(ui: &mut Ui, asking: &Asking) -> Option<Result<PairingPayload, PairingError>> {
    let app = ui.app();
    let code = asking.code().to_string();
    let page = Page::card("Pair this device")
        .text(
            "On a device you already use, open Settings → Identity & devices → Pair a device, and scan this code or \
             type it in:",
        )
        .row(Row::Code {
            qr: Qr::new(&code),
            text: code.clone(),
        })
        .row(Row::Buttons {
            buttons: vec![Button::quiet("copy", "Copy code").icon(Icon::Copy)],
        })
        .waiting("Waiting for your other device…")
        .action(Button::outlined("cancel", "Cancel"));
    ui.show(page);
    let approval = asking.approval();
    tokio::pin!(approval);
    loop {
        tokio::select! {
            done = &mut approval => return Some(done),
            pressed = ui.pressed() => match pressed.as_str() {
                "copy" => app.platform().copy(code.clone()),
                _ => return None,
            },
        }
    }
}

/// A device in use is asked first, as the other one gets its messages. One with no server has nothing to give away.
async fn is_own(ui: &Ui, payload: &PairingPayload) -> bool {
    let shared = &ui.core().shared;
    if shared.list.all().is_empty() {
        return true;
    }
    let is_same = shared
        .identity
        .current()
        .is_some_and(|now| now.root == payload.identity.root);
    let text = if is_same {
        "This device already has messages. The device it is being paired with gets all of them. Only go on if both are \
         yours."
    } else {
        "This device already has messages. The device it is being paired with gets all of them, and takes over your \
         account here. Only go on if both are yours."
    };
    let yes = Button::danger("mine", "They are both mine");
    ui.confirm("Is this your own device?", text, yes).await
}
