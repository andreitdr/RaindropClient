//! What only the system can do, which each UI implements in its own language.

use std::{collections::HashMap, panic, path::Path, sync::Arc};

use futures_util::future::{BoxFuture, FutureExt};
use log::{Level, LevelFilter, Log, Metadata, Record};
use raindrop_core::{
    device_sync::finding::{Announcement, Discovery, Heard, SERVICE, Service},
    files::{Still, Stills},
    person::cloud::CloudStore,
    storage::{Keystore, KeystoreError},
};
use zeroize::Zeroizing;

#[derive(Debug, thiserror::Error, uniffi::Error)]
pub enum PlatformError {
    /// In the system's own words.
    #[error("{reason}")]
    Failed { reason: String },
}

impl From<uniffi::UnexpectedUniFFICallbackError> for PlatformError {
    fn from(error: uniffi::UnexpectedUniFFICallbackError) -> Self {
        Self::Failed { reason: error.reason }
    }
}

/// May be called on any thread but the one that draws. The calls that are not `async` may take their time.
#[uniffi::export(with_foreign)]
#[async_trait::async_trait]
pub trait Platform: Send + Sync {
    // The system's keystore.
    fn read_secret(&self, key: String) -> Result<Option<String>, PlatformError>;
    fn write_secret(&self, key: String, value: String) -> Result<(), PlatformError>;
    /// Deleting what is not there is no error.
    fn delete_secret(&self, key: String) -> Result<(), PlatformError>;

    /// Whether the system can check that the person here is the device's owner, by any means it has.
    fn can_check_owner(&self) -> bool;
    /// Has the system check it. `reason` says what for. False when they gave up or are not.
    async fn is_owner(&self, reason: String) -> bool;

    /// Before a server is reached for: Android has the person agree before an app may talk to a machine on their own
    /// network. Returns whether that is allowed now and was not before.
    async fn allow_reaching(&self, host: String) -> bool;

    fn copy(&self, text: String);

    /// Lets the person choose files to send. Those that are not on the disk are copied into `folder`, which exists.
    async fn pick_files(&self, folder: String) -> Vec<PickedFile>;
    /// Asks where a file with this name is to be saved. Phones only ask once there is something to save.
    async fn choose_place(&self, name: String) -> SavePlace;
    /// Phones: has the person say where a copy of the file at `path` goes. False when they give up.
    async fn export_file(&self, path: String, name: String, mime_type: String) -> Result<bool, PlatformError>;
    /// A frame from near the beginning of the video at `path`. `None` when the system cannot read it.
    async fn video_still(&self, path: String) -> Option<VideoStill>;

    /// Lets the person choose one picture: from their photos on a phone. It is copied into `folder`, which exists, if it
    /// is not on the disk. Returns where it is.
    async fn pick_picture(&self, folder: String) -> Option<String>;

    /// Asks whether the app may show notifications, where the system wants that asked. It asks the person only once.
    async fn allow_notifications(&self) -> bool;
    /// Takes the place of an earlier one for the same channel. Opening it calls
    /// [`App::open_notification`](crate::App::open_notification).
    fn show_notification(&self, notification: Notification);
    /// Takes down what is shown for a channel, or for a whole server.
    fn clear_notifications(&self, server: String, channel: Option<String>);
    /// Phones: where pushes reach the app while it does not run. `None` elsewhere, and while the system has none.
    async fn push_token(&self) -> Option<PushToken>;
    /// What a server's pushes are encrypted with, for whatever shows them while the app does not run. `None` once the
    /// server is gone.
    fn keep_push_key(&self, server: String, key: Option<PushKey>);

    // Phones: where the system brings a small secret to the person's next one, encrypted end to end. One entry, written
    // whole. No other system is asked.
    /// Whether what is written now would be encrypted end to end.
    async fn is_cloud_encrypted(&self) -> Result<bool, PlatformError>;
    async fn read_cloud(&self) -> Result<Option<Vec<u8>>, PlatformError>;
    async fn write_cloud(&self, bytes: Vec<u8>) -> Result<(), PlatformError>;
    /// Takes it out of the cloud too.
    async fn delete_cloud(&self) -> Result<(), PlatformError>;

