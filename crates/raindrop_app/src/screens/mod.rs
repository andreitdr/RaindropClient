//! Every screen, each a function that runs for as long as it is open.

mod address;
pub(crate) mod channels;
pub(crate) mod connect;
pub(crate) mod identity_change;
mod lock;
mod pair;
pub(crate) mod questions;
mod recover;
pub(crate) mod remove;
mod scan;
pub(crate) mod set_up_again;
pub(crate) mod settings;
pub(crate) mod signed_out;
mod start;
mod welcome;
mod words;

use std::sync::Arc;

use crate::{
    app::{App, Layer},
    home,
};

/// The app from its start: what this device keeps is opened, the person is known, and it is them.
pub(crate) async fn run(app: Arc<App>) {
    start::open(&app).await;
    if app.core().shared.identity.current().is_none() {
        app.show(Layer::Cover, welcome::run).await;
    }
    if !app.core().lock.is_unlocked() {
        app.show(Layer::Cover, lock::run).await;
    }
    home::run(app).await;
}
