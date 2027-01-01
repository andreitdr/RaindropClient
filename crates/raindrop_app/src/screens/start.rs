//! Opening what this device keeps.

use std::sync::Arc;

use crate::{
    app::{App, Layer},
    page::{Button, Page},
    screen::Ui,
};

/// Returns once it is open. When the keystore does not hand the identity over, because the person refused it, say, this
/// is not a device without one, and must not offer to make one: that would replace the one that is there.
pub async fn open(app: &Arc<App>) {
    if let Err(error) = app.blocking(App::open_core).await {
        app.show(Layer::Cover, |ui| unreadable(ui, error)).await;
    }
}

async fn unreadable(mut ui: Ui, mut error: String) {
    let app = ui.app();
    loop {
        let page = Page::cover()
            .heading("Raindrop could not read your identity")
            .muted(
                "Nothing has been changed. If your device asks whether Raindrop may use its saved passwords or \
                 keychain, allow it.",
            )
            .error(&Some(error))
            .action(Button::main("again", "Try again"));
        ui.ask(page).await;
        match ui.work(app.blocking(App::open_core)).await {
            Ok(()) => return,
            Err(again) => error = again,
        }
    }
}
