//! Asking for one line of text.

use std::sync::Arc;

use crate::{
    app::App,
    page::{Button, Field, FieldKind, Icon, Page, Row},
    screens::scan,
};

pub struct Prompt {
    title: String,
    action: &'static str,
    field: Field,
    scans: Option<fn(&str) -> bool>,
}

impl Prompt {
    pub fn new(title: impl Into<String>, label: &str, action: &'static str) -> Self {
        Self {
            title: title.into(),
            action,
            field: Field::new("text", label, FieldKind::Exact),
            scans: None,
        }
    }

    /// Lets the camera read it instead, from the first code that is one of those looked for.
    pub fn or_scan(mut self, is_wanted: fn(&str) -> bool) -> Self {
        self.scans = Some(is_wanted);
        self
    }

    pub fn starting_as(mut self, text: String) -> Self {
        self.field = self.field.starting_as(text);
        self
    }

    /// `None` when the person gave up. Otherwise what they typed, without the space around it.
    pub async fn ask(self, app: &Arc<App>) -> Option<String> {
        let scans = self.scans.filter(|_| scan::can_scan(app));
        let page = Page::dialog(self.title)
            .field(self.field)
            .when(scans.is_some(), |page| {
                page.row(Row::Buttons {
                    buttons: vec![Button::quiet("scan", "Scan the code").icon(Icon::Scan)],
                })
            })
            .action(Button::main("go on", self.action))
            .action(Button::cancel());
        let scanning = app.clone();
        let answer = app.dialog(|mut ui| async move {
            loop {
                match (ui.ask(page.clone()).await.as_str(), scans) {
                    ("go on", _) => return Some(ui.typed("text")),
                    ("scan", Some(is_wanted)) => {
                        if let Some(text) = scan::run(&scanning, is_wanted).await {
                            return Some(text);
                        }
                    }
                    _ => return None,
                }
            }
        });
        answer.await.flatten()
    }
}
