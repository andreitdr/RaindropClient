//! The messages that members reported, for those who judge them.

use std::sync::Arc;

use futures_util::future::BoxFuture;
use parking_lot::Mutex;
use raindrop_crypto::attachment::plaintext_length;
use raindrop_proto::v1::{
    self, AttachmentKind, DeleteMessageRequest, ListReportsRequest, ListReportsResponse, ReportStatus,
    ResolveReportRequest, server_event::Event,
};

use crate::{
    error::{ApiError, ApiResult},
    files::{Received, mime_type},
    messages::payload::{FileDescriptor, Thumbnail},
    net::{Api, Updates},
    servers::followed::{Applied, Followed},
    tasks::Tasks,
    time::stamp_ms,
};

/// The longest note the server takes with an answer.
pub const MAX_NOTE: usize = 500;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Status {
    Open,
    /// Something was done about it.
    Resolved,
    /// It needed nothing.
    Dismissed,
}

impl Status {
    pub fn is_open(self) -> bool {
        self == Self::Open
    }

    fn wire(self) -> ReportStatus {
        match self {
            Self::Open => ReportStatus::Open,
            Self::Resolved => ReportStatus::Resolved,
            Self::Dismissed => ReportStatus::Dismissed,
        }
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Report {
    pub id: String,
    pub message: String,
    pub channel: String,
    pub is_direct: bool,
    pub author: String,
    pub reporter: String,
    /// What the message said. Empty for one that was only files.
    pub text: String,
    pub reason: Option<String>,
    pub sent_at_ms: i64,
    pub reported_at_ms: i64,
    pub status: Status,
    /// Who answered it. `None` for the owner, who can do so without an account.
    pub closed_by: Option<String>,
    pub closed_at_ms: Option<i64>,
    pub note: Option<String>,
    pub files: Vec<ReportedFile>,
}

/// A file of a reported message. Nothing proves what its author called it, so it has a number instead of a name.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ReportedFile {
    pub name: String,
    pub size: u64,
    /// `None` without its key: whoever reported it did not send that, or it is gone since.
    pub received: Option<Received>,
}

impl From<v1::MessageReport> for Report {
    fn from(report: v1::MessageReport) -> Self {
        let some = |text: Option<String>| text.filter(|text| !text.is_empty());
        Self {
            status: match report.status() {
                ReportStatus::Resolved => Status::Resolved,
                ReportStatus::Dismissed => Status::Dismissed,
                ReportStatus::Open | ReportStatus::Unspecified => Status::Open,
            },
            files: files(&report),
            id: report.report_id,
            message: report.message_id,
            channel: report.channel_id,
            is_direct: report.direct,
            author: report.author_id,
            reporter: report.reporter_id,
            text: report.body,
            reason: some(report.reason),
            sent_at_ms: stamp_ms(report.message_sent_at.as_ref()),
            reported_at_ms: stamp_ms(report.reported_at.as_ref()),
            closed_by: some(report.resolved_by),
            closed_at_ms: report.resolved_at.as_ref().map(|at| stamp_ms(Some(at))),
            note: some(report.resolution_note),
        }
    }
}

fn files(report: &v1::MessageReport) -> Vec<ReportedFile> {
    let is_thumbnail = |file: &v1::ReportedFile| file.kind() == AttachmentKind::Thumbnail;
    let mut files = Vec::new();
    for (at, file) in report.files.iter().enumerate().filter(|(_, file)| !is_thumbnail(file)) {
        let number = files.len() + 1;
        let name = match file.extension.as_str() {
            "" => format!("Reported file {number}"),
            extension => format!("Reported file {number}.{extension}"),
        };
        let ciphertext_size = u64::try_from(file.ciphertext_size).unwrap_or_default();
        let size = plaintext_length(ciphertext_size).unwrap_or_default();
        // The small picture of a file comes right after it, as in the message.
        let thumbnail = report.files.get(at + 1).filter(|next| is_thumbnail(next));
        let thumbnail = thumbnail.and_then(|thumbnail| {
            Some(Thumbnail {
                id: thumbnail.attachment_id.clone(),
                key: thumbnail.key.as_deref()?.try_into().ok()?,
                sha256: thumbnail.ciphertext_sha256.as_slice().try_into().ok()?,
            })
        });
        let received = || {
            Some(Received {
                file: FileDescriptor {
                    id: file.attachment_id.clone(),
                    key: file.key.as_deref()?.try_into().ok()?,
                    mime_type: mime_type(&name),
                    name: name.clone(),
                    size,
                    sha256: file.ciphertext_sha256.as_slice().try_into().ok()?,
                    thumbnail,
                    width: None,
                    height: None,
                    duration_ms: None,
                },
                ciphertext_size,
                report: Some(report.report_id.clone()),
            })
        };
        files.push(ReportedFile {
            received: received(),
            name,
            size,
        });
    }
    files
}

/// Newest first, as far as they were read.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct ReportPages {
    pub reports: Vec<Arc<Report>>,
    /// Where the next page begins.
    next: Option<String>,
}

impl ReportPages {
    pub fn has_more(&self) -> bool {
        self.next.is_some()
    }

    /// Puts a report where it belongs, or takes it out when it is no longer one of these.
    fn put(&mut self, report: Arc<Report>, are_open: bool) {
        self.reports.retain(|known| known.id != report.id);
        if report.status.is_open() != are_open {
            return;
        }
        let place = self
            .reports
            .iter()
            .position(|known| known.reported_at_ms < report.reported_at_ms);
        self.reports.insert(place.unwrap_or(self.reports.len()), report);
    }
}

