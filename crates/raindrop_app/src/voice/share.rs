//! Choosing what to share, and how good it may be.

use std::{
    sync::Arc,
    time::{Duration, Instant},
};

use raindrop_browsers::{Browser, Engine};
use raindrop_core::voice::{
    ShareWanted, TAB,
    capture::{NoSound, Program, ScreenSource, ScreensError, ShareSound},
    quality::{Ceiling, FrameRate, Height, Quality},
};
use tokio::time::sleep;

use super::browsers;
use crate::{
    app::App,
    page::{Button, Choice, Icon, Link, Page, Row, Segment, Source},
    platform::System,
    screen::{Act, Ui},
};

const QUALITY: &str = "quality";
const RATE: &str = "rate";
const AUTOMATIC: &str = "auto";
const KIND: &str = "kind";
const TO_TABS: &str = "to tabs";
const SOUND: &str = "sound";
const SILENT: &str = "silent";
const EVERYTHING: &str = "everything";
const PROGRAM: &str = "program ";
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
             and anything you type that is not hidden as you type it.",
            // From iOS 27.2 on the system asks by itself, and an extension of the app's does it before that.
            if app.core().calls.no_sound().is_some() {
                "Next, choose Raindrop and tap Start Broadcast. To stop, come back here or tap the red indicator at the \
                 top of the screen."
            } else {
                "Next, choose to share your whole screen. To stop, come back here or tap the red indicator at the top of \
                 the screen."
            },
        )
    } else {
        (
            "Everybody in the call who chooses to watch will see what you share. Sharing your whole screen shows \
             everything on it — other apps, notifications, and anything you type that is not hidden as you type it.",
            "Next, Android asks what to share — one app, where it offers that, or your whole screen. To stop, come back \
             here or use the notification.",
        )
    };
    let mut quality = app.core().shared.voice.get().share_quality;
    let no_sound = if takes_screen_sound(&app) {
        app.core().calls.no_sound()
    } else {
        Some(NoSound::OldServer)
    };
    let mut with_sound = false;
    loop {
        let page = Page::dialog("Share your screen").text(seen).row(Row::Switch {
            id: SOUND.into(),
            label: "Also share its sound".into(),
            enabled: no_sound.is_none(),
            detail: Some(match no_sound {
                Some(why) => self::no_sound(&app, why, ""),
                None if is_iphone => "What your other apps play, and never the call itself.".into(),
                None => "What your other apps play, and never the call itself. Some apps do not allow it. With sound, \
                         Android shares your whole screen."
                    .into(),
            }),
            on: with_sound,
        });
        let page = page.muted(next);
        let page = quality_rows(&app, quality).into_iter().fold(page, Page::row);
        let yes = Button::main(SHARE, "Continue").icon(Icon::ShareScreen);
        ui.show(page.action(yes).action(Button::cancel()));
        let act = ui.act().await;
        if let Some(chosen) = chosen_quality(&act, quality, app.core().calls.ceiling()) {
            quality = chosen;
            continue;
        }
        match act {
            Act::Switched(id, on) if id == SOUND => with_sound = on,
            Act::Pressed(id) if id == SHARE => {
                keep(&app, quality);
                return Some(ShareWanted {
                    id: None,
                    name: String::new(),
                    is_window: false,
                    sound: no_sound.map_or(Ok(ShareSound::Everything), Err),
                    with_sound,
                });
            }
            Act::Pressed(_) => return None,
            _ => {}
        }
    }
}

/// For this device and its connection, so it is remembered.
fn keep(app: &App, quality: Quality) {
    let voice = &app.core().shared.voice;
    app.report(voice.change(|settings| settings.share_quality = quality));
}

/// Whether the server lets a whole screen carry sound.
fn takes_screen_sound(app: &App) -> bool {
    let call = app.core().calls.watch();
    call.borrow().as_ref().is_some_and(|call| call.takes_screen_sound)
}

/// What there is to choose from.
enum Listed {
    Looking,
    /// With the programs that play something, where one of them has to be chosen.
    There(Vec<ScreenSource>, Vec<Program>),
    Not(ScreensError),
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum Kind {
    Screens,
    Windows,
    /// Of a browser, which has the person choose the one.
    Tabs,
}

impl Kind {
    const ALL: [(Self, &str, Icon, &str); 3] = [
        (Self::Screens, "screens", Icon::Computer, "Screens"),
        (Self::Windows, "windows", Icon::Window, "Windows"),
        (Self::Tabs, "tabs", Icon::Document, "Browser tab"),
    ];

