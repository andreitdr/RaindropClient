//! The address of a server, as three screens ask for it.

use crate::{
    page::{Field, FieldKind, Page},
    screen::Ui,
};

pub fn fields(page: Page) -> Page {
    let host = Field::new("host", "Host", FieldKind::Address).example("raindrop.example.com");
    page.field(host)
        .field(Field::new("port", "Port", FieldKind::Number).starting_as("5001"))
}

/// What was filled in, unless something about it is wrong, which the fields then say.
pub fn read(ui: &Ui) -> Option<(String, u16)> {
    let has_host = ui.filled(&["host"]);
    let port = ui.typed("port").parse().ok().filter(|port| *port > 0);
    if port.is_none() {
        ui.complain("port", "Enter a valid port");
    }
    has_host.then_some((ui.typed("host"), port?))
}
