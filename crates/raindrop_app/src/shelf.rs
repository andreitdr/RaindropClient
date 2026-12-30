//! Files that are shown somewhere, in a conversation or with a report: fetched, looked at and saved.

use std::{
    collections::{HashMap, HashSet},
    fmt,
    path::PathBuf,
    sync::Arc,
};

use parking_lot::Mutex;
use raindrop_core::{
    chat::{Attachment, PendingFile},
    files::{FileError, OutgoingFile, Policy, PreviewKind, Received, extension, mime_type, safe_name, show_size},
    members::reports::ReportedFile,
    servers::OpenServer,
};
use tokio::sync::watch;

use crate::{
    app::App,
    page::{Button, Icon},
    platform::SavePlace,
};

/// The most room a picture or a video takes, in the system's own units.
const WIDEST: f32 = 360.;
const TALLEST: f32 = 320.;

#[derive(Clone, Debug, PartialEq, uniffi::Record)]
pub struct FileRow {
    pub id: String,
    pub icon: Icon,
    pub name: String,
    pub look: FileLook,
    pub state: FileState,
    /// Below the name, or in the corner of a video: its size, or why it is not here.
    pub detail: String,
    /// What the person should know before they open it.
    pub warning: Option<String>,
    /// Asks for the picture that [`FileShelf::thumbnail`] has under this name.
    pub thumbnail: Option<String>,
    /// How long a sound or a video is, if its sender said so.
    pub duration_ms: Option<i64>,
    /// Only a card is saved from.
    pub can_save: bool,
}

#[derive(Clone, Copy, Debug, PartialEq, uniffi::Enum)]
pub enum FileLook {
    /// Its name, and a button that saves it.
    Card,
    /// It is being sent.
    Sending,
    Image {
        width: f32,
        height: f32,
    },
    Video {
        width: f32,
        height: f32,
    },
    Sound,
}

#[derive(Clone, Debug, PartialEq, uniffi::Enum)]
pub enum FileState {
    /// Not fetched yet.
    Waiting,
    /// From 0 to 1. `None` before that is known.
    Loading {
        progress: Option<f32>,
    },
    /// To be read from here.
    Ready {
        path: String,
    },
    Failed {
        text: String,
    },
}

/// A picture that fills the window.
#[derive(Clone, Debug, PartialEq, uniffi::Record)]
pub struct Viewer {
    pub name: String,
    pub path: String,
}

/// How things stand with one file here.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct FileNow {
    /// Being fetched, from 0 to 1.
    loading: Option<f32>,
    path: Option<String>,
    problem: Option<String>,
    /// It is a program that pretends to be something else.
    is_blocked: bool,
    has_thumbnail: bool,
}

pub fn icon(name: &str) -> Icon {
    let extension = extension(name);
    match PreviewKind::of(&extension) {
        Some(PreviewKind::Image) => return Icon::Image,
        Some(PreviewKind::Video) => return Icon::Movie,
        Some(PreviewKind::Audio) => return Icon::Sound,
        None => {}
    }
    match extension.as_str() {
        _ if mime_type(name).starts_with("text/") => Icon::Document,
        "pdf" => Icon::Pdf,
        "zip" | "rar" | "7z" | "tar" | "gz" | "xz" => Icon::Archive,
        "doc" | "docx" | "odt" | "rtf" | "md" => Icon::Document,
        "xls" | "xlsx" | "ods" => Icon::Table,
        "ppt" | "pptx" | "odp" => Icon::Slides,
        _ => Icon::File,
    }
}

/// How large a picture with these pixels is drawn: as it is, or smaller, but never too small to press.
fn frame(pixels: Option<(u32, u32)>, otherwise: (f32, f32)) -> (f32, f32) {
    let Some((width, height)) = pixels.filter(|(width, height)| *width > 0 && *height > 0) else {
        return otherwise;
    };
    let (width, height) = (width as f32, height as f32);
    let scale = (WIDEST / width).min(TALLEST / height).min(1.);
    ((width * scale).clamp(80., WIDEST), (height * scale).clamp(60., TALLEST))
}

fn look(kind: PreviewKind, pixels: Option<(u32, u32)>) -> FileLook {
    match kind {
        PreviewKind::Image => {
            let (width, height) = frame(pixels, (320., 200.));
            FileLook::Image { width, height }
        }
        PreviewKind::Video => {
            let (width, height) = frame(pixels, (360., 202.));
            FileLook::Video { width, height }
        }
        PreviewKind::Audio => FileLook::Sound,
    }
}

