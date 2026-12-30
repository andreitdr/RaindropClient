//! The files in a conversation: fetched, shown and saved.

use std::{path::PathBuf, sync::Arc};

use raindrop_core::{
    chat::{Attachment, PendingFile},
    files::{FileError, Policy, PreviewKind, Received, extension, mime_type, safe_name, show_size},
};

use super::ChatView;
use crate::{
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
    /// Asks for the picture that [`ChatView::thumbnail`] has under this name.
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

/// Whether, and as what, a received file is shown in the conversation. Whatever its sender told the server something
/// else about is not.
fn preview_of(file: &Attachment, policy: Option<&Policy>) -> Option<PreviewKind> {
    let extension = file.extension();
    let is_shown = file.stored.is_some() && !file.is_misnamed() && policy?.previews(&extension);
    PreviewKind::of(&extension).filter(|_| is_shown)
}

pub fn message_file(file: &Attachment, policy: Option<&Policy>, now: Option<&FileNow>) -> FileRow {
    let kind = preview_of(file, policy);
    let is_here = file.stored.is_some();
    let descriptor = &file.file;
    let size = show_size(descriptor.size);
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
    let length = descriptor.duration_ms.filter(|_| kind == Some(PreviewKind::Video));
    FileRow {
        id: descriptor.id.clone(),
        icon: icon(&descriptor.name),
        name: descriptor.name.clone(),
        look: kind.map_or(FileLook::Card, |kind| {
            look(kind, descriptor.width.zip(descriptor.height))
        }),
        state,
        detail: match (is_here, length) {
            (false, _) => "Not available".into(),
            (true, Some(length)) => format!("{} · {size}", clock(length)),
            (true, None) => size,
        },
        warning: if is_blocked {
            Some("Blocked: this is a program disguised as another file.".into())
        } else {
            let warning = "Its type does not match its name — be careful opening it.";
            file.is_misnamed().then(|| warning.into())
        },
        thumbnail: now
            .filter(|now| now.has_thumbnail)
            .and(descriptor.thumbnail.as_ref())
            .map(|thumbnail| thumbnail.id.clone()),
        duration_ms: descriptor.duration_ms,
        can_save: kind.is_none() && is_here && !is_blocked,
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

#[uniffi::export]
impl ChatView {
    /// Fetches a file that is shown in the conversation, if it is not here yet.
    pub fn load_file(self: Arc<Self>, id: String) {
        if let Some(received) = self.received(&id) {
            let view = self.clone();
            self.app.runtime().spawn(async move { view.load(&received).await });
        }
    }

    /// Shows a picture as large as the window.
    pub fn show_file(self: Arc<Self>, id: String) {
        let sent = self.sending(&id);
        let received = self.received(&id);
        let view = self.clone();
        self.app.runtime().spawn(async move {
            let shown = match (sent, received) {
                (Some(sent), _) => Some((sent.name, sent.path)),
                (None, Some(received)) => {
                    let name = received.file.name.clone();
                    view.load(&received).await.map(|path| (name, path))
                }
                (None, None) => None,
            };
            if let Some((name, path)) = shown {
                let path = path.to_string_lossy().into_owned();
                view.viewer.send_replace(Some(Viewer { name, path }));
            }
        });
    }

    pub fn close_viewer(&self) {
        self.viewer.send_replace(None);
    }

    /// Lets the person keep a copy.
    pub fn save_file(self: Arc<Self>, id: String) {
        if let Some(received) = self.received(&id) {
            let view = self.clone();
            self.app.runtime().spawn(async move { view.save(received).await });
        }
    }

    /// The small picture of a file, a JPEG.
    pub fn thumbnail(&self, id: &str) -> Option<Vec<u8>> {
        self.thumbnails.lock().get(id).map(|jpeg| jpeg.to_vec())
    }
}

impl ChatView {
    /// A file of a message here, if the server has it.
    fn received(&self, id: &str) -> Option<Received> {
        let timeline = self.timeline()?;
        let mut files = timeline.messages.iter().flat_map(|message| &message.attachments);
        files.find(|file| file.file.id == id)?.received()
    }

    fn sending(&self, id: &str) -> Option<raindrop_core::files::OutgoingFile> {
        let (message, at) = id.rsplit_once(' ')?;
        let timeline = self.timeline()?;
        let pending = timeline.pending.iter().find(|pending| pending.id == message)?;
        Some(pending.files.get(at.parse::<usize>().ok()?)?.file.clone())
    }

    fn change_file(&self, id: &str, change: impl FnOnce(&mut FileNow)) {
        self.files.send_if_modified(|files| {
            let file = files.entry(id.to_owned()).or_default();
            let before = file.clone();
            change(file);
            *file != before
        });
    }

    /// What a message brings along by itself once it is drawn: the small pictures of its files, and the images that are
    /// small enough.
    pub(super) fn bring_files(self: &Arc<Self>, message: &str) {
        let Some(message) = self.timeline().and_then(|timeline| timeline.get(message).cloned()) else {
            return;
        };
        let policy = self.policy.borrow().clone();
        for file in &message.attachments {
            let Some(kind) = preview_of(file, policy.as_ref()) else {
                continue;
            };
            let is_first = self.asked_for.lock().insert(file.file.id.clone());
            let Some(received) = file.received().filter(|_| is_first) else {
                continue;
            };
            let loads = policy
                .as_ref()
                .is_some_and(|policy| policy.loads_by_itself(file.file.size));
            let view = self.clone();
            self.app.runtime().spawn(async move {
                let thumbnail = view.load_thumbnail(&received);
                if kind == PreviewKind::Image && loads {
                    tokio::join!(thumbnail, view.load(&received));
                } else {
                    thumbnail.await;
                }
            });
        }
    }

    async fn load_thumbnail(&self, received: &Received) {
        let Some(thumbnail) = &received.file.thumbnail else {
            return;
        };
        match self.open.files().thumbnail(thumbnail, None).await {
            Ok(jpeg) => {
                self.thumbnails.lock().insert(thumbnail.id.clone(), jpeg);
                self.change_file(&received.file.id, |file| file.has_thumbnail = true);
            }
            Err(error) => log::warn!("chat: no small picture of a file: {error}"),
        }
    }

    async fn load(&self, received: &Received) -> Option<PathBuf> {
        self.open_file(received, false).await.ok()
    }

    async fn open_file(&self, received: &Received, even_if_not_as_named: bool) -> Result<PathBuf, FileError> {
        let id = &received.file.id;
        self.change_file(id, |file| {
            file.problem = None;
            // One that is here already is not fetched again.
            file.loading = file.path.is_none().then_some(0.);
        });
        let progress = |done: f32| {
            self.change_file(id, |file| {
                // Drawn again for each percent, and not for each frame.
                if file.loading.is_some_and(|before| done - before >= 0.01) {
                    file.loading = Some(done);
                }
            });
        };
        let opened = self.open.files().open(received, even_if_not_as_named, &progress).await;
        self.change_file(id, |file| {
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

    async fn save(&self, received: Received) {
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
                log::warn!("chat: a file was not saved: {error}");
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
