//! The system's notifications: one for each channel, which another for it takes the place of. Opening one is told for
//! as long as the app runs.

use std::sync::OnceLock;

/// What a notification is about: the server, the channel and the message.
type Open = Box<dyn Fn(&str, &str, &str) + Send + Sync>;

static OPEN: OnceLock<Open> = OnceLock::new();

/// Has `open` called whenever the person opens a notification, from any thread. Only the first is.
pub fn on_open(open: impl Fn(&str, &str, &str) + Send + Sync + 'static) {
    let _ = OPEN.set(Box::new(open));
}

pub fn notify(server: &str, channel: &str, message: &str, title: &str, text: &str) {
    if let Err(error) = system::notify([server, channel, message], title, text) {
        log::warn!("notifications: not shown: {error}");
    }
}

/// Takes down what is shown for a channel, or for the whole server.
pub fn clear(server: &str, channel: Option<&str>) {
    if let Err(error) = system::clear(server, channel) {
        log::warn!("notifications: not taken down: {error}");
    }
}

#[cfg(windows)]
mod system {
    use std::sync::OnceLock;

    use windows::{
        Data::Xml::Dom::XmlDocument,
        Foundation::TypedEventHandler,
        UI::Notifications::{ToastActivatedEventArgs, ToastNotification, ToastNotificationManager},
        Win32::UI::Shell::SetCurrentProcessExplicitAppUserModelID,
        core::{HSTRING, IInspectable, Interface, Result},
    };

    use super::OPEN;

    const APP: &str = "Raindrop.Client";
    /// Between the parts of what a toast is about. They are ids, so none has one in it.
    const BETWEEN: char = '|';

    /// Windows shows toasts only for an app that it knows by name.
    fn app() -> Result<HSTRING> {
        static KNOWN: OnceLock<Result<()>> = OnceLock::new();
        let id = HSTRING::from(APP);
        let known = KNOWN.get_or_init(|| {
            // SAFETY: the text ends in a zero and lives through the call.
            unsafe { SetCurrentProcessExplicitAppUserModelID(&id) }?;
            let key = windows_registry::CURRENT_USER.create(format!("Software\\Classes\\AppUserModelId\\{APP}"))?;
            key.set_string("DisplayName", "Raindrop")
        });
        known.clone()?;
        Ok(id)
    }

    fn escaped(text: &str) -> String {
        let mut escaped = String::with_capacity(text.len());
        for letter in text.chars() {
            match letter {
                '&' => escaped.push_str("&amp;"),
                '<' => escaped.push_str("&lt;"),
                '>' => escaped.push_str("&gt;"),
                '"' => escaped.push_str("&quot;"),
                '\'' => escaped.push_str("&apos;"),
                letter => escaped.push(letter),
            }
        }
        escaped
    }

    pub fn notify(about: [&str; 3], title: &str, text: &str) -> Result<()> {
        let app = app()?;
        let launch = about.join(&BETWEEN.to_string());
        let xml = format!(
            "<toast launch=\"{}\"><visual><binding template=\"ToastGeneric\"><text>{}</text><text>{}</text></binding>\
             </visual></toast>",
            escaped(&launch),
            escaped(title),
            escaped(text),
        );
        let document = XmlDocument::new()?;
        document.LoadXml(&HSTRING::from(xml))?;
        let toast = ToastNotification::CreateToastNotification(&document)?;
        let [server, channel, _] = about.map(HSTRING::from);
        toast.SetTag(&channel)?;
        toast.SetGroup(&server)?;
        let opened = TypedEventHandler::<ToastNotification, IInspectable>::new(|_, event| {
            if let Some(event) = event.as_ref() {
                let launch = event.cast::<ToastActivatedEventArgs>()?.Arguments()?.to_string();
                let parts: Vec<_> = launch.split(BETWEEN).collect();
                if let (Some(open), [server, channel, message]) = (OPEN.get(), &parts[..]) {
                    open(server, channel, message);
                }
            }
            Ok(())
        });
        toast.Activated(&opened)?;
        ToastNotificationManager::CreateToastNotifierWithId(&app)?.Show(&toast)
    }

    pub fn clear(server: &str, channel: Option<&str>) -> Result<()> {
        let (app, server) = (app()?, HSTRING::from(server));
        let shown = ToastNotificationManager::History()?;
        match channel {
            Some(channel) => shown.RemoveGroupedTagWithId(&HSTRING::from(channel), &server, &app),
            None => shown.RemoveGroupWithId(&server, &app),
        }
    }
}

