//! Calls between two people, as the screens show them. Cameras and screens are blue all over, and no sound device is
//! opened.

use std::sync::atomic::AtomicU32;

use raindrop_core::voice::Canvas;
use raindrop_media_api::Size;
use raindrop_testing::MediaServer;
use tokio::task::JoinHandle;

use super::*;
use crate::{
    Bars, CallFilm, CallPerson, CallSystem, CameraWish, MainPane, PictureFormat, PicturePlane, Preview, ScreenBegun,
    ScreenWish, SystemBrowser, SystemCamera, SystemScreen, TileLook, Tool, VoiceFoot, VoiceState, VoiceView,
    WithoutSound,
};

/// A server with calls, and what carries them.
fn servers() -> Option<(RaindropServer, MediaServer)> {
    let Some(media) = MediaServer::start() else {
        eprintln!("skipped: livekit-server is not installed");
        return None;
    };
    let settings = media.settings();
    let settings: Vec<_> = settings.iter().map(|(name, value)| (*name, value.as_str())).collect();
    Some((RaindropServer::start(&settings)?, media))
}

/// The person's own system, where everything is blue.
#[derive(Default)]
pub struct Painted {
    camera: Mutex<Option<JoinHandle<()>>>,
    screen: Mutex<Option<JoinHandle<()>>>,
    /// Whether the person keeps the screen, or the microphone, from the app.
    is_forbidden: AtomicBool,
    is_unheard: AtomicBool,
}

fn paint(width: u32, height: u32, frame_rate: u32, film: Arc<CallFilm>) -> Option<JoinHandle<()>> {
    // Blue first.
    let picture = [255u8, 0, 0, 255].repeat((width * height) as usize);
    Some(tokio::spawn(async move {
        let mut ticks = tokio::time::interval(Duration::from_secs(1) / frame_rate);
        loop {
            ticks.tick().await;
            let plane = PicturePlane {
                address: picture.as_ptr() as u64,
                stride: width * 4,
            };
            film.take(width, height, PictureFormat::Bgra, &[plane]);
        }
    }))
}

fn end(painting: &Mutex<Option<JoinHandle<()>>>) {
    if let Some(painting) = painting.lock().take() {
        painting.abort();
    }
}

#[async_trait::async_trait]
impl CallSystem for Painted {
    fn load_engine(&self) {}

    async fn cameras(&self) -> Vec<SystemCamera> {
        let camera = |id: &str, name: &str, is_front| SystemCamera {
            id: id.into(),
            name: name.into(),
            is_front,
        };
        vec![camera("1", "Built-in", true), camera("2", "Desk", false)]
    }

    async fn start_camera(&self, wanted: CameraWish, film: Arc<CallFilm>) -> Result<(), PlatformError> {
        if wanted.camera.as_deref() == Some("2") {
            let reason = "it is in use".into();
            return Err(PlatformError::Failed { reason });
        }
        end(&self.camera);
        *self.camera.lock() = paint(wanted.width, wanted.height, wanted.frame_rate, film);
        Ok(())
    }

    async fn stop_camera(&self) {
        end(&self.camera);
    }

    async fn screens(&self) -> Result<Option<Vec<SystemScreen>>, PlatformError> {
        let screen = |id: &str, name: &str, path: Option<&str>| SystemScreen {
            id: id.into(),
            name: name.into(),
            is_window: path.is_some(),
            path: path.map(Into::into),
            picture: None,
        };
        let screens = vec![
            screen("1", "Screen 1", None),
            screen("7", "Notes", Some("/apps/notes/notes")),
            screen("8", "News", Some("/apps/firefox/firefox")),
            screen("9", "Weather", Some("/apps/google-chrome/google-chrome")),
            screen("10", "Maps", Some("/apps/own/browser")),
        ];
        Ok((!self.is_forbidden.load(Relaxed)).then_some(screens))
    }

    async fn prepare_screen(&self, _: bool) -> bool {
        true
    }

    async fn start_screen(&self, wanted: ScreenWish, film: Arc<CallFilm>) -> Result<ScreenBegun, PlatformError> {
        *self.screen.lock() = paint(1280, 720, wanted.frame_rate, film);
        Ok(ScreenBegun {
            has_sound: wanted.with_sound,
            no_sound: None,
        })
    }

    async fn set_screen_sound(&self, on: bool) -> bool {
        on
    }

    fn no_screen_sound(&self) -> Option<WithoutSound> {
        None
    }

