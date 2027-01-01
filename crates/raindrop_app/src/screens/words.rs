//! New recovery words, shown once.

use std::sync::Arc;

use raindrop_core::identity::recovery_check::{normalize_word, positions_to_confirm, record_set};

use crate::{
    app::App,
    kit::{self, Kit},
    page::{Button, Field, FieldKind, Icon, Page, Row},
    screen::Ui,
};

/// Shows the 24 `words`, the only way back in when every device is lost. The dialog cannot be put away until the person
/// has typed a few of them back, which shows that they were written down and not just looked at.
///
/// `servers` are those of the emergency kit, which can be saved meanwhile.
pub async fn save(app: &Arc<App>, words: &str, servers: Vec<String>) {
    let kit = Kit {
        words: words.split(' ').map(str::to_owned).collect(),
        servers,
        ..Kit::default()
    };
    app.dialog(|ui| run(ui, kit)).await;
}

async fn run(mut ui: Ui, kit: Kit) {
    let (app, words) = (ui.app(), &kit.words);
    let positions = positions_to_confirm(words.len());
    let fields: Vec<_> = positions
        .iter()
        .map(|position| format!("word {}", position + 1))
        .collect();
    let mut outcome = None;
    loop {
        let page = Page::dialog("Save your recovery words")
            .text(
                "If you lose every device you use Raindrop on, these 24 words are the only way back into your \
                 accounts. Write them down, or save and print the emergency kit, and keep them somewhere safe. Nobody \
                 else, including the owners of your servers, can recover them for you, and they will not be shown \
                 again.",
            )
            .row(Row::Words { words: words.clone() })
            .row(Row::Buttons {
                buttons: vec![Button::quiet("copy", "Copy").icon(Icon::Copy), kit::button()],
            })
            .stays()
            .action(Button::main("written", "I wrote them down"));
        match ui.ask(kit::told(page, &outcome)).await.as_str() {
            "copy" => {
                app.platform().copy(words.join(" "));
                continue;
            }
            kit::SAVE => {
                outcome = ui.work(kit::save(&app, &kit)).await;
                continue;
            }
            _ => {}
        }

        let mut error = None;
        loop {
            let mut page = Page::dialog("Check you saved them")
                .text("Type these words from what you saved.")
                .stays()
                .error(&error)
                .action(Button::main("done", "Done"))
                .action(Button::quiet("show", "Show the words again"));
            for (field, position) in fields.iter().zip(&positions) {
                let label = format!("Word {}", position + 1);
                page = page.field(Field::new(field, &label, FieldKind::Exact));
            }
            if ui.ask(page).await == "show" {
                break;
            }
            let mut answers = fields.iter().zip(&positions);
            if answers.all(|(field, position)| normalize_word(&ui.typed(field)) == words[*position]) {
                let kept = app.blocking(|app| record_set(&app.core().shared.preferences)).await;
                if let Err(error) = kept {
                    log::error!("identity: could not note that the words were saved: {error}");
                }
                return;
            }
            error = Some("Not all of those match. Check what you wrote down, or show the words again.".into());
        }
    }
}