/// "1:05", with the hours when there are any.
fn clock(ms: i64) -> String {
    let seconds = ms / 1000;
    let (hours, minutes, seconds) = (seconds / 3600, seconds / 60 % 60, seconds % 60);
    match hours {
        0 => format!("{minutes}:{seconds:02}"),
        _ => format!("{hours}:{minutes:02}:{seconds:02}"),
    }
}

/// Whether, and as what, a received file is shown where it is. Whatever its sender told the server something else about
/// is not.
fn preview_of(name: &str, is_misnamed: bool, policy: Option<&Policy>) -> Option<PreviewKind> {
    let extension = extension(name);
    let is_shown = !is_misnamed && policy?.previews(&extension);
    PreviewKind::of(&extension).filter(|_| is_shown)
}

/// A file that others sent, whether or not it is here.
struct Known<'a> {
    id: &'a str,
    name: &'a str,
    size: u64,
    /// `None` when the server does not have it, or nobody has its key.
    received: Option<&'a Received>,
    is_misnamed: bool,
}

impl FileShelf {
    pub(crate) fn message_file(&self, file: &Attachment) -> FileRow {
        self.known_file(&Known {
            id: &file.file.id,
            name: &file.file.name,
            size: file.file.size,
            received: file.received().as_ref(),
            is_misnamed: file.is_misnamed(),
        })
    }

    pub(crate) fn reported_file(&self, file: &ReportedFile) -> FileRow {
        self.known_file(&Known {
            id: file.received.as_ref().map_or("", |received| &received.file.id),
            name: &file.name,
            size: file.size,
            received: file.received.as_ref(),
            is_misnamed: false,
        })
    }

    fn known_file(&self, file: &Known<'_>) -> FileRow {
        let files = self.files.borrow();
        let now = files.get(file.id);
        let descriptor = file.received.map(|received| &received.file);
        let kind = descriptor.and_then(|_| preview_of(file.name, file.is_misnamed, self.policy.borrow().as_ref()));
        let size = show_size(file.size);
        let is_blocked = now.is_some_and(|now| now.is_blocked);
        let state = match now {
            Some(FileNow {
                loading: Some(done), ..
            }) => FileState::Loading {
                progress: Some(*done).filter(|done| *done > 0.),
            },
            Some(FileNow { path: Some(path), .. }) => FileState::Ready { path: path.clone() },
            Some(FileNow {
                problem: Some(text), ..
            }) => FileState::Failed { text: text.clone() },
            _ => FileState::Waiting,
        };
        let duration_ms = descriptor.and_then(|file| file.duration_ms);
        let length = duration_ms.filter(|_| kind == Some(PreviewKind::Video));
        FileRow {
            id: file.id.into(),
            icon: icon(file.name),
            name: file.name.into(),
            look: kind.map_or(FileLook::Card, |kind| {
                look(kind, descriptor.and_then(|file| file.width.zip(file.height)))
            }),
            state,
            detail: match (descriptor, length) {
                (None, _) => "Not available".into(),
                (Some(_), Some(length)) => format!("{} · {size}", clock(length)),
                (Some(_), None) => size,
            },
            warning: if is_blocked {
                Some("Blocked: this is a program disguised as another file.".into())
            } else {
                let warning = "Its type does not match its name — be careful opening it.";
                file.is_misnamed.then(|| warning.into())
            },
            thumbnail: now
                .filter(|now| now.has_thumbnail)
                .and(descriptor.and_then(|file| file.thumbnail.as_ref()))
                .map(|thumbnail| thumbnail.id.clone()),
            duration_ms,
            can_save: kind.is_none() && descriptor.is_some() && !is_blocked,
        }
    }
}

pub fn pending_file(id: String, pending: &PendingFile) -> FileRow {
    let (file, size) = (&pending.file, show_size(pending.file.size));
    let path = file.path.to_string_lossy().into_owned();
    let sent = pending.sent.as_ref();
    // Once it is there, it looks as it will to everybody.
    let kind = sent.and_then(|_| PreviewKind::of(&extension(&file.name)));
    let pixels = sent.and_then(|sent| sent.width.zip(sent.height));
    FileRow {
        id,
        icon: icon(&file.name),
        name: file.name.clone(),
        look: match (sent, kind) {
            (None, _) => FileLook::Sending,
            (Some(_), Some(kind)) => look(kind, pixels),
            (Some(_), None) => FileLook::Card,
        },
        state: match sent {
            Some(_) => FileState::Ready { path },
            None => FileState::Loading {
                progress: pending.progress,
            },
        },
        detail: match (sent, pending.progress) {
            (None, None) => "Encrypting…".into(),
            (None, Some(done)) => format!("{}% of {size}", (done * 100.).round()),
            (Some(_), _) => size,
        },
        warning: None,
        thumbnail: None,
        duration_ms: sent.and_then(|sent| sent.duration_ms),
        can_save: false,
    }
}

