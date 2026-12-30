//! What belongs to this device: how it looks, how it chats, and the servers it is in.

use std::sync::Arc;

use raindrop_core::{
    look::{SYSTEM, is_built_in, shipped},
    settings::KeepDays,
};

use super::Entry;
use crate::{
    app::App,
    page::{Button, Choice, Icon, Link, Row, Section, ThemeCard},
    paint::Paint,
    screen::{Act, Ui},
    screens::remove,
    wording::keep_label,
};

const THEME: &str = "theme ";
const TYPING: &str = "typing";
const KEEP: &str = "keep";
const FOREVER: &str = "forever";
const LEAVE: &str = "leave ";
const REMOVE: &str = "remove ";

pub fn themes(app: &App) -> Section {
    let themes = &app.core().shared.themes;
    let active = themes.active_id();
    let card = |id: &str, name: &str, detail: Option<&str>, paints: Vec<Paint>| ThemeCard {
        id: format!("{THEME}{id}"),
        name: name.into(),
        detail: detail.map(str::to_owned),
        paints,
        chosen: active == id,
    };
    let both = [false, true].map(|dark| Paint::from(&shipped(dark)));
    let system = card(
        SYSTEM,
        "Match system",
        Some("Follows your OS light/dark setting"),
        both.into(),
    );
    let others = themes.all().into_iter().map(|theme| {
        let detail = (!is_built_in(&theme.id)).then_some("Custom");
        card(&theme.id, &theme.name, detail, vec![Paint::from(&theme)])
    });
    let themes = [system].into_iter().chain(others).collect();
    Section::of([Row::Themes { themes }])
}

pub fn chat(app: &App) -> Section {
    let settings = &app.core().shared.settings;
    let option = |days: KeepDays| Choice {
        id: days.get().to_string(),
        label: keep_label(days),
    };
    let forever = Choice {
        id: FOREVER.into(),
        label: "Forever".into(),
    };
    let kept = settings.keep_days();
    // Another device may have chosen a number that is not offered here.
    let odd = kept.filter(|days| !KeepDays::CHOICES.contains(days));
    let options = KeepDays::CHOICES.into_iter().rev().chain(odd).map(option);
    Section::of([
        Row::Switch {
            id: TYPING.into(),
            label: "Show when I am typing".into(),
            detail: Some(
                "Others in the channel see that you are writing, never what. Their server passes it on.".into(),
            ),
            on: settings.sends_typing(),
            enabled: true,
        },
        Row::Choice {
            id: KEEP.into(),
            label: "Keep messages".into(),
            detail: Some(
                "Older messages are erased for good: your devices cannot read them again, and search no longer finds \
                 them. Your other devices ask you before they erase any."
                    .into(),
            ),
            options: [forever].into_iter().chain(options).collect(),
            chosen: kept.map_or(FOREVER.into(), |days| days.get().to_string()),
        },
    ])
}

/// Each with the ways out of it.
pub fn servers(app: &App) -> Section {
    let servers = app.core().shared.list.all();
    if servers.is_empty() {
        return Section::of([Row::muted("No servers connected yet.")]);
    }
    let links = servers.into_iter().map(|server| {
        let menu = app.ways_out().into_iter().map(|mut item| {
            item.id = format!("{} {}", item.id, server.id);
            item
        });
        let opens = Entry::Server(server.id.clone()).id();
        Link::to(&opens, Icon::Server, &server.name)
            .detail(server.address())
            .menu(menu.collect())
            .into()
    });
    Section::of(links)
}

pub async fn act(ui: &mut Ui, act: &Act) {
    let app = ui.app();
    match act {
        Act::Pressed(id) => {
            if let Some(theme) = id.strip_prefix(THEME) {
                let theme = theme.to_owned();
                let chosen = app.blocking(move |app| app.core().shared.themes.select(&theme)).await;
                app.report(chosen);
            }
            let named = |prefix| app.core().shared.list.get(id.strip_prefix(prefix)?);
            let (leaving, removing) = (named(LEAVE), named(REMOVE));
            if let Some(server) = leaving {
                remove::leave(&app, server).await;
            } else if let Some(server) = removing {
                remove::remove(&app, server).await;
            }
        }
        Act::Switched(id, on) if id == TYPING => {
            let on = *on;
            let kept = app
                .blocking(move |app| app.core().shared.settings.set_sends_typing(on))
                .await;
            app.report(kept);
        }
        Act::Chose(id, option) if id == KEEP => {
            let days = option.parse().ok().and_then(KeepDays::new);
            keep(&app, days).await;
        }
        _ => {}
    }
}

/// Asks before anything is erased, which keeping messages for longer never does.
async fn keep(app: &Arc<App>, days: Option<KeepDays>) {
    let before = app.core().shared.settings.keep_days();
    if days == before {
        return;
    }
    if let Some(shorter) = days.filter(|days| before.is_none_or(|before| *days < before)) {
        let label = keep_label(shorter);
        let text = format!(
            "Every message older than {label} is erased now, and each one after that as it gets that old: on this \
             device, and on each of your other devices once you say so there. This cannot be undone: none of them \
             will be able to read them again."
        );
        let yes = Button::danger("erase", "Erase older messages");
        if !app.confirm(&format!("Keep messages for {label}?"), &text, yes).await {
            return;
        }
    }
    let kept = app
        .blocking(move |app| app.core().shared.follower.choose_keep_days(days))
        .await;
    app.report(kept);
}
