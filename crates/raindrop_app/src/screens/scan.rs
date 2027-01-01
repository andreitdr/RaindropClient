//! Reading with the camera what another device shows.

use std::sync::Arc;

use crate::{
    app::App,
    page::{Button, Page, Row},
    platform::System,
    screen::Act,
};

pub fn can_scan(app: &App) -> bool {
    matches!(app.host().system, System::Ios | System::Android | System::Macos)
}

/// The first code that is one of those looked for. `None` when the person gave up.
pub async fn run(app: &Arc<App>, is_wanted: fn(&str) -> bool) -> Option<String> {
    let found = app.dialog(|mut ui| async move {
        let page = Page::dialog("Scan the code")
            .row(Row::Scanner {
                id: "code".into(),
                without: "The camera is not available. Type the code instead.".into(),
            })
            .text("Point the camera at the code on the new device.")
            .action(Button::cancel());
        ui.show(page);
        loop {
            match ui.act().await {
                Act::Wrote(id) => {
                    let text = ui.typed(&id);
                    if is_wanted(&text) {
                        return Some(text);
                    }
                }
                Act::Pressed(_) => return None,
                Act::Switched(..) | Act::Chose(..) | Act::Slid(..) | Act::Dropped(..) => {}
            }
        }
    });
    found.await.flatten()
}