/// A file that is asked for.
pub(crate) enum Shown {
    /// The person's own, on its way.
    Sending(OutgoingFile),
    Received(Box<Received>),
}

pub(crate) type Find = Box<dyn Fn(&str) -> Option<Shown> + Send + Sync>;

/// Where files are shown: what is known of each that was asked for.
#[derive(uniffi::Object)]
pub struct FileShelf {
    app: Arc<App>,
    open: Arc<OpenServer>,
    find: Find,
    policy: watch::Sender<Option<Policy>>,
    files: watch::Sender<HashMap<String, FileNow>>,
    thumbnails: Mutex<HashMap<String, Arc<[u8]>>>,
    /// Those that were fetched by themselves.
    asked_for: Mutex<HashSet<String>>,
}

impl PartialEq for FileShelf {
    fn eq(&self, other: &Self) -> bool {
        std::ptr::eq(self, other)
    }
}

impl fmt::Debug for FileShelf {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str("FileShelf")
    }
}

#[uniffi::export]
impl FileShelf {
    /// Fetches a file, if it is not here yet.
    pub fn load(self: Arc<Self>, id: &str) {
        if let Some(Shown::Received(received)) = (self.find)(id) {
            let shelf = self.clone();
            self.app.runtime().spawn(async move { shelf.fetch(&received).await });
        }
    }

    /// Shows a picture as large as the window.
    pub fn show(self: Arc<Self>, id: &str) {
        let Some(file) = (self.find)(id) else {
            return;
        };
        let shelf = self.clone();
        self.app.runtime().spawn(async move {
            let shown = match file {
                Shown::Sending(file) => Some((file.name, file.path)),
                Shown::Received(received) => {
                    let path = shelf.fetch(&received).await;
                    path.map(|path| (received.file.name, path))
                }
            };
            if let Some((name, path)) = shown {
                let path = path.to_string_lossy().into_owned();
                shelf.app.look_at(Some(Viewer { name, path }));
            }
        });
    }

    /// Lets the person keep a copy.
    pub fn save(self: Arc<Self>, id: &str) {
        if let Some(Shown::Received(received)) = (self.find)(id) {
            let shelf = self.clone();
            self.app.runtime().spawn(async move { shelf.keep(*received).await });
        }
    }

    /// The small picture of a file, a JPEG.
    pub fn thumbnail(&self, id: &str) -> Option<Vec<u8>> {
        self.thumbnails.lock().get(id).map(|jpeg| jpeg.to_vec())
    }
}

impl FileShelf {
    pub(crate) fn new(app: Arc<App>, open: Arc<OpenServer>, find: Find) -> Arc<Self> {
        Arc::new(Self {
            app,
            open,
            find,
            policy: watch::Sender::default(),
            files: watch::Sender::default(),
            thumbnails: Mutex::default(),
            asked_for: Mutex::default(),
        })
    }

    /// Until this is done, no file is shown as what it is.
    pub(crate) async fn read_policy(&self) {
        match self.open.files().policy().await {
            Ok(policy) => drop(self.policy.send_replace(policy)),
            Err(error) => log::warn!("files: could not read which ones the server takes: {error}"),
        }
    }

    /// What the server says of files.
    pub(crate) fn policy(&self) -> watch::Receiver<Option<Policy>> {
        self.policy.subscribe()
    }

    /// Tells when a file is to be drawn again.
    pub(crate) fn watch(&self) -> watch::Receiver<HashMap<String, FileNow>> {
        self.files.subscribe()
    }

    fn change(&self, id: &str, change: impl FnOnce(&mut FileNow)) {
        self.files.send_if_modified(|files| {
            let file = files.entry(id.to_owned()).or_default();
            let before = file.clone();
            change(file);
            *file != before
        });
    }