    fn browsers(&self) -> Vec<SystemBrowser> {
        let browser = |name: &str, path: &str| SystemBrowser {
            name: name.into(),
            path: path.into(),
        };
        vec![
            browser("Firefox", "/apps/firefox/firefox"),
            browser("Google Chrome", "/apps/google-chrome/google-chrome"),
            browser("Ownmade", "/apps/own/browser"),
        ]
    }

    fn open_page(&self, _: String, _: String) -> Result<(), PlatformError> {
        let reason = "there is none".into();
        Err(PlatformError::Failed { reason })
    }

    async fn stop_screen(&self) {
        end(&self.screen);
    }

    async fn begin_sound(&self, _: bool) -> bool {
        !self.is_unheard.load(Relaxed)
    }

    fn set_loud(&self, _: bool) {}

    fn end_sound(&self) {}
}

/// Counts what is drawn on it.
#[derive(Default)]
struct Seen(AtomicU32);

impl Canvas for Seen {
    fn draw(&self, _: Size, _: u16, _: &[u8]) {
        self.0.fetch_add(1, Relaxed);
    }
}

impl Device {
    async fn makes_voice_channel(&self, name: &str) {
        self.view().press("voice".into());
        self.write("Channel name", name).await;
        self.press("Create").await;
        self.waits(name, || self.listed(name)).await;
    }

    /// Opens a voice channel, which joins nothing.
    async fn opens_voice(&self, name: &str) -> Arc<VoiceView> {
        let channel = self.waits(name, || self.listed(name)).await;
        self.view().open_channel(channel.id);
        self.waits(name, || match self.view().main() {
            MainPane::Voice { voice } if voice.state().title == name => Some(voice),
            _ => None,
        })
        .await
    }

    async fn shows<T>(&self, what: &str, view: &Arc<VoiceView>, found: impl Fn(&VoiceState) -> Option<T>) -> T {
        self.waits(what, || found(&view.state())).await
    }

    async fn joins_voice(&self, name: &str) -> Arc<VoiceView> {
        let view = self.opens_voice(name).await;
        self.shows("the way in", &view, |state| match &state.foot {
            VoiceFoot::Join { button, .. } => button.enabled.then_some(()),
            VoiceFoot::InCall { .. } => None,
        })
        .await;
        view.clone().press("join".into());
        self.shows("the call", &view, |state| {
            matches!(&state.foot, VoiceFoot::InCall { is_waiting: false, .. }).then_some(())
        })
        .await;
        view
    }

    async fn sees_call(&self, what: &str, is_so: impl Fn(&Bars) -> bool) -> Bars {
        self.waits(what, || Some(self.app.bars()).filter(&is_so)).await
    }

    /// Those in the call of the voice channel with this name, as the channel list has them.
    fn callers(&self, channel: &str) -> Vec<CallPerson> {
        self.listed(channel).map(|channel| channel.callers).unwrap_or_default()
    }

    async fn chooses(&self, label: &str, option: &str) {
        let screen = self.sees(label).await;
        let page = screen.page();
        let mut rows = page.sections.iter().flat_map(|section| &section.rows);
        let id = rows.find_map(|row| match row {
            Row::Choice { id, label: it, .. } | Row::Segments { id, label: it, .. } if it == label => Some(id),
            _ => None,
        });
        screen.choose(id.expect("a choice"), option);
    }

    async fn has_preview(&self, what: &str, is_it: impl Fn(&Preview) -> bool) {
        self.finds(what, |page| {
            let mut rows = page.sections.iter().flat_map(|section| &section.rows);
            rows.any(|row| matches!(row, Row::Preview { view } if is_it(view)))
        })
        .await;
    }

    /// Something of this feed is really drawn.
    async fn draws(&self, feed: u64) {
        let canvas = Arc::<Seen>::default();
        let size = Size {
            width: 320,
            height: 180,
        };
        let _drawing = self.app.draw_on(feed, size, canvas.clone());
        self.waits("a picture", || (canvas.0.load(Relaxed) > 2).then_some(()))
            .await;
    }
}

fn tool<'a>(tools: &'a [Tool], id: &str) -> &'a Tool {
    tools.iter().find(|tool| tool.id == id).expect("the button is there")
}

fn tile(state: &VoiceState, name: &str) -> Option<TileLook> {
    let tile = state.tiles.iter().find(|tile| tile.name == name)?;
    Some(tile.look.clone())
}

fn marks(person: &CallPerson) -> Vec<&str> {
    person.marks.iter().map(|mark| mark.label.as_str()).collect()
}

