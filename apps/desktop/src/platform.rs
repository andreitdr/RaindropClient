//! What the core asks of the system, on Windows and Linux.

use std::{
    env, io,
    path::{Path, PathBuf},
    sync::Arc,
};

use image::{DynamicImage, RgbaImage, codecs::jpeg::JpegEncoder};
use parking_lot::Mutex;
use raindrop_app::{
    HeardServices, Host, LanDiscovery, LogLevel, NetworkService, Notification, PickedFile, Platform, PlatformError,
    PushKey, PushToken, SavePlace, System as Kind, VideoStill,
};
use raw_window_handle::{HasWindowHandle, RawWindowHandle};
use slint::{ComponentHandle, Weak};

use crate::{MainWindow, secrets::Secrets};

/// What runs the app, and where it keeps its data.
pub fn host() -> io::Result<Host> {
    let from = |name: &str| env::var_os(name).filter(|value| !value.is_empty()).map(PathBuf::from);
    let (system, folder, cache, name) = if cfg!(windows) {
        let folder = from("LOCALAPPDATA").map(|data| data.join("Raindrop"));
        let cache = folder.as_ref().map(|folder| folder.join("Cache"));
        (Kind::Windows, folder, cache, env::var("COMPUTERNAME").ok())
    } else if cfg!(target_os = "linux") {
        let data = from("XDG_DATA_HOME").or_else(|| Some(from("HOME")?.join(".local/share")));
        let cache = from("XDG_CACHE_HOME").or_else(|| Some(from("HOME")?.join(".cache")));
        let own = |folder: Option<PathBuf>| folder.map(|folder| folder.join("raindrop"));
        let name = std::fs::read_to_string("/proc/sys/kernel/hostname").ok();
        (Kind::Linux, own(data), own(cache), name)
    } else {
        // Only to try the app: its key goes with the program, so what is kept is of no use afterwards.
        let folder = env::temp_dir().join(format!("raindrop-{}", std::process::id()));
        let cache = folder.join("cache");
        (Kind::Linux, Some(folder), Some(cache), None)
    };
    let made = |folder: Option<PathBuf>| {
        let folder = folder.ok_or_else(|| io::Error::other("this account has no folder for the data of programs"))?;
        std::fs::create_dir_all(&folder)?;
        let text = folder.into_os_string().into_string();
        text.map_err(|folder| io::Error::other(format!("{} is not text", folder.display())))
    };
    Ok(Host {
        system,
        name: name.map(|name| name.trim().to_owned()).filter(|name| !name.is_empty()),
        folder: made(folder)?,
        cache: made(cache)?,
        shows_calls: false,
        is_silent: false,
    })
}

/// `None` when there is no network to look on.
type Looking = Option<Arc<LanDiscovery>>;

/// What the tests stand something else in for.
#[async_trait::async_trait]
pub trait System: Send + Sync {
    /// `None` when there is none yet, which is not the same as one that the system does not hand over.
    fn read_key(&self) -> Result<Option<Vec<u8>>, String>;
    fn write_key(&self, key: &[u8]) -> Result<(), String>;
    fn can_check_owner(&self) -> bool;
    /// Waits for the person's answer, over the window with this handle.
    fn is_owner(&self, window: isize, reason: &str) -> bool;
    /// Lets the person choose files, over the window.
    async fn pick_files(&self, window: &Weak<MainWindow>) -> Vec<PickedFile>;
    /// The same for one picture.
    async fn pick_picture(&self, window: &Weak<MainWindow>) -> Option<String>;
    fn show_notification(&self, notification: &Notification);
    fn clear_notifications(&self, server: &str, channel: Option<&str>);
    /// Asks where a file with this name goes.
    async fn choose_place(&self, window: &Weak<MainWindow>, name: String) -> Option<String>;
    /// Goes on until what it returns is dropped.
    fn discover(&self, kind: &str, own: NetworkService, heard: Arc<HeardServices>) -> Result<Looking, PlatformError>;
}

/// The system's own dialog for files, over the window.
async fn file_dialog(window: &Weak<MainWindow>) -> Option<rfd::AsyncFileDialog> {
    let (tell, told) = tokio::sync::oneshot::channel();
    let asked = window.upgrade_in_event_loop(|ui| {
        let _ = tell.send(rfd::AsyncFileDialog::new().set_parent(&ui.window().window_handle()));
    });
    asked.ok()?;
    told.await.ok()
}

/// The computer this runs on.
pub struct ThisSystem;

