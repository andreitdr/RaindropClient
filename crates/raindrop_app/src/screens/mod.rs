//! Every screen, each a function that runs for as long as it is open.

mod address;
pub(crate) mod channels;
pub(crate) mod connect;
pub(crate) mod identity_change;
mod lock;
pub(crate) mod member;
pub(crate) mod moderation;
pub(crate) mod mute;
mod pair;
pub(crate) mod profile;
pub(crate) mod questions;
mod recover;
mod removal;
pub(crate) mod remove;
pub(crate) mod replace_identity;
pub(crate) mod reports;
pub(crate) mod roles;
mod scan;
pub(crate) mod set_up_again;
pub(crate) mod settings;
pub(crate) mod signed_out;
mod start;
pub(crate) mod sync;
mod welcome;
mod words;

use std::sync::Arc;

use futures_util::future::FutureExt;

pub use settings::layout::{
    DraftButton, DraftPane, DraftSlot, LayoutDraft, LayoutDrop, LayoutGrip, LayoutHint, LayoutRules, button_room,
};

use crate::{
    app::{App, Layer},
    home,
    page::{Button, Icon, Link, Page, Row},
};

/// The app from its start: what this device keeps is opened, the person is known, and it is them.
pub(crate) async fn run(app: Arc<App>) {
    start::open(&app).await;
    if app.core().shared.identity.current().is_none() {
        // Boxed, as it is many screens deep.
        app.show(Layer::Cover, |ui| welcome::run(ui).boxed()).await;
    }
    if !app.core().lock.is_unlocked() {
        app.show(Layer::Cover, lock::run).await;
    }
    home::run(app).boxed().await;
}

/// Has the person choose one of `options`, each an id and what it is called. `nothing` is said when there are none.
async fn pick(
    app: &Arc<App>,
    title: &str,
    nothing: Option<&str>,
    options: impl IntoIterator<Item = (String, String)>,
) -> Option<String> {
    let option = |(id, label): (String, String)| {
        // They are only words, and say all there is to say.
        let mut link = Link::to(&format!("pick {id}"), Icon::Info, label);
        link.icon = None;
        Row::from(link)
    };
    let page = options.into_iter().map(option).fold(Page::dialog(title), Page::row);
    let page = match nothing {
        Some(nothing) => page.muted(nothing),
        None => page,
    };
    let page = page.action(Button::cancel());
    let answer = app.dialog(|mut ui| async move { ui.ask(page).await }).await;
    Some(answer?.strip_prefix("pick ")?.to_owned())
}