    /// Announces `own` on the local network as a service of the type `kind`, such as `_name._tcp`, and tells `heard` of
    /// all there are of that type, this one included or not, until [`stop_discovery`](Self::stop_discovery). Fails when
    /// the system has nothing of the kind, or does not let the app look.
    async fn start_discovery(
        &self,
        kind: String,
        own: NetworkService,
        heard: Arc<HeardServices>,
    ) -> Result<(), PlatformError>;
    async fn stop_discovery(&self);

    /// One line for the system's log. Never anything the person wrote, nor a secret.
    fn log(&self, level: LogLevel, line: String);
}

/// A service on the local network, as DNS-SD has it.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct NetworkService {
    pub name: String,
    /// Its TXT record.
    pub records: HashMap<String, String>,
    /// Empty for the device's own. A link-local IPv6 address has the network interface it is good on after a `%`.
    pub addresses: Vec<String>,
    pub port: u16,
}

/// What the system tells of the services it finds.
#[derive(uniffi::Object)]
pub struct HeardServices(Heard);

#[uniffi::export]
impl HeardServices {
    /// One is there, or something about it is another now. Only once its addresses are known.
    pub fn found(&self, service: NetworkService) {
        self.0.found(Service {
            tag: service.records.get(TAG).cloned().unwrap_or_default(),
            name: service.name,
            addresses: service.addresses,
            port: service.port,
        });
    }

    pub fn lost(&self, name: &str) {
        self.0.lost(name);
    }

    /// The system no longer lets the app look, or never did: some only say so once the person has.
    pub fn refused(&self) {
        self.0.refused();
    }
}

/// A file to send, wherever it came from.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct PickedFile {
    /// What it is called for whoever receives it.
    pub name: String,
    pub path: String,
}

#[derive(Clone, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum SavePlace {
    Path {
        path: String,
    },
    /// Asked about by [`Platform::export_file`].
    Later,
    /// They gave up.
    Nowhere,
}

/// Says that somebody wrote, and never what: it is shown outside the app's lock.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
#[uniffi(name = "MessageNotification")]
pub struct Notification {
    pub server: String,
    pub channel: String,
    pub message: String,
    pub title: String,
    pub text: String,
}

#[derive(Clone, PartialEq, Eq, uniffi::Record)]
pub struct PushKey {
    pub key: Vec<u8>,
    /// What the server is called here, which a push does not say.
    pub server_name: String,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum PushService {
    Apple,
    Google,
}

#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct PushToken {
    pub service: PushService,
    pub token: String,
    /// The app's bundle id or package name.
    pub app: String,
}

/// One frame of a video.
#[derive(Clone, Debug, PartialEq, uniffi::Record)]
pub struct VideoStill {
    /// A JPEG or a PNG.
    pub image: Vec<u8>,
    /// Of the video as it is shown, in pixels. The frame may be smaller.
    pub width: u32,
    pub height: u32,
    pub duration_ms: Option<i64>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum LogLevel {
    Error,
    Warning,
    Info,
}

/// Hands everything that is logged to the system. The first to ask gets it, as there is one app.
pub(crate) fn log_to(platform: Arc<dyn Platform>) {
    if log::set_boxed_logger(Box::new(SystemLog(platform))).is_ok() {
        log::set_max_level(LevelFilter::Info);
        // An app's own output goes nowhere on most systems, and what a task panics with would be lost.
        let before = panic::take_hook();
        panic::set_hook(Box::new(move |why| {
            before(why);
            log::error!("{why}");
        }));
    }
}

struct SystemLog(Arc<dyn Platform>);

impl Log for SystemLog {
    fn enabled(&self, metadata: &Metadata<'_>) -> bool {
        // Libraries say a lot that only their authors want to know, and this one calls it an error when a message was
        // not for this device, which is so for all that is older than it.
        let target = metadata.target();
        let most = if target.starts_with("raindrop") {
            Level::Info
        } else {
            Level::Warn
        };
        metadata.level() <= most && !target.starts_with("openmls")
    }

    fn log(&self, record: &Record<'_>) {
        if self.enabled(record.metadata()) {
            let level = match record.level() {
                Level::Error => LogLevel::Error,
                Level::Warn => LogLevel::Warning,
                Level::Info | Level::Debug | Level::Trace => LogLevel::Info,
            };
            self.0.log(level, record.args().to_string());
        }
    }

