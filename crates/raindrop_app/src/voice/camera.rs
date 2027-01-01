//! Choosing the camera, how good it is and what is behind the person. Nothing is sent while this is open, and what they
//! see is what others would.

use std::{path::Path, sync::Arc, time::Duration};

use raindrop_core::voice::{
    capture::CameraDevice,
    settings::{CameraQuality, CameraSettings, EffectKind, Strength},
};
use raindrop_media_api::{EffectState, Lens};
use tokio::{sync::watch, time::sleep};

use crate::{
    app::App,
    page::{Button, Choice, Icon, Link, Page, Preview, Row, Section, Segment, Slider, percent},
    platform::System,
    screen::{Act, Ui},
    wording::now_ms,
};

const CAMERA: &str = "camera";
const DEFAULT: &str = "default";
const QUALITY: &str = "quality";
const EFFECT: &str = "effect";
const STRENGTH: &str = "strength";
const PICTURE: &str = "picture";
const DONE: &str = "done";

/// How long an effect may take to find the person in the first pictures, before those are shown without it.
const TO_WARM_UP: Duration = Duration::from_secs(2);

/// Turns the camera on in the call, once the person has seen what it will show.
pub(crate) async fn turn_on(app: &Arc<App>) {
    let calls = &app.core().calls;
    if let Some(chosen) = choose(app, "Turn camera on").await {
        app.report(calls.choose_camera(chosen).await);
        calls.start_camera().await;
    }
}

/// From the settings.
pub(crate) async fn set_up(app: &Arc<App>) {
    if let Some(chosen) = choose(app, "Done").await {
        app.report(app.core().calls.choose_camera(chosen).await);
    }
}

async fn choose(app: &Arc<App>, yes: &str) -> Option<CameraSettings> {
    let chosen = app.dialog(|ui| run(ui, yes.to_owned())).await.flatten();
    let kept = match &chosen {
        Some(chosen) => chosen.background.clone(),
        None => app.core().shared.voice.get().camera.background,
    };
    app.blocking(move |app| forget_pictures_but(app, kept)).await;
    chosen
}

pub(crate) fn has_effects(app: &App) -> bool {
    matches!(app.host().system, System::Macos | System::Ios | System::Android)
}

/// Beside the way here in the settings.
pub(crate) fn summary(app: &App) -> String {
    let camera = app.core().shared.voice.get().camera;
    let quality = quality_label(camera.quality);
    if !has_effects(app) {
        return format!("{quality} · effects not available here");
    }
    let effect = match camera.effect {
        EffectKind::None => "no effect",
        EffectKind::Blur => "background blurred",
        EffectKind::Picture => "background replaced",
    };
    format!("{quality} · {effect}")
}

fn quality_label(quality: CameraQuality) -> String {
    format!("{}p", quality.height())
}

/// How the camera is doing.
#[derive(Clone, Debug, PartialEq)]
enum Live {
    Opening,
    Open,
    Failed(String),
}

/// The person's own view, which follows what they choose until this is dropped. One change is finished before the next
/// begins, whatever becomes of the page.
struct Watching {
    wanted: watch::Sender<CameraSettings>,
    live: watch::Receiver<Live>,
}

impl Watching {
    fn start(app: &Arc<App>, settings: CameraSettings) -> Self {
        let (wanted, mut wishes) = watch::channel(settings);
        let (tell, live) = watch::channel(Live::Opening);
        let me = app.clone();
        app.runtime().spawn(async move {
            let calls = &me.core().calls;
            loop {
                let settings = wishes.borrow_and_update().clone();
                let opened = calls.preview(&settings).await;
                tell.send_replace(opened.map_or_else(Live::Failed, |()| Live::Open));
                if wishes.changed().await.is_err() {
                    break;
                }
            }
            calls.end_preview().await;
        });
        Self { wanted, live }
    }
}

