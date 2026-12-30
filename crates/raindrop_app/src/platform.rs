//! What only the system can do, which each UI implements in its own language.

use std::{path::Path, sync::Arc};

use futures_util::future::{BoxFuture, FutureExt};
use log::{Level, LevelFilter, Log, Metadata, Record};
use raindrop_core::{
    files::{Still, Stills},
    storage::{Keystore, KeystoreError},
};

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

    /// One line for the system's log. Never anything the person wrote, nor a secret.
    fn log(&self, level: LogLevel, line: String);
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
    }
}

struct SystemLog(Arc<dyn Platform>);

impl Log for SystemLog {
    fn enabled(&self, metadata: &Metadata<'_>) -> bool {
        // Libraries say a lot that only their authors want to know.
        let own = metadata.target().starts_with("raindrop");
        metadata.level() <= if own { Level::Info } else { Level::Warn }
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
