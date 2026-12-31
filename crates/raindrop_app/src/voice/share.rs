//! Choosing what to share, and how good it may be.

use std::{
    sync::Arc,
    time::{Duration, Instant},
};

use raindrop_core::voice::{
    ShareWanted,
    capture::{NoSound, ScreenSource, ScreensError},
    quality::{Ceiling, FrameRate, Height, Quality},
};
use tokio::time::sleep;

use crate::{
    app::App,
    page::{Button, Choice, Icon, Page, Row, Segment, Source},
    platform::System,
    screen::{Act, Ui},
};

const QUALITY: &str = "quality";
const RATE: &str = "rate";
const AUTOMATIC: &str = "auto";
const KIND: &str = "kind";
const SCREENS: &str = "screens";
const WINDOWS: &str = "windows";
const SOUND: &str = "sound";
const SOURCE: &str = "source ";
const SHARE: &str = "share";

/// How often it is looked what there is to share, and how it looks now.
const LOOKED_AT_EVERY: Duration = Duration::from_secs(3);

/// How long the second click of two may take.
const AT_ONCE: Duration = Duration::from_millis(500);

/// Has the person choose, and shares it in the call.
pub(crate) async fn start(app: &Arc<App>) {
    let is_phone = app.is_phone();
    let choosing = app.dialog(|ui| async move { if is_phone { ask(ui).await } else { choose(ui).await } });
    if let Some(wanted) = choosing.await.flatten() {
        app.core().calls.share(wanted).await;
    }
}

/// Changes how good the share that is running may be.
pub(crate) async fn change_quality(app: &Arc<App>) {
    app.dialog(|mut ui| async move {
        let app = ui.app();
        loop {
            let quality = app.core().shared.voice.get().share_quality;
            let page = quality_rows(&app, quality)
                .into_iter()
                .fold(Page::dialog("Share quality"), Page::row);
            ui.show(page.action(Button::main("done", "Done")));
            let act = ui.act().await;
            if let Some(quality) = chosen_quality(&act, quality, app.core().calls.ceiling()) {
                app.report(app.core().calls.choose_share_quality(quality));
            } else if matches!(act, Act::Pressed(_)) {
                return;
            }
        }
    })
    .await;
}

/// A phone shares all there is on its screen, and asks about it by itself.
async fn ask(mut ui: Ui) -> Option<ShareWanted> {
    let app = ui.app();
    let is_iphone = app.host().system == System::Ios;
    let (seen, next) = if is_iphone {
        (
            "Everybody in the call who chooses to watch will see everything on your screen — other apps, notifications, \
             and anything you type that is not hidden as you type it. Sound is not shared.",
            "Next, choose Raindrop and tap Start Broadcast. To stop, come back here or tap the red indicator at the top \
             of the screen.",
        )
    } else {
        (
            "Everybody in the call who chooses to watch will see what you share. Sharing your whole screen shows \
             everything on it — other apps, notifications, and anything you type that is not hidden as you type it. \
             Sound is not shared.",
            "Next, Android asks what to share — one app, where it offers that, or your whole screen. To stop, come back \
             here or use the notification.",
        )
    };
    let mut quality = app.core().shared.voice.get().share_quality;
    loop {
        let page = Page::dialog("Share your screen").text(seen).muted(next);
        let page = quality_rows(&app, quality).into_iter().fold(page, Page::row);
        let yes = Button::main(SHARE, "Continue").icon(Icon::ShareScreen);
        ui.show(page.action(yes).action(Button::cancel()));
        let act = ui.act().await;
        if let Some(chosen) = chosen_quality(&act, quality, app.core().calls.ceiling()) {
            quality = chosen;
        } else if let Act::Pressed(id) = act {
            if id != SHARE {
                return None;
            }
            keep(&app, quality);
            return Some(ShareWanted::default());
        }
    }
}

/// For this device and its connection, so it is remembered.
fn keep(app: &App, quality: Quality) {
    let voice = &app.core().shared.voice;
    app.report(voice.change(|settings| settings.share_quality = quality));
}