#[async_trait::async_trait]
impl System for ThisSystem {
    fn read_key(&self) -> Result<Option<Vec<u8>>, String> {
        raindrop_system::read_key()
    }

    fn write_key(&self, key: &[u8]) -> Result<(), String> {
        raindrop_system::write_key(key)
    }

    fn can_check_owner(&self) -> bool {
        raindrop_system::can_check_owner()
    }

    fn is_owner(&self, window: isize, reason: &str) -> bool {
        raindrop_system::is_owner(window, reason)
    }

    async fn pick_files(&self, window: &Weak<MainWindow>) -> Vec<PickedFile> {
        let Some(dialog) = file_dialog(window).await else {
            return Vec::new();
        };
        let picked = dialog.pick_files().await.unwrap_or_default();
        let file = |file: rfd::FileHandle| {
            Some(PickedFile {
                name: file.file_name(),
                path: file.path().to_str()?.to_owned(),
            })
        };
        picked.into_iter().filter_map(file).collect()
    }

    async fn pick_picture(&self, window: &Weak<MainWindow>) -> Option<String> {
        let kinds = ["png", "jpg", "jpeg", "gif", "webp", "bmp"];
        let dialog = file_dialog(window).await?.add_filter("Pictures", &kinds);
        Some(dialog.pick_file().await?.path().to_str()?.to_owned())
    }

    fn show_notification(&self, notification: &Notification) {
        let Notification {
            server,
            channel,
            message,
            title,
            text,
        } = notification;
        raindrop_system::notify(server, channel, message, title, text);
    }

    fn clear_notifications(&self, server: &str, channel: Option<&str>) {
        raindrop_system::clear_notifications(server, channel);
    }

    async fn choose_place(&self, window: &Weak<MainWindow>, name: String) -> Option<String> {
        let dialog = file_dialog(window).await?.set_file_name(name);
        let place = dialog.save_file().await?;
        Some(place.path().to_str()?.to_owned())
    }

    fn discover(&self, kind: &str, own: NetworkService, heard: Arc<HeardServices>) -> Result<Looking, PlatformError> {
        LanDiscovery::start(kind, own, heard).map(Some)
    }
}

/// Has a keyring, and no check of its owner.
#[cfg(test)]
#[derive(Default)]
pub struct FakeSystem(Mutex<Option<Vec<u8>>>);

#[cfg(test)]
#[async_trait::async_trait]
impl System for FakeSystem {
    fn read_key(&self) -> Result<Option<Vec<u8>>, String> {
        Ok(self.0.lock().clone())
    }

    fn write_key(&self, key: &[u8]) -> Result<(), String> {
        *self.0.lock() = Some(key.to_vec());
        Ok(())
    }

    fn can_check_owner(&self) -> bool {
        false
    }

    fn is_owner(&self, _: isize, _: &str) -> bool {
        false
    }

    async fn pick_files(&self, _: &Weak<MainWindow>) -> Vec<PickedFile> {
        Vec::new()
    }

    async fn pick_picture(&self, _: &Weak<MainWindow>) -> Option<String> {
        None
    }

    fn show_notification(&self, _: &Notification) {}

    fn clear_notifications(&self, _: &str, _: Option<&str>) {}

    async fn choose_place(&self, _: &Weak<MainWindow>, _: String) -> Option<String> {
        None
    }

    fn discover(&self, _: &str, _: NetworkService, _: Arc<HeardServices>) -> Result<Looking, PlatformError> {
        Ok(None)
    }
}

pub struct Desktop {
    ui: Weak<MainWindow>,
    system: Arc<dyn System>,
    secrets: Secrets,
    discovery: Mutex<Looking>,
}

impl Desktop {
    pub fn new(ui: Weak<MainWindow>, host: &Host, system: Arc<dyn System>) -> Self {
        let secrets = Secrets::new(PathBuf::from(&host.folder).join("secrets"), system.clone());
        Self {
            ui,
            system,
            secrets,
            discovery: Mutex::default(),
        }
    }

    /// The window's handle, which Windows shows its prompts over.
    async fn handle(&self) -> Option<isize> {
        let (tell, told) = tokio::sync::oneshot::channel();
        let asked = self.ui.upgrade_in_event_loop(|ui| {
            let window = ui.window().window_handle();
            let handle = window.window_handle().ok().map(|handle| handle.as_raw());
            let _ = tell.send(match handle {
                Some(RawWindowHandle::Win32(handle)) => Some(handle.hwnd.get()),
                _ => None,
            });
        });
        asked.ok()?;
        told.await.ok()?
    }
}