    fn id(self) -> &'static str {
        let (_, id, ..) = Self::ALL[self as usize];
        id
    }

    fn of(id: &str) -> Option<Self> {
        let found = Self::ALL.into_iter().find(|(_, known, ..)| *known == id);
        found.map(|(kind, ..)| kind)
    }
}

/// What the person has chosen so far, and from what.
struct Picking {
    app: Arc<App>,
    listed: Listed,
    browsers: Vec<Browser>,
    kind: Kind,
    chosen: Option<ScreenSource>,
    /// Their agreement to have it heard, so it is asked for every time and for every window.
    sound: Option<ShareSound>,
    quality: Quality,
}

impl Picking {
    fn turn_to(&mut self, kind: Kind) {
        if self.kind != kind {
            (self.kind, self.chosen, self.sound) = (kind, None, None);
        }
    }

    /// What is there of the kind that is looked at. `None` while that is not known.
    fn sources(&self) -> Option<Vec<ScreenSource>> {
        if self.kind == Kind::Tabs {
            let browsers = self.browsers.iter();
            let browsers = browsers.filter(|browser| browser.engine == Some(Engine::Chromium));
            let tabs = browsers.map(|browser| ScreenSource {
                id: format!("{TAB}{}", browser.path.display()),
                name: browser.name.clone(),
                is_window: true,
                no_sound: None,
                path: None,
                picture: None,
            });
            return Some(tabs.collect());
        }
        let Listed::There(found, _) = &self.listed else {
            return None;
        };
        let shown = found
            .iter()
            .filter(|source| source.is_window == (self.kind == Kind::Windows));
        Some(shown.cloned().collect())
    }

    /// What can be heard of a source, or why nothing can, with the name of what is to blame.
    fn sound_of(&self, source: &ScreenSource) -> Result<ShareSound, (NoSound, String)> {
        if !source.is_window && !takes_screen_sound(&self.app) {
            return Err((NoSound::OldServer, String::new()));
        }
        if let Some(why) = browsers::refusal(&self.browsers, source.path.as_deref()) {
            return Err(why);
        }
        match source.no_sound {
            Some(why) => Err((why, source.name.clone())),
            None if source.is_window => Ok(ShareSound::Window),
            None => Ok(ShareSound::Everything),
        }
    }

    fn take(&mut self, found: Vec<ScreenSource>, programs: Vec<Program>) {
        self.listed = Listed::There(found, programs);
        if let Some(before) = self.chosen.take() {
            let now = self.sources().unwrap_or_default();
            self.chosen = now.into_iter().find(|source| source.id == before.id);
            if self.chosen.is_none() {
                self.sound = None;
            }
        }
    }

    fn done(self, source: ScreenSource) -> ShareWanted {
        keep(&self.app, self.quality);
        let can = self.sound_of(&source).map_err(|(why, _)| why);
        ShareWanted {
            with_sound: self.sound.is_some(),
            sound: self.sound.map_or(can, Ok),
            name: if self.kind == Kind::Tabs {
                format!("{} tab", source.name)
            } else {
                source.name
            },
            id: Some(source.id),
            is_window: source.is_window,
        }
    }

    fn page(&self) -> Page {
        let kinds = Kind::ALL.into_iter().map(|(_, id, icon, label)| Segment {
            id: id.into(),
            icon,
            label: label.into(),
        });
        let mut page = Page::picker("Share your screen").row(Row::Segments {
            id: KIND.into(),
            label: "What to share".into(),
            options: kinds.collect(),
            chosen: self.kind.id().into(),
            enabled: true,
        });
        page = page.row(self.choice());
        if self.kind == Kind::Tabs {
            page = page.row(Row::muted(
                "Next, your browser opens a page of Raindrop's and asks which tab. Others see and hear that tab alone, \
                 also when you go to another.",
            ));
        }
        page = page.row(self.sound_row());
        let chosen = self.chosen.as_ref().map(|chosen| self.sound_of(chosen));
        if matches!(chosen, Some(Err((NoSound::SharesTabs, _)))) {
            page = page.row(Link::to(TO_TABS, Icon::Document, "Share a browser tab instead").into());
        }
        let yes = Button::main(SHARE, "Share").icon(Icon::ShareScreen);
        quality_rows(&self.app, self.quality)
            .into_iter()
            .fold(page, Page::row)
            .action(yes.enabled(self.chosen.is_some()))
            .action(Button::cancel())
    }

