//! The pinned messages of the channel.

use std::{collections::HashMap, sync::Arc};

use raindrop_core::{
    chat::{Message, Pin},
    servers::{followed::Reading, permissions},
};

use super::{ChatView, rows::summary};
use crate::{
    observe::Changes,
    page::{Button, Found, Icon, Page, Row, Span, SpanLook},
    screen::{Act, Ui},
    server::channel_label,
    wording::short_day_and_time,
};

const UNPIN: &str = "unpin ";

/// Leads to the message the person chooses.
pub async fn open(view: &Arc<ChatView>) {
    let chosen = view.app.dialog(|ui| run(ui, view.clone())).await.flatten();
    if let Some(message) = chosen {
        view.jump(&message).await;
    }
}

async fn run(mut ui: Ui, view: Arc<ChatView>) -> Option<String> {
    let pins = view.chat.pins()?;
    // `None` for one that could not be read.
    let mut read: HashMap<String, Option<Message>> = HashMap::new();
    loop {
        let changes = Changes::new()
            .and(pins.list().watch())
            .and(view.open.names().watch())
            .and(view.open.channels().list().watch());
        let list = pins.list().watch().borrow().clone();
        ui.show(page(&view, &list, &read));
        let missing: Vec<_> = (list.ready().into_iter().flatten())
            .filter(|pin| !read.contains_key(&pin.message.message_id))
            .map(|pin| pin.message.clone())
            .collect();
        let reading = async {
            if missing.is_empty() {
                return std::future::pending().await;
            }
            view.chat.read(missing.clone()).await
        };
        tokio::select! {
            act = ui.act() => match act {
                Act::Pressed(id) if id == "close" => return None,
                Act::Pressed(id) => match id.strip_prefix(UNPIN) {
                    Some(message) => drop(ui.report(pins.unpin(message).await)),
                    None => return Some(id),
                },
                _ => {}
            },
            messages = reading => {
                read.extend(missing.iter().map(|message| (message.message_id.clone(), None)));
                match messages {
                    Ok(messages) => read.extend(messages.into_iter().map(|message| (message.id.clone(), Some(message)))),
                    Err(error) => log::warn!("pins: could not read them: {error}"),
                }
            }
            () = changes.any() => {}
        }
    }
}

fn page(view: &ChatView, pins: &Reading<Vec<Pin>>, read: &HashMap<String, Option<Message>>) -> Page {
    let channel = view.channel();
    let label = channel
        .as_ref()
        .map(|channel| channel_label(&view.open, channel))
        .unwrap_or_default();
    let can_unpin = channel.is_some_and(|channel| channel.can(permissions::MANAGE_MESSAGES));
    let page = Page::panel(format!("Pinned in {label}"));
    let page = match pins {
        Reading::Loading => page.row(Row::Waiting { label: None }),
        Reading::Failed(_) => page.muted("Could not load the pins."),
        Reading::Ready(pins) if pins.is_empty() => page.muted(
            "Nothing is pinned here yet. Moderators can pin a message from its menu, for everyone to find again.",
        ),
        Reading::Ready(pins) => pins.iter().fold(page, |page, pin| {
            let id = &pin.message.message_id;
            let message = read.get(id).and_then(Option::as_ref);
            let unpin = || Button::quiet(&format!("{UNPIN}{id}"), "Unpin").icon(Icon::Close);
            page.row(Row::Found {
                found: Found {
                    id: id.clone(),
                    author: message.map_or_else(|| "…".into(), |message| view.open.names().show(&message.author)),
                    place: message
                        .map(|message| short_day_and_time(message.sent_at_ms))
                        .unwrap_or_default(),
                    text: vec![Span::new(
                        message.map_or_else(|| "Reading…".into(), summary),
                        SpanLook::Plain,
                    )],
                    button: can_unpin.then(unpin),
                },
            })
        }),
    };
    page.action(Button::quiet("close", "Close"))
}