async fn run(mut ui: Ui, yes: String) -> Option<CameraSettings> {
    let app = ui.app();
    let calls = &app.core().calls;
    let mut settings = app.core().shared.voice.get().camera;
    let watching = Watching::start(&app, settings.clone());
    let (mut live, mut effects) = (watching.live.clone(), calls.effects());
    let mut cameras: Option<Vec<CameraDevice>> = None;
    // Until when it is no use to show that the effect is not there yet.
    let mut patience = Some(Box::pin(sleep(TO_WARM_UP)));
    loop {
        let now = live.borrow_and_update().clone();
        let effect = effects.borrow_and_update().get(&Lens::Preview).cloned();
        let is_warming = patience.is_some() && effect == Some(EffectState::Starting);
        let view = match &now {
            Live::Failed(why) => Preview::Failed {
                text: "Your camera could not be opened.".into(),
                detail: why.clone(),
            },
            Live::Open if !is_warming => Preview::Live {
                feed: Lens::Preview.feed(),
                is_mirrored: calls.is_mirrored(),
            },
            Live::Open | Live::Opening => Preview::Waiting,
        };
        let is_open = !matches!(now, Live::Failed(_));
        ui.show(
            Page::dialog("Camera")
                .row(Row::Preview { view })
                .row(camera_row(cameras.as_deref(), &settings))
                .row(quality_row(&settings))
                .section(background(&app, &settings, effect.as_ref()))
                .action(Button::main(DONE, yes.clone()).enabled(is_open))
                .action(Button::cancel()),
        );
        let listing = async {
            match &cameras {
                Some(_) => std::future::pending().await,
                None => calls.cameras().await,
            }
        };
        let waiting = async {
            match &mut patience {
                Some(patience) => patience.await,
                None => std::future::pending().await,
            }
        };
        let act = tokio::select! {
            act = ui.act() => act,
            found = listing => {
                cameras = Some(found);
                continue;
            }
            () = waiting => {
                patience = None;
                continue;
            }
            Ok(()) = live.changed() => continue,
            Ok(()) = effects.changed() => continue,
        };
        let before = settings.clone();
        match act {
            Act::Pressed(id) => match id.as_str() {
                DONE => return Some(settings),
                PICTURE => choose_picture(&app, &mut settings).await,
                _ => return None,
            },
            Act::Chose(id, chosen) => match id.as_str() {
                CAMERA => settings.device = chosen_device(chosen),
                QUALITY => {
                    let is_it = |quality: &CameraQuality| quality_label(*quality) == chosen;
                    settings.quality = CameraQuality::ALL.into_iter().find(is_it).unwrap_or_default();
                }
                EFFECT => {
                    settings.effect = match chosen.as_str() {
                        "blur" => EffectKind::Blur,
                        "picture" => EffectKind::Picture,
                        _ => EffectKind::None,
                    };
                    // Nothing in sight would change otherwise.
                    if settings.effect == EffectKind::Picture && settings.background.is_none() {
                        choose_picture(&app, &mut settings).await;
                    }
                }
                _ => {}
            },
            Act::Slid(id, value) if id == STRENGTH => settings.strength = Strength(value as f32),
            _ => {}
        }
        if settings != before {
            if settings.effect() != before.effect() {
                patience = Some(Box::pin(sleep(TO_WARM_UP)));
            }
            watching.wanted.send_replace(settings.clone());
        }
    }
}

/// What the person's own pictures are called in the app's folder, before a number that is always another.
const PICTURES: &str = "call-background-";

/// A copy is kept, as the picture itself may be moved, and a phone's app only sees it once.
async fn choose_picture(app: &Arc<App>, settings: &mut CameraSettings) {
    let folder = app.core().shared.files.new_opened("picture");
    let folder = folder
        .ok()
        .and_then(|path| Some(path.parent()?.to_string_lossy().into_owned()));
    let Some(folder) = folder else {
        return app.say("There is no room on this device for the picture.");
    };
    let Some(chosen) = app.platform().pick_picture(folder).await else {
        return;
    };
    let kept = app.blocking(move |app| {
        let copy = Path::new(&app.host().folder).join(format!("{PICTURES}{}", now_ms()));
        std::fs::copy(chosen, &copy).map(|_| copy.to_string_lossy().into_owned())
    });
    if let Some(copy) = app.report(kept.await) {
        settings.background = Some(copy);
    }
}

fn forget_pictures_but(app: &App, kept: Option<String>) {
    for file in std::fs::read_dir(&app.host().folder).into_iter().flatten().flatten() {
        let is_one = file.file_name().to_string_lossy().starts_with(PICTURES);
        if is_one && kept.as_deref().is_none_or(|kept| Path::new(kept) != file.path()) {
            let _ = std::fs::remove_file(file.path());
        }
    }
}

