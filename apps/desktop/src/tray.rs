//! The icon that stands for the app while its window is closed, and for a call as long as there is one.

use std::{
    cell::Cell,
    rc::Rc,
    sync::Arc,
    time::{SystemTime, UNIX_EPOCH},
};

use raindrop_app::{App, Glance, Listener, Outside, Subscription};
use slint::{CloseRequestResponse, ComponentHandle, Timer, TimerMode, Weak, winit_030::WinitWindowAccessor};

use crate::{MainWindow, Tray};

/// The thread that draws has it.
pub struct InTray {
    tray: Rc<Tray>,
    _clock: Timer,
    _subscription: Arc<Subscription>,
}

struct Changed(Weak<Tray>, std::sync::Weak<App>);

impl Listener for Changed {
    fn changed(&self) {
        let app = self.1.clone();
        // It only fails when the app ends.
        let _ = self.0.upgrade_in_event_loop(move |tray| {
            if let Some(app) = app.upgrade() {
                show(&tray, &app.outside());
            }
        });
    }
}

impl InTray {
    /// From here on, closing the window is up to the person's settings, and to whether there is a tray.
    pub fn start(ui: &MainWindow, app: &Arc<App>) -> Result<Self, slint::PlatformError> {
        let tray = Rc::new(Tray::new()?);
        let window = ui.as_weak();
        tray.on_open(move || bring_back(&window));
        let it = app.clone();
        tray.on_use(move |tool| it.clone().press_tool(tool.into()));
        let (it, window) = (app.clone(), ui.as_weak());
        tray.on_settings(move || {
            bring_back(&window);
            it.clone().open_settings();
        });
        tray.on_quit(quit);

        let (it, window) = (app.clone(), ui.as_weak());
        ui.window().on_close_requested(move || {
            let outside = it.outside();
            if outside.keeps_running && raindrop_system::has_tray() {
                return CloseRequestResponse::HideWindow;
            }
            if outside.keeps_running && outside.call.is_some() {
                // There would be no way back to a call.
                if let Some(ui) = window.upgrade() {
                    ui.window().set_minimized(true);
                }
                return CloseRequestResponse::KeepWindowShown;
            }
            quit();
            CloseRequestResponse::HideWindow
        });

        let listener = Arc::new(Changed(tray.as_weak(), Arc::downgrade(app)));
        let subscription = app.subscribe_outside(listener);
        show(&tray, &app.outside());
        // Only a call has a clock.
        let clock = Timer::default();
        let (it, shown) = (app.clone(), tray.as_weak());
        let was_in_call = Cell::new(false);
        clock.start(TimerMode::Repeated, std::time::Duration::from_secs(1), move || {
            let outside = it.outside();
            let is_in_call = outside.call.is_some();
            if let Some(tray) = shown.upgrade()
                && (was_in_call.replace(is_in_call) || is_in_call)
            {
                show(&tray, &outside);
            }
        });
        Ok(Self {
            tray,
            _clock: clock,
            _subscription: subscription,
        })
    }
}

impl Drop for InTray {
    fn drop(&mut self) {
        let _ = self.tray.hide();
    }
}

/// Shows the window, wherever it is.
pub fn bring_back(window: &Weak<MainWindow>) {
    let Some(ui) = window.upgrade() else {
        return;
    };
    if let Err(error) = ui.window().show() {
        log::error!("the window does not come back: {error}");
    }
    ui.window().with_winit_window(|window| {
        window.set_minimized(false);
        window.focus_window();
    });
}

fn quit() {
    // It only fails when the app has ended already.
    let _ = slint::quit_event_loop();
}

fn show(tray: &Tray, outside: &Outside) {
    let now = SystemTime::now().duration_since(UNIX_EPOCH).unwrap_or_default();
    let now = now.as_millis().try_into().unwrap_or(i64::MAX);
    tray.set_text(text(outside.call.as_ref(), now).into());
    tray.set_call(outside.call.as_ref().map(place).unwrap_or_default().into());
    tray.set_is_heard(outside.call.as_ref().is_some_and(|call| call.is_heard));
    tray.set_is_deafened(outside.call.as_ref().is_some_and(|call| call.is_deafened));
    tray.set_has_settings(outside.is_unlocked);
    let is_there = outside.keeps_running || outside.call.is_some();
    let shown = if is_there { tray.show() } else { tray.hide() };
    if let Err(error) = shown {
        log::warn!("the tray does not take the icon: {error}");
    }
}

/// "In General (server)".
fn place(call: &Glance) -> String {
    if call.place.is_empty() {
        call.title.clone()
    } else {
        format!("{} ({})", call.title, call.place)
    }
}

/// What the icon says when it is pointed at.
fn text(call: Option<&Glance>, now_ms: i64) -> String {
    let Some(call) = call else {
        return "Raindrop".into();
    };
    if call.is_reconnecting {
        return "Raindrop — Reconnecting…".into();
    }
    let state = if call.is_deafened {
        ", deafened"
    } else if !call.is_heard {
        ", muted"
    } else {
        ""
    };
    let clock = call
        .since_ms
        .map(|since| format!(" · {}", clock((now_ms - since) / 1000)));
    format!("Raindrop — {}{state}{}", place(call), clock.unwrap_or_default())
}

/// As `4:07` or `1:02:33`.
fn clock(seconds: i64) -> String {
    let seconds = seconds.max(0);
    let (hours, minutes, seconds) = (seconds / 3600, seconds / 60 % 60, seconds % 60);
    if hours > 0 {
        format!("{hours}:{minutes:02}:{seconds:02}")
    } else {
        format!("{minutes}:{seconds:02}")
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_icon_says_how_the_call_is() {
        assert_eq!(text(None, 0), "Raindrop");
        let call = Glance {
            title: "In General".into(),
            place: "Home".into(),
            since_ms: Some(1_000),
            is_heard: true,
            is_deafened: false,
            is_reconnecting: false,
            people: 2,
            is_sharing: false,
            has_camera: false,
            is_encrypted: true,
            is_concealed: false,
            is_prominent: true,
        };
        assert_eq!(text(Some(&call), 248_000), "Raindrop — In General (Home) · 4:07");
        let muted = Glance {
            is_heard: false,
            ..call.clone()
        };
        assert_eq!(
            text(Some(&muted), 3_754_000),
            "Raindrop — In General (Home), muted · 1:02:33"
        );
        // The app is locked, so that nobody is named.
        let concealed = Glance {
            title: "In a voice call".into(),
            place: String::new(),
            since_ms: None,
            is_deafened: true,
            ..call.clone()
        };
        assert_eq!(text(Some(&concealed), 0), "Raindrop — In a voice call, deafened");
        let lost = Glance {
            is_reconnecting: true,
            ..call
        };
        assert_eq!(text(Some(&lost), 0), "Raindrop — Reconnecting…");
    }
}
