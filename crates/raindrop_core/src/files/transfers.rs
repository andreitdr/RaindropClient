//! Sending files to a server and getting them back.

use std::{
    collections::HashMap,
    fs, io,
    io::{Read, Seek, SeekFrom, Write},
    path::{Path, PathBuf},
    sync::Arc,
    time::Duration,
};

use parking_lot::Mutex;
use raindrop_crypto::{
    CryptoError,
    attachment::{self, SealedFile},
};
use raindrop_proto::v1::{
    AttachmentKind, CancelUploadRequest, CompleteUploadRequest, CreateUploadRequest, DownloadRequest,
    GetAttachmentPolicyRequest, GetUploadStatusRequest, UploadHeader, UploadRequest, UploadStatus,
    attachment_service_client::AttachmentServiceClient, download_response, upload_request,
};
use tokio::{
    sync::{OnceCell, mpsc},
    time::sleep,
};
use tokio_stream::wrappers::ReceiverStream;

use super::{
    Content, FileCache, Policy, Stills, extension, mime_type,
    policy::frame_size,
    preview::{Preview, preview},
};
use crate::{
    error::{ApiError, ApiResult},
    messages::payload::{FileDescriptor, Thumbnail},
    net::Api,
    storage::blocking,
};

/// How often in a row an upload may break off before it is given up.
const TRIES: u32 = 3;
const LONGEST_WAIT: Duration = Duration::from_secs(30);
/// Frames read ahead of what the network takes.
const FRAMES_AHEAD: usize = 4;
/// How much of an upload's progress sending the file itself is. A picture of it may follow.
const FILE_SHARE: f32 = 0.95;

#[derive(Debug, thiserror::Error)]
pub enum FileError {
    /// Not taken, or not there, in words for the person.
    #[error("{0}")]
    Refused(String),
    /// It is something else than its name says.
    #[error("{}", .0.problem().unwrap_or_default())]
    NotAsNamed(Content),
    #[error(transparent)]
    Api(#[from] ApiError),
    #[error(transparent)]
    Crypto(#[from] CryptoError),
    #[error(transparent)]
    Disk(#[from] io::Error),
}

impl FileError {
    /// Why a file did not open, in words for the person.
    pub fn explain(&self) -> String {
        match self {
            Self::NotAsNamed(content) if content.is_disguised_program() => format!(
                "{self} It was blocked: a program disguised as another kind of file is a common way to spread malware."
            ),
            Self::NotAsNamed(_) => format!("{self} It was not opened."),
            Self::Api(error) if error.is("attachment_not_found") => "This file is no longer on the server.".into(),
            Self::Refused(_) | Self::Api(_) => self.to_string(),
            Self::Crypto(_) => "This file is not the one the message sent, so it was not opened.".into(),
            Self::Disk(_) => "Could not open this file.".into(),
        }
    }
}

type Result<T> = std::result::Result<T, FileError>;

/// A file the person wants to send.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct OutgoingFile {
    pub path: PathBuf,
    /// What it is called for whoever receives it.
    pub name: String,
    pub size: u64,
}

/// A file that a message brought.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Received {
    pub file: FileDescriptor,
    /// Its size on the server, encrypted.
    pub ciphertext_size: u64,
    /// Set for a file that was reported, which the server gives only to those who judge the report.
    pub report: Option<String>,
}

/// Tells how much is done, from 0 to 1.
pub type Progress<'a> = &'a (dyn Fn(f32) + Send + Sync);

/// One server's files.
pub struct Files {
    api: Api,
    server: String,
    cache: FileCache,
    stills: Arc<dyn Stills>,
    is_offered: bool,
    policy: OnceCell<Option<Policy>>,
    opened: Memo<(PathBuf, Content)>,
    thumbnails: Memo<Arc<[u8]>>,
}

type Memo<T> = Mutex<HashMap<String, Arc<OnceCell<T>>>>;

fn remembered<T>(memo: &Memo<T>, key: String) -> Arc<OnceCell<T>> {
    memo.lock().entry(key).or_default().clone()
}

impl Files {
    pub(crate) fn new(api: Api, server: &str, cache: FileCache, stills: Arc<dyn Stills>, is_offered: bool) -> Self {
        Self {
            api,
            server: server.to_owned(),
            cache,
            stills,
            is_offered,
            policy: OnceCell::new(),
            opened: Memo::default(),
            thumbnails: Memo::default(),
        }
    }

    /// Which files the server takes. `None` when it takes none.
    pub async fn policy(&self) -> ApiResult<Option<Policy>> {
        if !self.is_offered {
            return Ok(None);
        }
        let read = async || {
            let answer = self.api.get_attachment_policy(GetAttachmentPolicyRequest {}).await?;
            Ok(Policy::new(answer.policy.unwrap_or_default()))
        };
        self.policy.get_or_try_init(read).await.cloned()
    }

