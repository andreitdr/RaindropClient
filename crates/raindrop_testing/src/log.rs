//! What the code under test logs, for tests that fail only where nobody can look.

use std::{sync::OnceLock, time::Instant};

use log::{Level, LevelFilter, Log, Metadata, Record};

struct Lines(Instant);

impl Log for Lines {
    fn enabled(&self, metadata: &Metadata<'_>) -> bool {
        metadata.target().starts_with("raindrop")
            || metadata.target().starts_with("livekit")
            || metadata.level() <= Level::Warn
    }

    fn log(&self, record: &Record<'_>) {
        if self.enabled(record.metadata()) {
            let at = self.0.elapsed().as_secs_f32();
            eprintln!("{at:7.2} {} {}: {}", record.level(), record.target(), record.args());
        }
    }

    fn flush(&self) {}
}

/// Prints every line with the seconds since the first test, if `RAINDROP_LOG` is set.
pub fn print_log() {
    static LINES: OnceLock<Lines> = OnceLock::new();
    if std::env::var_os("RAINDROP_LOG").is_some()
        && log::set_logger(LINES.get_or_init(|| Lines(Instant::now()))).is_ok()
    {
        log::set_max_level(LevelFilter::Debug);
    }
}