fn camera_row(cameras: Option<&[CameraDevice]>, settings: &CameraSettings) -> Row {
    let cameras = cameras.unwrap_or_default();
    let devices = cameras.iter().map(|camera| (camera.id.as_str(), camera.name.as_str()));
    device_row(CAMERA, "Camera", "Default camera", devices, settings.device.as_deref())
}

/// One of a system's devices, or whichever it takes by itself.
pub(crate) fn device_row<'a>(
    id: &str,
    label: &str,
    usual: &str,
    devices: impl Iterator<Item = (&'a str, &'a str)>,
    chosen: Option<&str>,
) -> Row {
    let mut options = vec![Choice::new(DEFAULT, usual)];
    options.extend(devices.map(|(id, name)| Choice::new(id, if name.is_empty() { "Unnamed device" } else { name })));
    // The choice stays for when it is back.
    if let Some(chosen) = chosen.filter(|chosen| !options.iter().any(|option| option.id == *chosen)) {
        options.push(Choice::new(chosen, "Disconnected device"));
    }
    Row::Choice {
        id: id.into(),
        label: label.into(),
        detail: None,
        options,
        chosen: chosen.unwrap_or(DEFAULT).into(),
    }
}

/// What [`device_row`] says was chosen.
pub(crate) fn chosen_device(option: String) -> Option<String> {
    (option != DEFAULT).then_some(option)
}

fn quality_row(settings: &CameraSettings) -> Row {
    let labels = CameraQuality::ALL.map(quality_label);
    Row::Choice {
        id: QUALITY.into(),
        label: "Quality".into(),
        detail: Some("Higher costs everybody more bandwidth".into()),
        options: labels.iter().map(|label| Choice::new(label, label)).collect(),
        chosen: quality_label(settings.quality),
    }
}

fn background(app: &App, settings: &CameraSettings, state: Option<&EffectState>) -> Section {
    let has_effects = has_effects(app);
    let segment = |id: &str, icon, label: &str| Segment {
        id: id.into(),
        icon,
        label: label.into(),
    };
    let chosen = match settings.effect {
        _ if !has_effects => "none",
        EffectKind::None => "none",
        EffectKind::Blur => "blur",
        EffectKind::Picture => "picture",
    };
    let mut rows = vec![Row::Segments {
        id: EFFECT.into(),
        label: "Background".into(),
        options: vec![
            segment("none", Icon::Block, "None"),
            segment("blur", Icon::Blur, "Blur"),
            segment("picture", Icon::Image, "Picture"),
        ],
        chosen: chosen.into(),
        enabled: has_effects,
    }];
    if !has_effects {
        rows.push(Row::muted(
            "Background blur and background replacement are not available on this platform yet. Your camera still works.",
        ));
        return Section::of(rows).headed("Background");
    }
    match settings.effect {
        EffectKind::None => {}
        EffectKind::Blur => {
            let value = f64::from(settings.strength.0);
            rows.push(Row::Slider {
                slider: Slider {
                    id: STRENGTH.into(),
                    icon: Some(Icon::Blur),
                    label: "Strength".into(),
                    value,
                    most: 1.,
                    step: 0.05,
                    shown: percent(value),
                },
            });
        }
        EffectKind::Picture => {
            let (label, detail, button) = if settings.background.is_some() {
                ("Your picture", "Shown behind you, scaled to fill the frame", "Change…")
            } else {
                (
                    "No picture chosen",
                    "Choose one to use it — until then your camera is unchanged",
                    "Choose…",
                )
            };
            let link = Link::about(Icon::Image, label).detail(detail);
            rows.push(link.button(Button::quiet(PICTURE, button)).into());
        }
    }
    match state {
        Some(EffectState::Reduced) => rows.push(Row::muted(
            "This device is struggling with the effect, so some of it has been turned down to keep your camera smooth.",
        )),
        Some(EffectState::Failed { reason }) => {
            rows.push(Row::muted(format!(
                "Your camera effect could not be applied ({reason})."
            )));
        }
        _ => {}
    }
    Section::of(rows).headed("Background")
}