/// The open reports of a server, or the closed ones.
pub struct Reports {
    api: Api,
    are_open: bool,
    pages: Arc<Followed<ReportPages>>,
    /// Only one page is read at a time.
    reading: Mutex<bool>,
}

impl Reports {
    pub(crate) fn start(api: Api, are_open: bool, updates: Updates, tasks: &Tasks) -> Self {
        let pages = Arc::<Followed<ReportPages>>::default();
        let reading = api.clone();
        let read = move || -> BoxFuture<'static, _> {
            let api = reading.clone();
            Box::pin(async move {
                let listed = list(&api, are_open, None).await?;
                let mut pages = ReportPages {
                    next: listed.next_cursor,
                    ..ReportPages::default()
                };
                for report in listed.reports {
                    pages.put(Arc::new(report.into()), are_open);
                }
                Ok(pages)
            })
        };
        let apply = move |pages: &mut ReportPages, event: &Event| match event {
            Event::MessageReported(report) | Event::MessageReportUpdated(report) => {
                pages.put(Arc::new(report.clone().into()), are_open);
                Applied::Changed
            }
            _ => Applied::Nothing,
        };
        tasks.spawn(pages.clone().follow(updates, read, apply));
        Self {
            api,
            are_open,
            pages,
            reading: Mutex::default(),
        }
    }

    pub fn pages(&self) -> &Followed<ReportPages> {
        &self.pages
    }

    pub async fn read_more(&self) -> ApiResult<()> {
        let Some(next) = self.pages.get().and_then(|pages| pages.next) else {
            return Ok(());
        };
        if std::mem::replace(&mut *self.reading.lock(), true) {
            return Ok(());
        }
        let listed = list(&self.api, self.are_open, Some(next.clone())).await;
        *self.reading.lock() = false;
        let listed = listed?;
        self.pages.change(|pages| {
            // Read again from the start meanwhile.
            if pages.next.as_ref() != Some(&next) {
                return;
            }
            pages.next = listed.next_cursor;
            for report in listed.reports {
                pages.put(Arc::new(report.into()), self.are_open);
            }
        });
        Ok(())
    }

    /// Answers a report, or opens it again.
    pub async fn answer(&self, id: &str, status: Status, note: Option<String>) -> ApiResult<()> {
        let request = ResolveReportRequest {
            report_id: id.into(),
            status: status.wire().into(),
            note,
        };
        let answered = self.api.resolve_report(request).await?.report;
        let answered = answered.ok_or_else(|| ApiError::network("the server did not say what became of it"))?;
        let answered = Arc::new(Report::from(answered));
        self.pages.change(|pages| pages.put(answered, self.are_open));
        Ok(())
    }

    pub async fn delete_message(&self, message: &str) -> ApiResult<()> {
        let request = DeleteMessageRequest {
            message_id: message.into(),
        };
        self.api.delete_message(request).await.map(drop)
    }
}

async fn list(api: &Api, are_open: bool, before: Option<String>) -> ApiResult<ListReportsResponse> {
    let statuses = match are_open {
        true => vec![ReportStatus::Open],
        false => vec![ReportStatus::Resolved, ReportStatus::Dismissed],
    };
    let request = ListReportsRequest {
        channel_id: String::new(),
        statuses: statuses.into_iter().map(i32::from).collect(),
        before,
        limit: None,
    };
    api.list_reports(request).await
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn reports_are_where_they_belong() {
        let report = |id: &str, seconds: i64, status: ReportStatus| {
            let report = v1::MessageReport {
                report_id: id.into(),
                reported_at: Some(prost_types::Timestamp { seconds, nanos: 0 }),
                status: status.into(),
                ..Default::default()
            };
            Arc::new(Report::from(report))
        };
        let mut open = ReportPages::default();
        for (id, seconds) in [("a", 1), ("c", 3), ("b", 2), ("c", 3)] {
            open.put(report(id, seconds, ReportStatus::Unspecified), true);
        }
        let ids = |pages: &ReportPages| pages.reports.iter().map(|report| report.id.clone()).collect::<Vec<_>>();
        assert_eq!(ids(&open), ["c", "b", "a"]);
        open.put(report("b", 2, ReportStatus::Resolved), true);
        assert_eq!(ids(&open), ["c", "a"]);
        let mut closed = ReportPages::default();
        closed.put(report("b", 2, ReportStatus::Resolved), false);
        closed.put(report("a", 1, ReportStatus::Open), false);
        assert_eq!(ids(&closed), ["b"]);
    }

    #[test]
    fn reported_files_are_numbered_and_have_their_small_picture() {
        let file = |id: &str, kind: AttachmentKind, extension: &str, key: Option<Vec<u8>>| v1::ReportedFile {
            attachment_id: id.into(),
            kind: kind.into(),
            extension: extension.into(),
            ciphertext_size: 1000,
            ciphertext_sha256: vec![7; 32],
            key,
        };
        let report = Report::from(v1::MessageReport {
            report_id: "r".into(),
            files: vec![
                file("1", AttachmentKind::File, "png", Some(vec![1; 32])),
                file("2", AttachmentKind::Thumbnail, "jpg", Some(vec![2; 32])),
                file("3", AttachmentKind::File, "", None),
            ],
            ..Default::default()
        });
        let names: Vec<_> = report.files.iter().map(|file| file.name.as_str()).collect();
        assert_eq!(names, ["Reported file 1.png", "Reported file 2"]);
        let first = report.files[0].received.as_ref().unwrap();
        assert_eq!(first.report.as_deref(), Some("r"));
        assert_eq!(first.file.mime_type, "image/png");
        assert_eq!(first.file.thumbnail.as_ref().unwrap().id, "2");
        assert!(first.file.size > 900 && first.file.size < 1000);
        assert!(report.files[1].received.is_none());
    }
}