    fn choice(&self) -> Row {
        match (self.sources(), &self.listed) {
            (Some(sources), _) if !sources.is_empty() => Row::Sources {
                sources: sources
                    .iter()
                    .map(|source| tile(source, self.chosen.as_ref()))
                    .collect(),
            },
            (Some(_), _) => Row::muted(match self.kind {
                Kind::Screens => "No screens to share.",
                Kind::Windows => "No windows to share.",
                Kind::Tabs => {
                    "Sharing a single tab needs a browser made from Chromium, such as Chrome, Edge or Brave, and none \
                     was found."
                }
            }),
            (None, Listed::Not(ScreensError::NotAllowed)) => Row::muted(
                "Raindrop is not allowed to record the screen. Allow it in System Settings → Privacy & Security → \
                 Screen & System Audio Recording, then try again.",
            ),
            (None, Listed::Not(ScreensError::Failed(why))) => Row::muted(format!(
                "Nothing can be shared right now. Could not list what to share ({why})."
            )),
            (None, _) => Row::Waiting { label: None },
        }
    }

    /// Whether its sound goes along, or whose does where the system does not say what belongs to what.
    fn sound_row(&self) -> Row {
        let can = self.chosen.as_ref().map(|chosen| self.sound_of(chosen));
        if let Some(Err((NoSound::ProgramUnknown, _))) = can {
            return self.whose_sound();
        }
        let (label, usual) = match self.kind {
            Kind::Screens => (
                "Also share this computer's sound",
                "Everything you hear except Raindrop, so the call is not sent back. Headphones keep it from being heard \
                 twice.",
            ),
            Kind::Windows => (
                "Also share this window's sound",
                "Everything this app plays, its other windows included — not your other apps or system sounds.",
            ),
            Kind::Tabs => (
                "Also share the tab's sound",
                "That of this tab alone. Leave “Also share tab audio” on when your browser asks.",
            ),
        };
        Row::Switch {
            id: SOUND.into(),
            label: label.into(),
            enabled: matches!(can, Some(Ok(_))),
            detail: Some(match &can {
                Some(Err((why, name))) => no_sound(&self.app, *why, name),
                // Whichever screen it is.
                None if self.kind == Kind::Screens && !takes_screen_sound(&self.app) => {
                    no_sound(&self.app, NoSound::OldServer, "")
                }
                _ => usual.into(),
            }),
            on: self.sound.is_some(),
        }
    }

    fn whose_sound(&self) -> Row {
        let programs = match &self.listed {
            Listed::There(_, programs) => programs.as_slice(),
            _ => &[],
        };
        let everything = (self.kind == Kind::Screens).then(|| Choice::new(EVERYTHING, "Everything except Raindrop"));
        let programs = programs.iter().map(|program| {
            let is_browser = browsers::refusal(&self.browsers, program.path.as_deref()).is_some();
            let label = if is_browser {
                format!("{} — plays all its tabs as one", program.name)
            } else {
                program.name.clone()
            };
            Choice {
                enabled: !is_browser,
                ..Choice::new(format!("{PROGRAM}{}", program.id), label)
            }
        });
        let silent = Choice::new(SILENT, "No sound");
        Row::Choice {
            id: SOUND.into(),
            label: "Sound".into(),
            detail: Some(
                "Your system does not say which app is shared. Apps are listed while they play something.".into(),
            ),
            options: [silent].into_iter().chain(everything).chain(programs).collect(),
            chosen: match &self.sound {
                None => SILENT.into(),
                Some(ShareSound::Program { id }) => format!("{PROGRAM}{id}"),
                Some(_) => EVERYTHING.into(),
            },
        }
    }
}