    /// Whether a file on this device can go in a message, before it does. Says why not in words for the person. `None`
    /// for what is no file, or is gone.
    pub async fn check(&self, name: &str, path: &Path) -> Option<Result<OutgoingFile>> {
        let there = path.to_owned();
        let found = blocking(move || fs::metadata(there)).await.ok()?;
        let file = OutgoingFile {
            path: path.to_owned(),
            name: name.to_owned(),
            size: found.is_file().then_some(found.len())?,
        };
        Some(self.check_file(&file).await.map(|_| file))
    }

    async fn check_file(&self, file: &OutgoingFile) -> Result<(Policy, Content)> {
        let policy = self.policy().await?;
        let policy = policy.ok_or_else(|| FileError::Refused("This server does not accept files.".into()))?;
        if let Some(refusal) = policy.refusal(&file.name, file.size) {
            return Err(FileError::Refused(refusal));
        }
        let content = content_of(&extension(&file.name), &file.path).await?;
        match content.problem() {
            Some(problem) => Err(FileError::Refused(format!("{}: {problem}", file.name))),
            None => Ok((policy, content)),
        }
    }

    /// Encrypts a file and gives it to the server, for a message in `channel` that is sent afterwards.
    pub async fn send(&self, channel: &str, file: &OutgoingFile, progress: Progress<'_>) -> Result<FileDescriptor> {
        let (policy, content) = self.check_file(file).await?;
        let extension = extension(&file.name);
        let (cache, plain) = (self.cache.clone(), file.path.clone());
        // Erased by the drop, however this ends.
        let (sealed, encrypted) = blocking(move || {
            let encrypted = Temporary(cache.new_sending()?);
            Ok::<_, FileError>((attachment::encrypt_file(&plain, &encrypted.0)?, encrypted))
        })
        .await?;
        let of_file = |sent: f32| progress(sent * FILE_SHARE);
        let id = self
            .upload(
                channel,
                &encrypted.0,
                &sealed,
                &extension,
                AttachmentKind::File,
                &of_file,
            )
            .await?;
        drop(encrypted);

        let preview = preview(&file.path, &*self.stills).await;
        let thumbnail = match &preview {
            Some(preview) if policy.takes_thumbnail(preview.jpeg.len()) => self.send_thumbnail(channel, preview).await,
            _ => None,
        };
        progress(1.0);
        // It is here already.
        let opened = OnceCell::new_with(Some((file.path.clone(), content)));
        self.opened.lock().insert(memo_key(None, &id), Arc::new(opened));
        Ok(FileDescriptor {
            id,
            key: *sealed.key,
            name: file.name.clone(),
            mime_type: mime_type(&file.name),
            size: file.size,
            sha256: sealed.ciphertext_sha256,
            thumbnail,
            width: preview.as_ref().map(|preview| preview.width),
            height: preview.as_ref().map(|preview| preview.height),
            duration_ms: preview.and_then(|preview| preview.duration_ms),
        })
    }

    /// The file is worth sending without it.
    async fn send_thumbnail(&self, channel: &str, preview: &Preview) -> Option<Thumbnail> {
        let send = async {
            let (cache, jpeg) = (self.cache.clone(), preview.jpeg.clone());
            let (sealed, encrypted) = blocking(move || {
                let encrypted = Temporary(cache.new_sending()?);
                let (sealed, bytes) = attachment::encrypt_bytes(&jpeg)?;
                fs::write(&encrypted.0, bytes)?;
                Ok::<_, FileError>((sealed, encrypted))
            })
            .await?;
            let kind = AttachmentKind::Thumbnail;
            let id = self
                .upload(channel, &encrypted.0, &sealed, "jpg", kind, &|_| {})
                .await?;
            Ok::<_, FileError>(Thumbnail {
                id,
                key: *sealed.key,
                sha256: sealed.ciphertext_sha256,
            })
        };
        send.await
            .inspect_err(|error| log::warn!("files: a thumbnail was not sent: {error}"))
            .ok()
    }