/// Ana, whose server it is, and Bob, with the lounge that she has made.
async fn two(server: &RaindropServer) -> (Device, Device) {
    let (ana, bob) = (Device::new(), Device::new());
    ana.begins().await;
    ana.joins(server, "Home", "ana").await;
    ana.makes_voice_channel("Lounge").await;
    bob.begins().await;
    bob.joins(server, "Home", "bob").await;
    (ana, bob)
}

#[tokio::test(flavor = "multi_thread")]
async fn people_join_a_call_hear_each_other_and_are_kept_in_order() {
    let Some((server, _media)) = servers() else {
        return;
    };
    let (ana, bob) = two(&server).await;

    let view = ana.opens_voice("Lounge").await;
    let state = view.state();
    assert_eq!(state.nobody.as_deref(), Some("Nobody is here yet."));
    assert!(ana.app.bars().call.is_none(), "opening it joins nothing");
    let tools = ana.app.bars().person;
    let camera = tool(&tools, "voice.camera");
    assert!(!camera.enabled && camera.label == "Join a call to show your camera");
    // Muted before there is a call, as a headset's switch would be.
    ana.app.clone().press_tool("voice.mute".into());
    ana.sees_call("a muted microphone", |call| {
        tool(&call.person, "voice.mute").label == "Unmute"
    })
    .await;

    ana.calls.is_unheard.store(true, Relaxed);
    let view = ana.joins_voice("Lounge").await;
    let call = ana.sees_call("the call", |call| {
        call.call.as_ref().is_some_and(|bar| bar.label == "Voice connected")
    });
    let bar = call.await.call.unwrap();
    assert_eq!((bar.place.as_str(), bar.lock), ("Lounge / Home", crate::Icon::Lock));
    let glance = ana
        .waits("the call outside the window", || ana.app.outside().call)
        .await;
    assert_eq!((glance.title.as_str(), glance.place.as_str()), ("In Lounge", "Home"));
    assert!(glance.since_ms.is_some() && !glance.is_heard && glance.is_encrypted && !glance.is_concealed);
    // Whoever has not unlocked the app sees that there is a call, and not where.
    let lock = &ana.app.core().lock;
    lock.lock();
    let hidden = ana.waits("the call without its name", || {
        ana.app.outside().call.filter(|call| call.is_concealed)
    });
    let hidden = hidden.await;
    assert_eq!((hidden.title.as_str(), hidden.place.as_str()), ("In a voice call", ""));
    lock.unlock();
    let state = view.state();
    assert!(state.counters[0].text.starts_with("1 / "), "{:?}", state.counters);
    assert_eq!(state.tiles[0].name, "ana (you)");

    // Bob sees who is there before he joins.
    let row = bob.waits("ana in the list", || bob.callers("Lounge").pop());
    let row = row.await;
    assert_eq!((row.name.as_str(), marks(&row)), ("ana", vec!["Muted"]));
    let his = bob.joins_voice("Lounge").await;
    // The system asks for the microphone once she wants to be heard, and she can think again.
    ana.app.clone().press_tool("voice.mute".into());
    ana.sees_call("that nobody hears her", |call| {
        tool(&call.person, "voice.mute")
            .label
            .starts_with("Your microphone could not be opened")
    })
    .await;
    ana.calls.is_unheard.store(false, Relaxed);
    ana.app.clone().press_tool("voice.mute".into());
    for device in [&ana, &bob] {
        device
            .waits("both speaking", || {
                (device.app.speaking().members.len() == 2).then_some(())
            })
            .await;
    }

    // How ana hears him is hers alone.
    let id = bob.open().session.user.user_id.clone();
    view.clone().open_caller(id.clone());
    let menu = ana.sees("Mute for everyone").await;
    menu.slide("volume", 0.5);
    menu.switch("mute", true);
    ana.waits("the mark", || {
        let bob = ana.callers("Lounge").into_iter().find(|caller| caller.id == id)?;
        marks(&bob).contains(&"Muted by you").then_some(())
    })
    .await;
    assert_eq!(ana.app.media_of(&ana.open().session.server.id, &id).volume, 0.5);
    assert!(his.state().banners.is_empty());

    ana.press("Mute for everyone").await;
    let banner = bob.shows("why nobody hears him", &his, |state| state.banners.first().cloned());
    let banner = banner.await;
    assert_eq!(banner.text, "A moderator muted you for everyone. You can still listen.");
    assert!(banner.button.is_none());
    let call = bob.app.bars();
    let mute = tool(&call.person, "voice.mute");
    assert!(mute.is_wrong && mute.label == "Muted for everyone by a moderator");
    ana.press("Unmute for everyone").await;
    bob.shows("him heard again", &his, |state| state.banners.is_empty().then_some(()))
        .await;
    ana.closes("Mute for everyone").await;

    // Another call takes the place of this one.
    ana.makes_voice_channel("Office").await;
    let office = ana.opens_voice("Office").await;
    let foot = ana.shows("the way over", &office, |state| match &state.foot {
        VoiceFoot::Join { button, .. } if button.label == "Switch to this call" => Some(()),
        _ => None,
    });
    foot.await;
    bob.app.clone().press_tool("leave".into());
    bob.sees_call("no call", |call| call.call.is_none()).await;
    ana.waits("bob gone", || (ana.callers("Lounge").len() == 1).then_some(()))
        .await;

    // Quitting hangs up first.
    let app = ana.app.clone();
    tokio::task::spawn_blocking(move || app.leave_call()).await.unwrap();
    bob.waits("nobody", || bob.callers("Lounge").is_empty().then_some(()))
        .await;
}