/// What there is to choose from.
enum Listed {
    Looking,
    There(Vec<ScreenSource>),
    Not(ScreensError),
}

async fn choose(mut ui: Ui) -> Option<ShareWanted> {
    let app = ui.app();
    let calls = &app.core().calls;
    let mut quality = app.core().shared.voice.get().share_quality;
    let mut listed = Listed::Looking;
    let mut wants_windows = false;
    let mut chosen: Option<ScreenSource> = None;
    // The person's agreement to have it heard, so it is asked for every time and for every window.
    let mut with_sound = false;
    let mut error: Option<String> = None;
    let mut last_press: Option<Instant> = None;
    loop {
        ui.show(picker(&app, &listed, wants_windows, chosen.as_ref(), with_sound, quality).error(&error));
        let is_first = matches!(listed, Listed::Looking);
        let looking = async {
            if !is_first {
                sleep(LOOKED_AT_EVERY).await;
            }
            calls.screens().await
        };
        let act = tokio::select! {
            act = ui.act() => act,
            found = looking => {
                listed = match found {
                    Ok(found) => Listed::There(found),
                    // The next look will do.
                    Err(ScreensError::Failed(why)) if !is_first => {
                        log::debug!("what can be shared is not known: {why}");
                        continue;
                    }
                    Err(why) => Listed::Not(why),
                };
                if let (Listed::There(found), Some(before)) = (&listed, &chosen) {
                    let still = found.iter().find(|source| source.id == before.id).cloned();
                    with_sound &= still.is_some();
                    chosen = still;
                }
                continue;
            }
        };
        if let Some(better) = chosen_quality(&act, quality, calls.ceiling()) {
            quality = better;
            continue;
        }
        match act {
            Act::Chose(id, kind) if id == KIND => {
                wants_windows = kind == WINDOWS;
                error = None;
                if chosen.as_ref().is_some_and(|chosen| chosen.is_window != wants_windows) {
                    (chosen, with_sound) = (None, false);
                }
            }
            Act::Switched(id, on) if id == SOUND => with_sound = on,
            Act::Pressed(id) => {
                if let Some(source) = id.strip_prefix(SOURCE) {
                    let is_again = chosen.as_ref().is_some_and(|chosen| chosen.id == source);
                    let is_at_once = last_press
                        .replace(Instant::now())
                        .is_some_and(|last| last.elapsed() < AT_ONCE);
                    error = None;
                    if !is_again && let Listed::There(found) = &listed {
                        chosen = found.iter().find(|found| found.id == source).cloned();
                        with_sound = false;
                    }
                    // A double click shares it.
                    if !(is_again && is_at_once) {
                        continue;
                    }
                } else if id != SHARE {
                    return None;
                }
                let Some(source) = chosen.take() else {
                    continue;
                };
                // Just before it is shared. Of a window that has closed Windows would send every other sound.
                if source.is_window
                    && let Ok(found) = ui.work(calls.screens()).await
                    && !found.iter().any(|found| found.id == source.id)
                {
                    listed = Listed::There(found);
                    with_sound = false;
                    error = Some("That window has closed. Choose something else to share.".into());
                    continue;
                }
                keep(&app, quality);
                return Some(ShareWanted {
                    with_sound: with_sound && source.no_sound.is_none(),
                    id: Some(source.id),
                    name: source.name,
                    is_window: source.is_window,
                });
            }
            _ => {}
        }
    }
}