    async fn upload(
        &self,
        channel: &str,
        encrypted: &Path,
        sealed: &SealedFile,
        extension: &str,
        kind: AttachmentKind,
        progress: Progress<'_>,
    ) -> Result<String> {
        let total = sealed.ciphertext_length;
        let request = CreateUploadRequest {
            channel_id: channel.to_owned(),
            extension: extension.to_owned(),
            ciphertext_size: i64::try_from(total).unwrap_or(i64::MAX),
            kind: kind.into(),
        };
        let status = self.api.create_upload(request).await?.status.unwrap_or_default();
        let (id, frame) = (status.attachment_id.clone(), frame_size(status.frame_bytes));
        let mut offset = received(&status);
        let mut failures = 0;
        while offset < total {
            let sent = |to: u64| progress(to as f32 / total as f32);
            match self.upload_from(&id, encrypted, offset, frame, &sent).await {
                Ok(status) => (offset, failures) = (received(&status), 0),
                Err(FileError::Api(error)) => {
                    failures += 1;
                    let is_limited = error.is("rate_limited");
                    let is_worth_a_try = error.is_network() || error.is("upload_offset_mismatch") || is_limited;
                    if !is_worth_a_try || failures > TRIES {
                        return Err(error.into());
                    }
                    let asked = error.retry_after.filter(|_| is_limited);
                    let wait = asked.map_or(Duration::from_secs(failures.into()), |asked| asked.min(LONGEST_WAIT));
                    sleep(wait).await;
                    let request = GetUploadStatusRequest {
                        attachment_id: id.clone(),
                    };
                    let status = self.api.get_upload_status(request).await?.status;
                    offset = received(&status.unwrap_or_default());
                }
                Err(error) => return Err(error),
            }
        }
        let request = CompleteUploadRequest {
            attachment_id: id.clone(),
            ciphertext_sha256: sealed.ciphertext_sha256.to_vec(),
        };
        self.api.complete_upload(request).await?;
        Ok(id)
    }

    /// Sends all there is after `offset` in one stream, for however long that takes.
    async fn upload_from(
        &self,
        id: &str,
        encrypted: &Path,
        offset: u64,
        frame: usize,
        sent: &(dyn Fn(u64) + Send + Sync),
    ) -> Result<UploadStatus> {
        let mut file = fs::File::open(encrypted)?;
        file.seek(SeekFrom::Start(offset))?;
        let (frames, outgoing) = mpsc::channel(FRAMES_AHEAD);
        let (told, mut progress) = mpsc::unbounded_channel();
        let header = UploadHeader {
            attachment_id: id.to_owned(),
            offset: i64::try_from(offset).unwrap_or(i64::MAX),
        };
        let reading = tokio::task::spawn_blocking(move || -> io::Result<()> {
            let send = |frame| {
                let frame = UploadRequest { frame: Some(frame) };
                frames.blocking_send(frame).is_ok()
            };
            let mut at = offset;
            let mut is_wanted = send(upload_request::Frame::Header(header));
            while is_wanted {
                let mut data = Vec::with_capacity(frame);
                let read = (&mut file).take(frame as u64).read_to_end(&mut data)?;
                if read == 0 {
                    break;
                }
                is_wanted = send(upload_request::Frame::Data(data));
                at += read as u64;
                let _ = told.send(at);
            }
            Ok(())
        });
        let channel = self.api.channel();
        let request = channel.request(ReceiverStream::new(outgoing), self.api.token());
        let mut client = AttachmentServiceClient::new(channel.transport());
        let mut uploading = std::pin::pin!(client.upload(request));
        let answer = loop {
            tokio::select! {
                answer = &mut uploading => break answer,
                Some(at) = progress.recv() => sent(at),
            }
        };
        // Not waited for when the server has had enough: it ends once it finds nobody taking its frames.
        let status = answer.map_err(|status| channel.error(&status))?.into_inner().status;
        reading.await.map_err(io::Error::other)??;
        Ok(status.unwrap_or_default())
    }

    /// Takes files back that were uploaded for a message that is not sent after all. The server forgets those it is not
    /// told of by itself.
    pub async fn cancel<'a>(&self, files: impl IntoIterator<Item = &'a FileDescriptor>) {
        for file in files {
            let thumbnail = file.thumbnail.as_ref().map(|thumbnail| &thumbnail.id);
            for id in [Some(&file.id), thumbnail].into_iter().flatten() {
                let request = CancelUploadRequest {
                    attachment_id: id.clone(),
                };
                if let Err(error) = self.api.cancel_upload(request).await {
                    log::debug!("files: an upload was not taken back: {error}");
                }
            }
        }
    }

    /// A readable copy of a received file, until the app is closed. It is fetched once. One that is something else than
    /// its name says is refused, unless the person has said `even_if_not_as_named`; a disguised program always is.
    pub async fn open(
        &self,
        received: &Received,
        even_if_not_as_named: bool,
        progress: Progress<'_>,
    ) -> Result<PathBuf> {
        let memo = remembered(&self.opened, memo_key(received.report.as_deref(), &received.file.id));
        let (path, content) = memo.get_or_try_init(|| self.fetch_and_open(received, progress)).await?;
        if content.is_disguised_program() || !(content.is_as_named() || even_if_not_as_named) {
            return Err(FileError::NotAsNamed(content.clone()));
        }
        Ok(path.clone())
    }