#[tokio::test(flavor = "multi_thread")]
async fn cameras_and_screens_are_chosen_shown_and_put_away() {
    let Some((server, _media)) = servers() else {
        return;
    };
    let (ana, bob) = two(&server).await;
    let (hers, his) = (ana.joins_voice("Lounge").await, bob.joins_voice("Lounge").await);

    // The person sees what others would, before they do.
    ana.app.clone().press_tool("voice.camera".into());
    ana.has_preview("what the camera sees", |view| {
        matches!(view, Preview::Live { is_mirrored: true, .. })
    })
    .await;
    ana.chooses("Camera", "2").await;
    ana.has_preview(
        "what is wrong",
        |view| matches!(view, Preview::Failed { detail, .. } if detail == "it is in use"),
    )
    .await;
    ana.chooses("Camera", "1").await;
    ana.has_preview("the camera again", |view| matches!(view, Preview::Live { .. }))
        .await;
    ana.chooses("Quality", "360p").await;
    assert_eq!(tile(&his.state(), "ana"), Some(TileLook::Avatar), "nobody sees it yet");
    ana.press("Turn camera on").await;
    let own = ana.shows("herself", &hers, |state| match tile(state, "ana (you)")? {
        TileLook::Camera { feed, is_mirrored } => is_mirrored.then_some(feed),
        _ => None,
    });
    ana.draws(own.await).await;
    let seen = bob.shows("ana's camera", &his, |state| match tile(state, "ana")? {
        TileLook::Camera { feed, is_mirrored } => (!is_mirrored).then_some(feed),
        _ => None,
    });
    bob.draws(seen.await).await;

    // Bob would rather not see it.
    his.clone().open_caller(ana.open().session.user.user_id.clone());
    bob.turns("Hide camera", true).await;
    bob.press("Close").await;
    let show = bob.shows("it hidden", &his, |state| match tile(state, "ana")? {
        TileLook::Hidden { button, .. } => button,
        _ => None,
    });
    his.clone().press(show.await.id);
    bob.shows("it again", &his, |state| {
        matches!(tile(state, "ana")?, TileLook::Camera { .. }).then_some(())
    })
    .await;
    ana.app.clone().press_tool("voice.camera".into());
    bob.shows("no camera", &his, |state| {
        (tile(state, "ana")? == TileLook::Avatar).then_some(())
    })
    .await;

    // A window.
    ana.app.clone().press_tool("voice.screen".into());
    ana.sees("Also share this computer's sound").await;
    ana.chooses("What to share", "windows").await;
    let picker = ana.sees("Also share this window's sound").await;
    // A browser plays all its tabs as one, and only some can do something about it.
    for (source, why) in [
        (
            "source 8",
            "Firefox plays all its tabs as one and can't give out the sound of a single tab",
        ),
        ("source 10", "Ownmade isn't built on Chromium, Firefox or WebKit"),
        ("source 9", "To share a single tab with its sound, choose Browser tab."),
    ] {
        picker.press(source);
        ana.sees(why).await;
    }
    ana.press("Share a browser tab instead").await;
    ana.sees("Also share the tab's sound").await;
    ana.sees("Google Chrome").await;
    ana.chooses("What to share", "windows").await;
    let picker = ana.sees("Also share this window's sound").await;
    picker.press("source 7");
    pause().await;
    ana.turns("Also share this window's sound", true).await;
    // Once more only chooses it again, unless it is a double click.
    tokio::time::sleep(Duration::from_millis(600)).await;
    picker.press("source 7");
    pause().await;
    ana.sees("Share your screen").await.press("source 7");
    let own = ana.shows("what she shares", &hers, |state| {
        state.own_share.clone().filter(|own| own.feed.is_some())
    });
    let own = own.await;
    assert_eq!(own.text, "You're sharing “Notes”, with its sound");
    let card = bob.shows("the offer", &his, |state| {
        state.cards.first().filter(|card| !card.is_starting).cloned()
    });
    let card = card.await;
    assert_eq!(card.text, "ana is sharing a window, with its sound");
    his.clone().press(card.button.unwrap().id);
    let stage = bob.shows("the share", &his, |state| state.stage.clone()).await;
    assert!(stage.volume.is_some() && stage.quality[0].chosen);
    bob.draws(stage.feed).await;
    his.pick(&stage.member, "low");
    bob.shows("less of it", &his, |state| {
        state.stage.as_ref()?.quality[3].chosen.then_some(())
    })
    .await;
    his.clone().press(format!("full {}", stage.member));
    bob.waits("it as large as the window", || bob.app.window().full_share?.feed)
        .await;
    // She changes her mind about the sound, twice, and the picture goes on.
    for (has_sound, text) in [(false, "“Notes”"), (true, "“Notes”, with its sound")] {
        let button = ana.shows("the button", &hers, |state| {
            state
                .own_share
                .as_ref()
                .map(|own| own.sound.clone())
                .filter(|sound| sound.enabled)
        });
        hers.clone().press(button.await.id);
        ana.shows("the sound changed", &hers, |state| {
            (state.own_share.as_ref()?.text == format!("You're sharing {text}")).then_some(())
        })
        .await;
        bob.shows("whether he hears it", &his, |state| {
            (state.stage.as_ref()?.volume.is_some() == has_sound).then_some(())
        })
        .await;
    }
    bob.app.close_full_share();
    assert!(bob.app.window().full_share.is_none());
    his.clone().press(format!("full {}", stage.member));
    bob.waits("it large again", || bob.app.window().full_share).await;

    // It ends for everybody when she says so, however they look at it.
    ana.app.clone().press_tool("voice.screen".into());
    bob.waits("the window again", || {
        bob.app.window().full_share.is_none().then_some(())
    })
    .await;
    bob.shows("no share", &his, |state| {
        (state.stage.is_none() && state.cards.is_empty()).then_some(())
    })
    .await;
    ana.shows("no bar", &hers, |state| state.own_share.is_none().then_some(()))
        .await;

    // Without leave to see the screen, it says where to give it.
    ana.calls.is_forbidden.store(true, Relaxed);
    ana.app.clone().press_tool("voice.screen".into());
    ana.sees("Raindrop is not allowed to record the screen.").await;
    ana.press("Cancel").await;
}