    fn flush(&self) {}
}

/// What runs the app.
#[derive(Clone, Debug, uniffi::Record)]
pub struct Host {
    pub system: System,
    /// The machine's own name, if it has one worth showing.
    pub name: Option<String>,
    /// A folder that the system neither shows to the person nor copies elsewhere.
    pub folder: String,
    /// One for what can be fetched again. The system may empty it.
    pub cache: String,
    /// Whether this system has a place of its own for calls outside an app, which the person may not want them in: Live
    /// Activities, or the status bar.
    #[uniffi(default)]
    pub shows_calls: bool,
    /// For tests: a call opens no microphone and no speaker, and others hear a tone.
    #[uniffi(default)]
    pub is_silent: bool,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Enum)]
#[uniffi(name = "HostSystem")]
pub enum System {
    Ios,
    Android,
    Macos,
    Windows,
    Linux,
}

impl System {
    /// As the person's other devices write it.
    pub(crate) fn id(self) -> &'static str {
        match self {
            Self::Ios => "ios",
            Self::Android => "android",
            Self::Macos => "macos",
            Self::Windows => "windows",
            Self::Linux => "linux",
        }
    }

    /// For a machine without a name.
    pub(crate) fn device(self) -> &'static str {
        match self {
            Self::Ios => "iPhone",
            Self::Android => "Android phone",
            Self::Macos => "Mac",
            Self::Windows => "Windows PC",
            Self::Linux => "Linux PC",
        }
    }
}

/// What is in the TXT record of the person's devices: which version of this it is, and what tells them from others'.
const VERSION: &str = "v";
const TAG: &str = "t";

/// The network, as the core knows it.
pub(crate) struct SystemDiscovery(pub Arc<dyn Platform>);

#[async_trait::async_trait]
impl Discovery for SystemDiscovery {
    async fn start(&self, own: Announcement, heard: Heard) -> Result<(), String> {
        let records = [(VERSION, "1".to_owned()), (TAG, own.tag)];
        let own = NetworkService {
            name: own.name,
            records: records.map(|(name, value)| (name.to_owned(), value)).into(),
            addresses: Vec::new(),
            port: own.port,
        };
        let started = self
            .0
            .start_discovery(SERVICE.into(), own, Arc::new(HeardServices(heard)));
        started.await.map_err(|error| error.to_string())
    }

    async fn stop(&self) {
        self.0.stop_discovery().await;
    }
}

/// The place for a copy of the identity, as the core knows it.
pub(crate) struct SystemCloud(pub Arc<dyn Platform>);

#[async_trait::async_trait]
impl CloudStore for SystemCloud {
    async fn is_encrypted(&self) -> Result<bool, String> {
        self.0.is_cloud_encrypted().await.map_err(|error| error.to_string())
    }

    async fn read(&self) -> Result<Option<Zeroizing<Vec<u8>>>, String> {
        let read = self.0.read_cloud().await;
        read.map(|bytes| bytes.map(Zeroizing::new))
            .map_err(|error| error.to_string())
    }

    async fn write(&self, bytes: Zeroizing<Vec<u8>>) -> Result<(), String> {
        self.0
            .write_cloud(bytes.to_vec())
            .await
            .map_err(|error| error.to_string())
    }

    async fn delete(&self) -> Result<(), String> {
        self.0.delete_cloud().await.map_err(|error| error.to_string())
    }
}

/// Frames of videos, as the core knows them.
pub(crate) struct SystemStills(pub Arc<dyn Platform>);

impl Stills for SystemStills {
    fn take<'a>(&'a self, video: &'a Path) -> BoxFuture<'a, Option<Still>> {
        let path = video.to_string_lossy().into_owned();
        async move {
            let still = self.0.video_still(path).await?;
            Some(Still {
                image: still.image,
                width: Some(still.width),
                height: Some(still.height),
                duration_ms: still.duration_ms,
            })
        }
        .boxed()
    }
}

/// The keystore, as the core knows it.
pub(crate) struct SystemKeystore(pub Arc<dyn Platform>);

fn failed(error: PlatformError) -> KeystoreError {
    KeystoreError::Failed(error.to_string())
}

impl Keystore for SystemKeystore {
    fn read(&self, key: &str) -> Result<Option<String>, KeystoreError> {
        self.0.read_secret(key.into()).map_err(failed)
    }

    fn write(&self, key: &str, value: &str) -> Result<(), KeystoreError> {
        self.0.write_secret(key.into(), value.into()).map_err(failed)
    }

    fn delete(&self, key: &str) -> Result<(), KeystoreError> {
        self.0.delete_secret(key.into()).map_err(failed)
    }
}