fn picker(
    app: &App,
    listed: &Listed,
    wants_windows: bool,
    chosen: Option<&ScreenSource>,
    with_sound: bool,
    quality: Quality,
) -> Page {
    let segment = |id: &str, icon, label: &str| Segment {
        id: id.into(),
        icon,
        label: label.into(),
    };
    let mut page = Page::picker("Share your screen").row(Row::Segments {
        id: KIND.into(),
        label: "What to share".into(),
        options: vec![
            segment(SCREENS, Icon::Computer, "Screens"),
            segment(WINDOWS, Icon::Window, "Windows"),
        ],
        chosen: if wants_windows { WINDOWS } else { SCREENS }.into(),
        enabled: true,
    });
    page = page.row(match listed {
        Listed::Looking => Row::Waiting { label: None },
        Listed::Not(ScreensError::NotAllowed) => Row::muted(
            "Raindrop is not allowed to record the screen. Allow it in System Settings → Privacy & Security → Screen & \
             System Audio Recording, then try again.",
        ),
        Listed::Not(ScreensError::Failed(why)) => Row::muted(format!(
            "Nothing can be shared right now. Could not list what to share ({why})."
        )),
        Listed::There(found) => {
            let shown = found.iter().filter(|source| source.is_window == wants_windows);
            let sources: Vec<_> = shown.map(|source| tile(source, chosen)).collect();
            if sources.is_empty() {
                let kind = if wants_windows { "windows" } else { "screens" };
                Row::muted(format!("No {kind} to share."))
            } else {
                Row::Sources { sources }
            }
        }
    });
    page = page.row(if wants_windows {
        let refusal = chosen.and_then(|chosen| chosen.no_sound).map(|why| no_sound(app, why));
        Row::Switch {
            id: SOUND.into(),
            label: "Also share this window's sound".into(),
            enabled: chosen.is_some() && refusal.is_none(),
            detail: Some(
                refusal
                    .unwrap_or_else(|| "Only this app's sound is sent — not your other apps or system sounds.".into()),
            ),
            on: with_sound,
        }
    } else {
        Row::muted("A whole screen is shared without sound.")
    });
    let yes = Button::main(SHARE, "Share").icon(Icon::ShareScreen);
    quality_rows(app, quality)
        .into_iter()
        .fold(page, Page::row)
        .action(yes.enabled(chosen.is_some()))
        .action(Button::cancel())
}

fn tile(source: &ScreenSource, chosen: Option<&ScreenSource>) -> Source {
    let name = match (source.name.is_empty(), source.is_window) {
        (false, _) => source.name.clone(),
        (true, true) => "Untitled window".into(),
        // On Wayland the system has a list of its own.
        (true, false) => "Whatever your system lets you choose next".into(),
    };
    Source {
        id: format!("{SOURCE}{}", source.id),
        name,
        icon: if source.is_window { Icon::Window } else { Icon::Computer },
        picture: source.picture.as_deref().map(<[u8]>::to_vec),
        chosen: chosen.is_some_and(|chosen| chosen.id == source.id),
    }
}

fn no_sound(app: &App, why: NoSound) -> String {
    match why {
        NoSound::NotHere => {
            let system = if app.host().system == System::Macos {
                "macOS"
            } else {
                "Linux"
            };
            format!("Sharing a window's sound isn't available on {system} yet.")
        }
        NoSound::NeedsWindows11 => "Sharing a window's sound needs Windows 11.".into(),
        NoSound::WindowClosed => "That window has closed.".into(),
        NoSound::OwnWindow => {
            "That is Raindrop's own window — sharing its sound would send the call back into itself.".into()
        }
        NoSound::IncludesThisApp => {
            "That window's sound comes with every app it started, Raindrop included, so it can't be shared on its own."
                .into()
        }
    }
}

/// How good a share may be, and what that comes to.
fn quality_rows(app: &App, quality: Quality) -> Vec<Row> {
    let ceiling = app.core().calls.ceiling();
    let (height, frame_rate) = match quality {
        Quality::Automatic => (None, None),
        Quality::Most(height, frame_rate) => (Some(height), Some(frame_rate)),
    };
    let heights = Height::ALL.into_iter().map(|height| Choice {
        enabled: height <= ceiling.height,
        ..Choice::new(height_label(height), height_label(height))
    });
    let mut rows = vec![Row::Choice {
        id: QUALITY.into(),
        label: "Quality".into(),
        detail: Some(explanation(quality, ceiling)),
        options: [Choice::new(AUTOMATIC, "Auto")].into_iter().chain(heights).collect(),
        chosen: height.map_or(AUTOMATIC.into(), height_label),
    }];
    if let Some(frame_rate) = frame_rate {
        let rates = FrameRate::ALL.into_iter().map(|rate| Choice {
            enabled: rate <= ceiling.frame_rate,
            ..Choice::new(rate_label(rate), rate_label(rate))
        });
        rows.push(Row::Choice {
            id: RATE.into(),
            label: "Pictures a second".into(),
            detail: None,
            options: rates.collect(),
            chosen: rate_label(frame_rate),
        });
    }
    rows.extend(whose_ceiling(app, ceiling).map(Row::muted));
    rows
}

