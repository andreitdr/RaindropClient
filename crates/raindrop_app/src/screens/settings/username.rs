//! Changing the person's name on one server.

use std::sync::Arc;

use raindrop_core::servers::{OpenServer, username::problem};

use crate::{
    app::App,
    page::{Button, Field, FieldKind, Page},
    screen::Ui,
};

pub async fn change(app: &Arc<App>, open: Arc<OpenServer>) {
    app.dialog(|ui| run(ui, open)).await;
}

async fn run(mut ui: Ui, open: Arc<OpenServer>) {
    let before = open.username().borrow().clone();
    let mut error = None;
    loop {
        let field = Field::new("username", "Username", FieldKind::Exact)
            .starting_as(&before)
            .detail("Letters, digits and _ . - only");
        let page = Page::dialog("Change username")
            .field(field)
            .muted("Only on this server. Your old name becomes free for someone else to take.")
            .error(&error)
            .action(Button::main("save", "Save"))
            .action(Button::cancel());
        if ui.ask(page).await != "save" {
            return;
        }
        error = None;
        let username = ui.typed("username");
        if username == before {
            return;
        }
        if let Some(problem) = problem(&username) {
            ui.complain("username", problem);
            continue;
        }
        match ui.work(open.change_username(&username)).await {
            Ok(()) => return,
            Err(why) => error = Some(why.to_string()),
        }
    }
}
