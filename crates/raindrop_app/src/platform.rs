//! What only the system can do, which each UI implements in its own language.

use raindrop_core::storage::{Keystore, KeystoreError};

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

    fn copy(&self, text: String);
}

/// What runs the app.
#[derive(Clone, Debug, uniffi::Record)]
pub struct Host {
    pub system: System,
    /// The machine's own name, if it has one worth showing.
    pub name: Option<String>,
    /// A folder that the system neither shows to the person nor copies elsewhere.
    pub folder: String,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Enum)]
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

/// The keystore, as the core knows it.
pub(crate) struct SystemKeystore(pub std::sync::Arc<dyn Platform>);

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
