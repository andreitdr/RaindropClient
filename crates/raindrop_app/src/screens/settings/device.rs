//! What belongs to this device: how it looks, how it chats, and the servers it is in.

use std::sync::Arc;

use raindrop_core::{
    look::{SYSTEM, is_built_in, shipped},
    settings::KeepDays,
};

use super::{Entry, theme};
use crate::{
    app::App,
    page::{Button, Choice, Icon, Link, Row, Section, ThemeCard},
    paint::Paint,
    platform::System,
    screen::{Act, Ui},
    screens::remove,
    wording::keep_label,
};

const THEME: &str = "theme ";
const EDIT_THEME: &str = "edit theme ";
const DELETE_THEME: &str = "delete theme ";
const NEW_THEME: &str = "new theme";
const TYPING: &str = "typing";
const KEEP_RUNNING: &str = "keep running";
const SHOW_CALLS: &str = "show calls";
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
        buttons: Vec::new(),
    };
    let both = [false, true].map(|dark| Paint::from(&shipped(dark)));
    let system = card(
        SYSTEM,
        "Match system",
        Some("Follows your OS light/dark setting"),
        both.into(),
    );
    let others = themes.all().into_iter().map(|theme| {
        let paints = vec![Paint::from(&theme)];
        if is_built_in(&theme.id) {
            return card(&theme.id, &theme.name, None, paints);
        }
        ThemeCard {
            buttons: vec![
                Button::quiet(&format!("{EDIT_THEME}{}", theme.id), "Edit").icon(Icon::Edit),
                Button::quiet(&format!("{DELETE_THEME}{}", theme.id), "Delete").icon(Icon::Delete),
            ],
            ..card(&theme.id, &theme.name, Some("Custom"), paints)
        }
    });
    let themes = [system].into_iter().chain(others).collect();
    let button = Button::quiet(NEW_THEME, "New theme").icon(Icon::Add);
    Section::of([Row::Themes { themes, button }])
}

/// What goes on without the window. `None` where the system leaves no choice.
pub fn background(app: &App) -> Option<Section> {
    let (host, now) = (app.host(), app.core().shared.settings.background());
    let running = match host.system {
        System::Macos => Some((
            "Keep running in the menu bar",
            "Closing the window leaves Raindrop signed in, online and in your call. Quit from its menu bar icon to \
             leave.",
        )),
        System::Windows => Some((
            "Keep running in the notification area",
            "Closing the window leaves Raindrop signed in, online and in your call. Quit from its icon in the \
             notification area to leave.",
        )),
        // The most, as a desktop without a tray has nowhere to quit from but the window.
        System::Linux => Some((
            "Keep running in the tray",
            "Closing the window leaves Raindrop signed in, online and in your call, behind its tray icon. On a desktop \
             with no tray it is minimised instead while you are in a call.",
        )),
        System::Ios | System::Android => None,
    };
    let running = running.map(|(label, detail)| Row::Switch {
        id: KEEP_RUNNING.into(),
        label: label.into(),
        detail: Some(if now.keep_running_when_closed {
            detail.into()
        } else {
            "Closing the window quits Raindrop, and leaves any call you are in.".into()
        }),
        on: now.keep_running_when_closed,
        enabled: true,
    });
    let calls = match host.system {
        _ if !host.shows_calls => None,
        System::Ios => Some((
            "Show calls as a Live Activity",
            "The call, its timer, and mute and hang-up on the Lock Screen and in the Dynamic Island, while you are in \
             another app.",
        )),
        System::Macos => Some((
            "Show calls as a Live Activity",
            "The call, its timer, and mute and hang-up in the Dynamic Island, or in the menu bar on a Mac without one. \
             Off, Raindrop shows the call at the notch or in the menu bar itself.",
        )),
        System::Android => Some((
            "Show calls in the status bar",
            "The call and its timer as a chip in the status bar, and as a Live Update on Android 16 — on Samsung phones, \
             in the Now Bar. Off, the call stays in the notification shade, which it needs to keep running.",
        )),
        System::Windows | System::Linux => None,
    };
    let calls = calls.map(|(label, detail)| Row::Switch {
        id: SHOW_CALLS.into(),
        label: label.into(),
        detail: Some(detail.into()),
        on: now.show_call_outside_app,
        enabled: true,
    });
    let rows: Vec<_> = running.into_iter().chain(calls).collect();
    (!rows.is_empty()).then(|| Section::of(rows).headed("Background"))
}

pub fn chat(app: &App) -> Section {
    let settings = &app.core().shared.settings;
    let option = |days: KeepDays| Choice::new(days.get().to_string(), keep_label(days));
    let forever = Choice::new(FOREVER, "Forever");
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
            theme_act(&app, id).await;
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
        Act::Switched(id, on) if id == KEEP_RUNNING || id == SHOW_CALLS => {
            let mut background = app.core().shared.settings.background();
            if id == KEEP_RUNNING {
                background.keep_running_when_closed = *on;
            } else {
                background.show_call_outside_app = *on;
            }
            let kept = app
                .blocking(move |app| app.core().shared.settings.set_background(background))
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

async fn theme_act(app: &Arc<App>, id: &str) {
    let themes = &app.core().shared.themes;
    let own = |id: &str| themes.custom().into_iter().find(|theme| theme.id == id);
    if id == super::layout::EDIT {
        super::layout::edit(app).await;
    } else if id == NEW_THEME {
        theme::edit(app, themes.active(app.is_system_dark()), true).await;
    } else if let Some(theme) = id.strip_prefix(EDIT_THEME).and_then(own) {
        theme::edit(app, theme, false).await;
    } else if let Some(theme) = id.strip_prefix(DELETE_THEME).and_then(own) {
        let title = format!("Delete \"{}\"?", theme.name);
        let text = "This removes the theme from every device that shares this install.";
        if app.confirm(&title, text, Button::danger("delete", "Delete")).await {
            let deleted = app
                .blocking(move |app| app.core().shared.themes.delete(&theme.id))
                .await;
            app.report(deleted);
        }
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