fn failed(reason: impl ToString) -> PlatformError {
    let reason = reason.to_string();
    PlatformError::Failed { reason }
}

#[async_trait::async_trait]
impl Platform for Desktop {
    fn read_secret(&self, key: String) -> Result<Option<String>, PlatformError> {
        self.secrets.read(&key).map_err(failed)
    }

    fn write_secret(&self, key: String, value: String) -> Result<(), PlatformError> {
        self.secrets.write(&key, Some(value)).map_err(failed)
    }

    fn delete_secret(&self, key: String) -> Result<(), PlatformError> {
        self.secrets.write(&key, None).map_err(failed)
    }

    fn can_check_owner(&self) -> bool {
        self.system.can_check_owner()
    }

    async fn is_owner(&self, reason: String) -> bool {
        let Some(window) = self.handle().await else {
            return false;
        };
        let system = self.system.clone();
        let asked = tokio::task::spawn_blocking(move || system.is_owner(window, &reason));
        asked.await.unwrap_or_default()
    }

    async fn allow_reaching(&self, _: String) -> bool {
        false
    }

    fn copy(&self, text: String) {
        let _ = self.ui.upgrade_in_event_loop(move |ui| ui.invoke_copy(text.into()));
    }

    async fn pick_files(&self, _: String) -> Vec<PickedFile> {
        self.system.pick_files(&self.ui).await
    }

    async fn pick_picture(&self, _: String) -> Option<String> {
        self.system.pick_picture(&self.ui).await
    }

    /// Neither system asks.
    async fn allow_notifications(&self) -> bool {
        true
    }

    fn show_notification(&self, notification: Notification) {
        self.system.show_notification(&notification);
    }

    fn clear_notifications(&self, server: String, channel: Option<String>) {
        self.system.clear_notifications(&server, channel.as_deref());
    }

    /// Only phones are pushed to.
    async fn push_token(&self) -> Option<PushToken> {
        None
    }

    fn keep_push_key(&self, _: String, _: Option<PushKey>) {}

    async fn choose_place(&self, name: String) -> SavePlace {
        match self.system.choose_place(&self.ui, name).await {
            Some(path) => SavePlace::Path { path },
            None => SavePlace::Nowhere,
        }
    }

    /// Only phones are asked for this.
    async fn export_file(&self, _: String, _: String, _: String) -> Result<bool, PlatformError> {
        Ok(false)
    }

    async fn video_still(&self, path: String) -> Option<VideoStill> {
        // Larger than the thumbnail that is made of it, so that there is something to make it from.
        const EDGE: u32 = 640;
        let take = move || {
            let still = raindrop_system::video_still(Path::new(&path), EDGE)?;
            let frame = RgbaImage::from_raw(still.frame.width, still.frame.height, still.frame.pixels)?;
            let mut image = Vec::new();
            let encoder = JpegEncoder::new_with_quality(&mut image, 90);
            DynamicImage::from(frame).into_rgb8().write_with_encoder(encoder).ok()?;
            Some(VideoStill {
                image,
                width: still.size.0,
                height: still.size.1,
                duration_ms: still.length.as_millis().try_into().ok(),
            })
        };
        tokio::task::spawn_blocking(take).await.ok()?
    }

    /// There is no such place on these systems, so nobody asks.
    async fn is_cloud_encrypted(&self) -> Result<bool, PlatformError> {
        Ok(false)
    }

    async fn read_cloud(&self) -> Result<Option<Vec<u8>>, PlatformError> {
        Ok(None)
    }

    async fn write_cloud(&self, _: Vec<u8>) -> Result<(), PlatformError> {
        Err(failed("there is no place for it"))
    }

    async fn delete_cloud(&self) -> Result<(), PlatformError> {
        Ok(())
    }

    async fn start_discovery(
        &self,
        kind: String,
        own: NetworkService,
        heard: Arc<HeardServices>,
    ) -> Result<(), PlatformError> {
        let system = self.system.clone();
        let started = tokio::task::spawn_blocking(move || system.discover(&kind, own, heard)).await;
        *self.discovery.lock() = started.map_err(failed)??;
        Ok(())
    }

    async fn stop_discovery(&self) {
        *self.discovery.lock() = None;
    }

    fn log(&self, level: LogLevel, line: String) {
        let level = match level {
            LogLevel::Error => "error: ",
            LogLevel::Warning => "warning: ",
            LogLevel::Info => "",
        };
        eprintln!("{level}{line}");
    }
}
