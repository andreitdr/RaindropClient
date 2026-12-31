//! What the code under test logs, for tests that fail only where nobody can look.

use std::{backtrace::Backtrace, io::Write, sync::OnceLock, time::Instant};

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

/// Prints every line with the seconds since the first test, if `RAINDROP_LOG` is set. Panics as well, and at once: what a
/// test prints is only shown when it ends, which it does not when a panic ends the whole program.
pub fn print_log() {
    static LINES: OnceLock<Lines> = OnceLock::new();
    if std::env::var_os("RAINDROP_LOG").is_some()
        && log::set_logger(LINES.get_or_init(|| Lines(Instant::now()))).is_ok()
    {
        log::set_max_level(LevelFilter::Debug);
        std::panic::set_hook(Box::new(|panic| {
            let thread = std::thread::current();
            let name = thread.name().unwrap_or("a thread without a name");
            let trace = Backtrace::force_capture();
            // Not with `eprintln!`, whose lines are kept back.
            let _ = writeln!(std::io::stderr(), "{name}: {panic}\n{trace}");
        }));
    }
}
