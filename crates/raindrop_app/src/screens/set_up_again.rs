//! In the place of a server this device is signed in to, but whose encryption it is no longer part of.

use std::sync::Arc;

use raindrop_core::servers::Server;

use crate::{
    page::{Button, Page},
    screen::Ui,
};

/// Goes on until the server has a new session, which starting over makes.
pub async fn run(mut ui: Ui, server: Arc<Server>) {
    let app = ui.app();
    let mut error = None;
    loop {
        let page = Page::pane()
            .heading("Set this device up again")
            .text(
                "This device was removed from your account on this server, so its encryption keys no longer work here. \
                 Setting it up again makes new ones. Messages already stored on this device for this server will be \
                 gone.",
            )
            .error(&error)
            .action(Button::main("again", "Set up again"));
        ui.ask(page).await;
        let again = server.clone();
        let started = app.through(async move { again.start_over().await });
        error = ui.work(started).await.err().map(|error| error.to_string());
    }
}
