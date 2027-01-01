//! Searching the messages that this device has read.

use std::{sync::Arc, time::Duration};

use futures_util::future::BoxFuture;
use raindrop_core::{
    channels::ChannelKind,
    chat::{MATCH_END, MATCH_START, SearchHit},
    servers::OpenServer,
};
use raindrop_crypto::CryptoError;
use tokio::time::sleep;

use crate::{
    app::App,
    observe::Changes,
    page::{Button, Choice, Field, FieldKind, Found, Page, Row, Span, SpanLook},
    screen::{Act, Ui},
    server::channel_label,
    wording::short_day_and_time,
};

const AT_ONCE: u32 = 50;
const PAUSE: Duration = Duration::from_millis(250);

/// Leads to the message the person chooses.
pub async fn open(app: &Arc<App>, open: &Arc<OpenServer>, channel: Option<String>) {
    let place = Place {
        open: open.clone(),
        channel,
    };
    let chosen = app.dialog(|ui| run(ui, place)).await.flatten();
    if let Some((channel, message)) = chosen {
        app.go_to(&open.session.server.id, &channel, message);
    }
}

/// Where the person was when they began to search.
struct Place {
    open: Arc<OpenServer>,
    /// `None` when that was no conversation.
    channel: Option<String>,
}

type Searching = BoxFuture<'static, Result<Vec<SearchHit>, CryptoError>>;

struct Search {
    only_here: bool,
    /// `None` until something was searched for.
    hits: Option<Vec<SearchHit>>,
    has_more: bool,
    has_failed: bool,
}

async fn run(mut ui: Ui, place: Place) -> Option<(String, String)> {
    let mut search = Search {
        only_here: place.channel.is_some(),
        hits: None,
        has_more: false,
        has_failed: false,
    };
    let mut searching: Option<Searching> = None;
    loop {
        let names = Changes::new().and(place.open.names().watch());
        ui.show(page(&place, &search, searching.is_some()));
        tokio::select! {
            act = ui.act() => match act {
                Act::Wrote(_) => searching = start(&place, &ui.typed("query"), &mut search, PAUSE),
                Act::Chose(_, option) => {
                    search.only_here = option == "here";
                    searching = start(&place, &ui.typed("query"), &mut search, Duration::ZERO);
                }
                Act::Pressed(id) if id == "more" => {
                    let from = search.hits.as_ref().map_or(0, Vec::len);
                    searching = Some(find(&place, &ui.typed("query"), search.only_here, from, Duration::ZERO));
                }
                Act::Pressed(id) => {
                    let hits = search.hits.into_iter().flatten();
                    return hits.into_iter().find(|hit| hit.message == id).map(|hit| (hit.channel, hit.message));
                }
                Act::Switched(..) | Act::Slid(..) | Act::Dropped(..) => {}
            },
            found = async {
                match &mut searching {
                    Some(searching) => searching.await,
                    None => std::future::pending().await,
                }
            } => {
                searching = None;
                match found {
                    Ok(found) => {
                        search.has_more = found.len() == AT_ONCE as usize;
                        search.has_failed = false;
                        search.hits.get_or_insert_default().extend(found);
                    }
                    Err(error) => {
                        log::warn!("search: {error}");
                        search.has_failed = true;
                    }
                }
            }
            () = names.any() => {}
        }
    }
}

/// Starts over. What was found before stays until there is something else to show.
fn start(place: &Place, query: &str, search: &mut Search, pause: Duration) -> Option<Searching> {
    search.has_failed = false;
    search.has_more = false;
    if query.chars().count() < 2 {
        search.hits = None;
        return None;
    }
    search.hits = None;
    Some(find(place, query, search.only_here, 0, pause))
}

fn find(place: &Place, query: &str, only_here: bool, from: usize, pause: Duration) -> Searching {
    let here = place.channel.clone().filter(|_| only_here);
    let channels = if let Some(here) = here {
        vec![here]
    } else {
        let list = place.open.channels().list().get().unwrap_or_default();
        let text = list
            .channels
            .into_iter()
            .filter(|channel| channel.kind == ChannelKind::Text);
        text.map(|channel| channel.id).collect()
    };
    let (store, query) = (place.open.search(), query.to_owned());
    Box::pin(async move {
        sleep(pause).await;
        store.find(&query, &channels, AT_ONCE, from as u32).await
    })
}

fn page(place: &Place, search: &Search, is_searching: bool) -> Page {
    let mut query = Field::new("query", "Search messages", FieldKind::Search);
    query.example = Some("Search messages".into());
    let mut page = Page::panel("Search messages").field(query);
    let list = place.open.channels().list().get().unwrap_or_default();
    if let Some(channel) = place.channel.as_ref().and_then(|channel| list.get(channel)) {
        let option = |id: &str, label: String| Choice::new(id, label);
        page = page.row(Row::Choice {
            id: "place".into(),
            label: "Where".into(),
            detail: None,
            options: vec![
                option("here", channel_label(&place.open, channel)),
                option("everywhere", "All channels".into()),
            ],
            chosen: if search.only_here { "here" } else { "everywhere" }.into(),
        });
    }
    page = match &search.hits {
        _ if search.has_failed => page.muted("Search did not work. Try again."),
        None if is_searching => page.row(Row::Waiting { label: None }),
        None => page.muted("Type at least two characters. Every word has to be in a message, or the start of one."),
        Some(hits) if hits.is_empty() => page.muted("Nothing found."),
        Some(hits) => hits.iter().fold(page, |page, hit| page.row(found(place, hit))),
    };
    if search.has_more {
        let mut more = Button::quiet("more", "More results");
        more.enabled = !is_searching;
        page = page.row(Row::Buttons { buttons: vec![more] });
    }
    page.muted(
        "Searches the messages this device has read. Your messages are end-to-end encrypted, so the server cannot \
         search them.",
    )
    .action(Button::quiet("close", "Close"))
}

fn found(here: &Place, hit: &SearchHit) -> Row {
    let list = here.open.channels().list().get().unwrap_or_default();
    let place = list.get(&hit.channel).map(|channel| channel_label(&here.open, channel));
    let when = short_day_and_time(hit.sent_at_ms);
    Row::Found {
        found: Found {
            id: hit.message.clone(),
            author: here.open.names().show(&hit.author),
            place: match place {
                Some(place) => format!("{place} · {when}"),
                None => when,
            },
            text: spans(&hit.snippet),
            button: None,
        },
    }
}

/// The words with what matched in bold.
fn spans(snippet: &str) -> Vec<Span> {
    let mut spans = Vec::new();
    let mut look = SpanLook::Plain;
    for part in snippet.split_inclusive([MATCH_START, MATCH_END]) {
        let text = part.trim_end_matches([MATCH_START, MATCH_END]);
        if !text.is_empty() {
            spans.push(Span::new(text, look));
        }
        look = if part.ends_with(MATCH_START) {
            SpanLook::Bold
        } else {
            SpanLook::Plain
        };
    }
    spans
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn what_matched_is_bold() {
        let snippet = format!("a {MATCH_START}big{MATCH_END} {MATCH_START}dog{MATCH_END}");
        let shown = spans(&snippet);
        let shown: Vec<_> = shown.iter().map(|span| (span.text.as_str(), span.look)).collect();
        assert_eq!(
            shown,
            [
                ("a ", SpanLook::Plain),
                ("big", SpanLook::Bold),
                (" ", SpanLook::Plain),
                ("dog", SpanLook::Bold)
            ]
        );
    }
}