#[tokio::test(flavor = "multi_thread")]
async fn how_calls_sound_is_set_once_for_all_of_them() {
    let device = Device::with(Machine {
        is_phone: true,
        has_owner_check: AtomicBool::new(true),
        ..Machine::default()
    });
    device.begins().await;
    device.sees("Also back up to iCloud Keychain?").await;
    device.press("Cancel").await;
    let Some(server) = RaindropServer::start(&[]) else {
        return;
    };
    device.joins(&server, "Home", "ana").await;
    // A server without calls has no voice channels to join, and the settings are there all the same.
    assert!(
        !device
            .app
            .bars()
            .person
            .iter()
            .any(|tool| tool.id == "voice.speakerphone")
    );
    assert!(
        device
            .app
            .bars()
            .narrow
            .iter()
            .any(|tool| tool.id == "voice.speakerphone")
    );
    device.app.clone().open_settings();
    let page = device.sees("Camera & effects").await;
    page.slide("voice volume", 1.5);
    device
        .finds("the volume", |page| {
            let mut rows = page.sections.iter().flat_map(|section| &section.rows);
            rows.any(|row| matches!(row, Row::Slider { slider } if slider.shown == "150%"))
        })
        .await;
    device.turns("Noise suppression", false).await;
    let settings = device.app.core().shared.voice.get();
    assert!(settings.volume == 1.5 && !settings.suppresses_noise && settings.cancels_echo);
    let said = said(&page.page());
    assert!(!said.contains(&"Microphone".into()), "a phone chooses by itself");
    assert!(said.contains(&"540p · no effect".into()), "{said:?}");
}