    /// What comes by itself once files are drawn: their small pictures, and the images that are small enough.
    pub(crate) fn bring<'a>(self: &Arc<Self>, files: impl IntoIterator<Item = (Received, bool)> + 'a) {
        let policy = self.policy.borrow().clone();
        for (received, is_misnamed) in files {
            let Some(kind) = preview_of(&received.file.name, is_misnamed, policy.as_ref()) else {
                continue;
            };
            if !self.asked_for.lock().insert(received.file.id.clone()) {
                continue;
            }
            let loads = policy
                .as_ref()
                .is_some_and(|policy| policy.loads_by_itself(received.file.size));
            let shelf = self.clone();
            self.app.runtime().spawn(async move {
                let thumbnail = shelf.fetch_thumbnail(&received);
                if kind == PreviewKind::Image && loads {
                    tokio::join!(thumbnail, shelf.fetch(&received));
                } else {
                    thumbnail.await;
                }
            });
        }
    }

    async fn fetch_thumbnail(&self, received: &Received) {
        let Some(thumbnail) = &received.file.thumbnail else {
            return;
        };
        match self.open.files().thumbnail(thumbnail, received.report.as_deref()).await {
            Ok(jpeg) => {
                self.thumbnails.lock().insert(thumbnail.id.clone(), jpeg);
                self.change(&received.file.id, |file| file.has_thumbnail = true);
            }
            Err(error) => log::warn!("files: no small picture: {error}"),
        }
    }

    async fn fetch(&self, received: &Received) -> Option<PathBuf> {
        self.open_file(received, false).await.ok()
    }

    async fn open_file(&self, received: &Received, even_if_not_as_named: bool) -> Result<PathBuf, FileError> {
        let id = &received.file.id;
        self.change(id, |file| {
            file.problem = None;
            // One that is here already is not fetched again.
            file.loading = file.path.is_none().then_some(0.);
        });
        let progress = |done: f32| {
            self.change(id, |file| {
                // Drawn again for each percent, and not for each frame.
                if file.loading.is_some_and(|before| done - before >= 0.01) {
                    file.loading = Some(done);
                }
            });
        };
        let opened = self.open.files().open(received, even_if_not_as_named, &progress).await;
        self.change(id, |file| {
            file.loading = None;
            match &opened {
                Ok(path) => file.path = Some(path.to_string_lossy().into_owned()),
                Err(error) => {
                    file.problem = Some(error.explain());
                    file.is_blocked = matches!(error, FileError::NotAsNamed(content) if content.is_disguised_program());
                }
            }
        });
        opened
    }

    async fn keep(&self, received: Received) {
        let platform = self.app.platform();
        let name = safe_name(&received.file.name);
        let place = platform.choose_place(name.clone()).await;
        if matches!(place, SavePlace::Nowhere) {
            return;
        }
        let path = match self.open_file(&received, false).await {
            Err(FileError::NotAsNamed(content)) if !content.is_disguised_program() => {
                let text = format!(
                    "{} Opening it could harm your device. Save it only if you trust the person who sent it.",
                    content.problem().unwrap_or_default()
                );
                let yes = Button::danger("save", "Save anyway");
                if !self.app.confirm("This file is not what it says", &text, yes).await {
                    return;
                }
                self.open_file(&received, true).await
            }
            opened => opened,
        };
        let path = match path {
            Ok(path) => path,
            Err(error) => return self.app.say(error.explain()),
        };
        let saved = match place {
            SavePlace::Path { path: to } => self
                .app
                .blocking(move |_| std::fs::copy(path, to))
                .await
                .map(|_| true)
                .map_err(|error| error.to_string()),
            SavePlace::Later | SavePlace::Nowhere => {
                let path = path.to_string_lossy().into_owned();
                let saving = platform.export_file(path, name.clone(), received.file.mime_type.clone());
                saving.await.map_err(|error| error.to_string())
            }
        };
        match saved {
            Ok(true) => self.app.say(format!("Saved {name}.")),
            Ok(false) => {}
            Err(error) => {
                log::warn!("files: a file was not saved: {error}");
                self.app.say(format!("Could not save {name}."));
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_picture_fits_its_place() {
        let fallback = (320., 200.);
        assert_eq!(frame(None, fallback), fallback);
        assert_eq!(frame(Some((0, 10)), fallback), fallback);
        assert_eq!(frame(Some((200, 100)), fallback), (200., 100.));
        assert_eq!(frame(Some((3600, 1800)), fallback), (360., 180.));
        assert_eq!(frame(Some((1000, 4000)), fallback), (80., 320.));
        assert_eq!(frame(Some((10, 10)), fallback), (80., 60.));
    }

    #[test]
    fn a_length_is_shown_as_on_a_clock() {
        assert_eq!([0, 65_000, 3_725_999].map(clock), ["0:00", "1:05", "1:02:05"]);
    }

    #[test]
    fn a_file_is_known_by_its_name() {
        for (name, shown) in [
            ("a.PNG", Icon::Image),
            ("a.mov", Icon::Movie),
            ("a.flac", Icon::Sound),
            ("a.txt", Icon::Document),
            ("a.pdf", Icon::Pdf),
            ("a.tar.gz", Icon::Archive),
            ("a.docx", Icon::Document),
            ("a.xlsx", Icon::Table),
            ("a.pptx", Icon::Slides),
            ("a", Icon::File),
        ] {
            assert_eq!(icon(name), shown, "{name}");
        }
    }
}