#[cfg(target_os = "linux")]
mod system {
    use std::{
        collections::HashMap,
        sync::{Mutex, MutexGuard, OnceLock, PoisonError},
        thread,
    };

    use zbus::{
        MatchRule, Result,
        blocking::{Connection, MessageIterator},
        message::Type,
        zvariant::Value,
    };

    use super::OPEN;

    const SERVICE: &str = "org.freedesktop.Notifications";
    const PATH: &str = "/org/freedesktop/Notifications";
    /// The app's desktop file, which its icon and its name come from.
    const APP: &str = "com.raindrop.raindrop_client";

    /// Each that is shown, by the desktop's number for it: the server, the channel and the message.
    type Shown = HashMap<u32, [String; 3]>;

    fn shown() -> MutexGuard<'static, Shown> {
        static SHOWN: OnceLock<Mutex<Shown>> = OnceLock::new();
        let shown = SHOWN.get_or_init(Mutex::default).lock();
        shown.unwrap_or_else(PoisonError::into_inner)
    }

    fn desktop() -> Result<&'static Connection> {
        static DESKTOP: OnceLock<Result<Connection>> = OnceLock::new();
        let connection = DESKTOP.get_or_init(|| {
            let connection = Connection::session()?;
            let heard = connection.clone();
            thread::spawn(move || {
                if let Err(error) = listen(&heard) {
                    log::warn!("notifications: opening one is not heard of: {error}");
                }
            });
            Ok(connection)
        });
        connection.as_ref().map_err(Clone::clone)
    }

    fn listen(connection: &Connection) -> Result<()> {
        let rule = MatchRule::builder()
            .msg_type(Type::Signal)
            .interface(SERVICE)?
            .path(PATH)?
            .build();
        for message in MessageIterator::for_match_rule(rule, connection, None)? {
            let message = message?;
            match message.header().member().map(|member| member.as_str()) {
                Some("ActionInvoked") => {
                    let (id, _): (u32, String) = message.body().deserialize()?;
                    let about = shown().get(&id).cloned();
                    if let Some((open, [server, channel, message])) = OPEN.get().zip(about) {
                        open(&server, &channel, &message);
                    }
                }
                Some("NotificationClosed") => {
                    let (id, _): (u32, u32) = message.body().deserialize()?;
                    shown().remove(&id);
                }
                _ => {}
            }
        }
        Ok(())
    }

    fn number_of(server: &str, channel: &str) -> Option<u32> {
        let shown = shown();
        let mut shown = shown.iter();
        let is_it = |(_, [on, here, _]): &(&u32, &[String; 3])| on == server && here == channel;
        shown.find(is_it).map(|(id, _)| *id)
    }

    pub fn notify(about: [&str; 3], title: &str, text: &str) -> Result<()> {
        let desktop = desktop()?;
        let before = number_of(about[0], about[1]).unwrap_or_default();
        // The first is what opening the notification itself does.
        let actions = ["default", "Open"];
        let hints = HashMap::from([
            ("desktop-entry", Value::from(APP)),
            ("category", Value::from("im.received")),
        ]);
        let request = ("Raindrop", before, "", title, text, &actions[..], hints, -1i32);
        let answer = desktop.call_method(Some(SERVICE), PATH, Some(SERVICE), "Notify", &request)?;
        let id: u32 = answer.body().deserialize()?;
        shown().insert(id, about.map(str::to_owned));
        Ok(())
    }

    pub fn clear(server: &str, channel: Option<&str>) -> Result<()> {
        let is_it = |[on, here, _]: &[String; 3]| on == server && channel.is_none_or(|channel| here == channel);
        let ids: Vec<_> = {
            let shown = shown();
            let found = shown.iter().filter(|(_, about)| is_it(about));
            found.map(|(id, _)| *id).collect()
        };
        for id in ids {
            shown().remove(&id);
            desktop()?.call_method(Some(SERVICE), PATH, Some(SERVICE), "CloseNotification", &id)?;
        }
        Ok(())
    }
}

#[cfg(not(any(windows, target_os = "linux")))]
mod system {
    use std::convert::Infallible;

    pub fn notify(_: [&str; 3], _: &str, _: &str) -> Result<(), Infallible> {
        let _ = &super::OPEN;
        Ok(())
    }

    pub fn clear(_: &str, _: Option<&str>) -> Result<(), Infallible> {
        Ok(())
    }
}