pub(super) fn height_label(height: Height) -> String {
    format!("{}p", height.get())
}

fn rate_label(rate: FrameRate) -> String {
    format!("{} fps", rate.get())
}

/// "Auto", or "Up to 720p · 30 fps".
pub(super) fn quality_label(quality: Quality) -> String {
    match quality {
        Quality::Automatic => "Auto".into(),
        Quality::Most(height, rate) => format!("Up to {} · {}", height_label(height), rate_label(rate)),
    }
}

fn explanation(quality: Quality, ceiling: Ceiling) -> String {
    let held = quality.under(ceiling);
    let top = format!("{}p at {} frames a second", held.height, held.frame_rate);
    match quality {
        Quality::Automatic => format!(
            "Up to {top}, as your connection allows. Anybody on a slower connection is sent a smaller version, without \
             it costing the others theirs."
        ),
        Quality::Most(..) => {
            format!("At most {top}. Anybody on a slower connection is still sent a smaller version.")
        }
    }
}

fn whose_ceiling(app: &App, ceiling: Ceiling) -> Option<String> {
    if ceiling == Ceiling::NONE {
        return None;
    }
    let (height, rate) = (ceiling.height.get(), ceiling.frame_rate.get());
    if ceiling == app.ceiling() {
        return Some(format!("This device can share at up to {rate} frames a second."));
    }
    Some(format!(
        "This server allows sharing at up to {height}p, {rate} frames a second."
    ))
}

/// What the person changed about the quality, if that is what they did.
fn chosen_quality(act: &Act, before: Quality, ceiling: Ceiling) -> Option<Quality> {
    let Act::Chose(id, option) = act else {
        return None;
    };
    match id.as_str() {
        QUALITY => {
            let height = Height::ALL.into_iter().find(|height| height_label(*height) == *option);
            let rate = match before {
                Quality::Automatic => FrameRate::F30,
                Quality::Most(_, rate) => rate,
            };
            Some(height.map_or(Quality::Automatic, |height| {
                Quality::Most(height, rate.min(ceiling.frame_rate))
            }))
        }
        RATE => {
            let rate = FrameRate::ALL.into_iter().find(|rate| rate_label(*rate) == *option)?;
            match before {
                Quality::Automatic => None,
                Quality::Most(height, _) => Some(Quality::Most(height, rate)),
            }
        }
        _ => None,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_choice_of_quality_stays_under_the_ceiling() {
        let chose = |id: &str, option: &str| Act::Chose(id.into(), option.into());
        let ceiling = Ceiling::of(720, 15);
        let slow = chosen_quality(&chose(QUALITY, "720p"), Quality::Automatic, ceiling);
        assert_eq!(slow, Some(Quality::Most(Height::P720, FrameRate::F15)));
        let slow = slow.unwrap();
        assert_eq!(
            chosen_quality(&chose(QUALITY, AUTOMATIC), slow, ceiling),
            Some(Quality::Automatic)
        );
        let fast = chosen_quality(&chose(RATE, "60 fps"), slow, Ceiling::NONE);
        assert_eq!(fast, Some(Quality::Most(Height::P720, FrameRate::F60)));
        assert_eq!(chosen_quality(&Act::Pressed(SHARE.into()), slow, ceiling), None);
        assert!(explanation(Quality::Automatic, ceiling).starts_with("Up to 720p at 15 frames a second, as your"));
        assert_eq!(quality_label(slow), "Up to 720p · 15 fps");
    }
}
