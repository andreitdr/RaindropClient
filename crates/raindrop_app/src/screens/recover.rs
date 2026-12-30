//! Getting an identity back with the 24 recovery words, when every device is gone.

use raindrop_core::{identity::recovery_check::normalize_words, servers::recover::recover};

use super::address;
use crate::{
    page::{Button, Field, FieldKind, Page},
    screen::Ui,
};

/// Returns once this device holds the identity. A server may then still ask for an authenticator code: the words alone
/// are not the account.
pub async fn run(mut ui: Ui) {
    let app = ui.app();
    let mut error = None;
    loop {
        let page = Page::card("Recover your identity")
            .text("Enter one server you were on and the 24 words you saved when you set Raindrop up.");
        let page = address::fields(page)
            .field(Field::new("words", "Recovery words", FieldKind::Lines))
            .error(&error)
            .action(Button::main("recover", "Recover"));
        ui.ask(page).await;
        error = None;
        let address = address::read(&ui);
        let words = ui.typed("words");
        if normalize_words(&words).split(' ').count() != 24 {
            ui.complain("words", "Enter all 24 words");
            continue;
        }
        let Some((host, port)) = address else {
            continue;
        };
        app.platform().allow_reaching(host.clone()).await;
        let recovered = match ui.work(recover(&host, port, &words)).await {
            Ok(recovered) => recovered,
            Err(why) => {
                error = Some(why.to_string());
                continue;
            }
        };
        let taking = app.clone();
        let taken = app.through(async move { taking.core().take_recovered(recovered).await });
        match ui.work(taken).await {
            Ok(()) => return,
            Err(why) => error = Some(why.to_string()),
        }
    }
}
