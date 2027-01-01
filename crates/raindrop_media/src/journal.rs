//! What the engine and LiveKit log, handed to the app. Linked in, they write to the app's own log already.

use std::sync::{Arc, Weak};

use log::{Level, LevelFilter, Log, Metadata, Record};
use parking_lot::RwLock;
use raindrop_media_api::{Event, LogLevel};

use crate::engine::Report;

struct Journal(RwLock<Weak<dyn Report>>);

static JOURNAL: std::sync::OnceLock<Journal> = std::sync::OnceLock::new();

/// Whoever starts an engine hears what every engine of this program logs from then on.
pub fn write_to(report: &Arc<dyn Report>) {
    let journal = JOURNAL.get_or_init(|| Journal(RwLock::new(Arc::downgrade(report))));
    *journal.0.write() = Arc::downgrade(report);
    if log::set_logger(journal).is_ok() {
        log::set_max_level(LevelFilter::Debug);
    }
}

impl Log for Journal {
    /// LiveKit and WebRTC have a lot to say, addresses of the person's network included.
    fn enabled(&self, metadata: &Metadata<'_>) -> bool {
        let of = metadata.target();
        let most = if of.starts_with("raindrop") {
            Level::Debug
        } else if of.starts_with("libwebrtc") {
            Level::Error
        } else {
            Level::Warn
        };
        metadata.level() <= most
    }

    fn log(&self, record: &Record<'_>) {
        if !self.enabled(record.metadata()) {
            return;
        }
        let level = match record.level() {
            Level::Error => LogLevel::Error,
            Level::Warn => LogLevel::Warning,
            Level::Info => LogLevel::Info,
            Level::Debug | Level::Trace => LogLevel::Debug,
        };
        let report = self.0.read().upgrade();
        if let Some(report) = report {
            let (of, line) = (record.target().to_owned(), record.args().to_string());
            report.report(Event::Log { level, of, line }, &[]);
        }
    }

    fn flush(&self) {}
}