async fn choose(mut ui: Ui) -> Option<ShareWanted> {
    let app = ui.app();
    let calls = &app.core().calls;
    let mut picking = Picking {
        browsers: app.blocking(|app| app.browsers().all()).await,
        listed: Listed::Looking,
        kind: Kind::Screens,
        chosen: None,
        sound: None,
        quality: app.core().shared.voice.get().share_quality,
        app: app.clone(),
    };
    let mut error: Option<String> = None;
    let mut last_press: Option<Instant> = None;
    loop {
        ui.show(picking.page().error(&error));
        let is_first = matches!(picking.listed, Listed::Looking);
        let looking = async {
            if !is_first {
                sleep(LOOKED_AT_EVERY).await;
            }
            let found = calls.screens().await?;
            let is_asked = found
                .iter()
                .any(|source| source.no_sound == Some(NoSound::ProgramUnknown));
            let programs = if is_asked { calls.playing().await } else { Vec::new() };
            Ok((found, programs))
        };
        let act = tokio::select! {
            act = ui.act() => act,
            found = looking => {
                match found {
                    Ok((found, programs)) => picking.take(found, programs),
                    // The next look will do.
                    Err(ScreensError::Failed(why)) if !is_first => {
                        log::debug!("what can be shared is not known: {why}");
                    }
                    Err(why) => picking.listed = Listed::Not(why),
                }
                continue;
            }
        };
        if let Some(better) = chosen_quality(&act, picking.quality, calls.ceiling()) {
            picking.quality = better;
            continue;
        }
        match act {
            Act::Chose(id, kind) if id == KIND => {
                error = None;
                picking.turn_to(Kind::of(&kind).unwrap_or(picking.kind));
            }
            Act::Pressed(id) if id == TO_TABS => picking.turn_to(Kind::Tabs),
            Act::Switched(id, on) if id == SOUND => {
                let chosen = picking.chosen.as_ref().filter(|_| on);
                picking.sound = chosen.and_then(|chosen| picking.sound_of(chosen).ok());
            }
            Act::Chose(id, whose) if id == SOUND => {
                picking.sound = match whose.strip_prefix(PROGRAM) {
                    Some(id) => Some(ShareSound::Program { id: id.into() }),
                    None => (whose == EVERYTHING).then_some(ShareSound::Everything),
                };
            }
            Act::Pressed(id) => {
                if let Some(source) = id.strip_prefix(SOURCE) {
                    let is_again = picking.chosen.as_ref().is_some_and(|chosen| chosen.id == source);
                    let is_at_once = last_press
                        .replace(Instant::now())
                        .is_some_and(|last| last.elapsed() < AT_ONCE);
                    error = None;
                    if !is_again && let Some(sources) = picking.sources() {
                        picking.chosen = sources.into_iter().find(|found| found.id == source);
                        picking.sound = None;
                    }
                    // A double click shares it.
                    if !(is_again && is_at_once) {
                        continue;
                    }
                } else if id != SHARE {
                    return None;
                }
                let Some(source) = picking.chosen.take() else {
                    continue;
                };
                // Just before it is shared. Of a window that has closed Windows would send every other sound.
                if picking.kind == Kind::Windows
                    && let Ok(found) = ui.work(calls.screens()).await
                    && !found.iter().any(|found| found.id == source.id)
                {
                    picking.listed = Listed::There(found, Vec::new());
                    picking.sound = None;
                    error = Some("That window has closed. Choose something else to share.".into());
                    continue;
                }
                return Some(picking.done(source));
            }
            _ => {}
        }
    }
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

/// Why there is no sound, of a share that is called `name`.
pub(super) fn no_sound(app: &App, why: NoSound, name: &str) -> String {
    let system = app.host().system;
    match why {
        NoSound::NotHere => match system {
            System::Linux => "Sharing sound needs PipeWire or PulseAudio, and neither is running.".into(),
            _ => "Sharing sound isn't available on this system.".into(),
        },
        NoSound::NeedsNewerSystem => {
            let needed = match system {
                System::Windows => "Windows 10, version 2004,",
                System::Android => "Android 10",
                System::Ios => "iOS 27.2",
                System::Macos | System::Linux => "a newer system",
            };
            format!("Sharing sound needs {needed} or later.")
        }
        NoSound::OldServer => "This server has to be updated before a whole screen can be shared with sound.".into(),
        NoSound::ProgramUnknown => "Share it again to choose whose sound goes along.".into(),
        NoSound::OnlyFromTheStart => {
            "This Android gives sound only with your whole screen. Share again and turn sound on first.".into()
        }
        NoSound::SharesTabs => {
            "A browser plays all its tabs as one. To share a single tab with its sound, choose Browser tab.".into()
        }
        NoSound::MixesTabs => format!(
            "{} plays all its tabs as one and can't give out the sound of a single tab, so only the picture is shared.",
            if name.is_empty() { "This browser" } else { name }
        ),
        NoSound::UnknownBrowser => format!(
            "{} isn't built on Chromium, Firefox or WebKit, so Raindrop can't share its sound.",
            if name.is_empty() { "This browser" } else { name }
        ),
        NoSound::TabIsSilent => {
            "Your browser kept the tab's sound. Share it again and leave “Also share tab audio” on.".into()
        }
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