    async fn fetch_and_open(&self, received: &Received, progress: Progress<'_>) -> Result<(PathBuf, Content)> {
        let Received {
            file,
            ciphertext_size,
            report,
        } = received;
        let encrypted = self
            .fetch(&file.id, Some(*ciphertext_size), report.as_deref(), progress)
            .await?;
        let (cache, file, is_reported) = (self.cache.clone(), file.clone(), report.is_some());
        blocking(move || {
            let path = cache.new_opened(&file.name)?;
            if let Err(error) = attachment::decrypt_file(&encrypted, &path, &file.key, Some(&file.sha256)) {
                // Fetched again next time.
                let _ = fs::remove_file(&encrypted);
                if is_reported {
                    let why = "The key in this report does not open this file.";
                    return Err(FileError::Refused(why.into()));
                }
                return Err(error.into());
            }
            let content = Content::of_file(&extension(&file.name), &path)?;
            if content.is_disguised_program() {
                fs::remove_file(&path)?;
            }
            Ok((path, content))
        })
        .await
    }

    /// The small picture of a file, a JPEG.
    pub async fn thumbnail(&self, thumbnail: &Thumbnail, report: Option<&str>) -> Result<Arc<[u8]>> {
        let memo = remembered(&self.thumbnails, memo_key(report, &thumbnail.id));
        let read = async || {
            let encrypted = self.fetch(&thumbnail.id, None, report, &|_| {}).await?;
            let Thumbnail { key, sha256, .. } = thumbnail.clone();
            blocking(move || {
                let jpeg = attachment::decrypt_bytes(&fs::read(encrypted)?, &key, Some(&sha256))?;
                let content = Content::of("jpg", &jpeg);
                if !content.is_as_named() {
                    return Err(FileError::NotAsNamed(content));
                }
                Ok(Arc::from(jpeg.as_slice()))
            })
            .await
        };
        memo.get_or_try_init(read).await.cloned()
    }

    /// The encrypted file, of which what is here already is not fetched again. Without its size it always is.
    async fn fetch(
        &self,
        id: &str,
        size: Option<u64>,
        report: Option<&str>,
        progress: Progress<'_>,
    ) -> Result<PathBuf> {
        let path = self.cache.received(&self.server, id)?;
        let have = match (size, fs::metadata(&path)) {
            (Some(size), Ok(file)) if file.len() <= size => file.len(),
            _ => 0,
        };
        if size != Some(have) {
            let told = |to: u64| {
                if let Some(size) = size {
                    progress(to as f32 / size as f32);
                }
            };
            self.download(id, have, &path, report, &told).await?;
        }
        let (cache, used) = (self.cache.clone(), path.clone());
        blocking(move || cache.touch_and_trim(&used)).await;
        Ok(path)
    }

    async fn download(
        &self,
        id: &str,
        from: u64,
        path: &Path,
        report: Option<&str>,
        progress: &(dyn Fn(u64) + Send + Sync),
    ) -> Result<()> {
        let request = DownloadRequest {
            attachment_id: id.to_owned(),
            offset: i64::try_from(from).unwrap_or(i64::MAX),
            report_id: report.map(str::to_owned),
        };
        let channel = self.api.channel();
        let failed = |status| channel.error(&status);
        let request = channel.request(request, self.api.token());
        let answer = AttachmentServiceClient::new(channel.transport())
            .download(request)
            .await;
        let mut frames = answer.map_err(failed)?.into_inner();
        let (mut file, mut at) = (None, from);
        while let Some(frame) = frames.message().await.map_err(failed)? {
            match (frame.frame, &mut file) {
                (Some(download_response::Frame::Header(_)), file) => {
                    let mut options = fs::File::options();
                    options.create(true).write(true);
                    *file = Some(match from {
                        0 => options.truncate(true).open(path)?,
                        _ => options.append(true).open(path)?,
                    });
                }
                (Some(download_response::Frame::Data(data)), Some(file)) => {
                    // A frame at a time is quicker than handing it to another thread.
                    file.write_all(&data)?;
                    at += data.len() as u64;
                    progress(at);
                }
                (Some(download_response::Frame::Data(_)), None) => {
                    return Err(ApiError::network("the download sent data before its header").into());
                }
                (None, _) => {}
            }
        }
        Ok(())
    }
}

fn memo_key(report: Option<&str>, id: &str) -> String {
    format!("{}/{}", report.unwrap_or_default(), id.to_lowercase())
}

async fn content_of(extension: &str, path: &Path) -> io::Result<Content> {
    let (extension, path) = (extension.to_owned(), path.to_owned());
    blocking(move || Content::of_file(&extension, &path)).await
}

fn received(status: &UploadStatus) -> u64 {
    u64::try_from(status.received_size).unwrap_or(0)
}

/// Erased when dropped.
struct Temporary(PathBuf);

impl Drop for Temporary {
    fn drop(&mut self) {
        if let Err(error) = fs::remove_file(&self.0) {
            log::debug!("files: {} was not erased: {error}", self.0.display());
        }
    }
}
