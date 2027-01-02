//! Screens and windows, with WebRTC's own means. On Wayland only the system may list them, in a window of its own.

use std::{
    sync::{
        Arc,
        atomic::{AtomicBool, Ordering::Relaxed},
    },
    thread,
    time::{Duration, Instant},
};

use livekit::webrtc::desktop_capturer::{
    CaptureError, CaptureSource, DesktopCaptureSourceType, DesktopCapturer, DesktopCapturerOptions, DesktopFrame,
};
use parking_lot::Mutex;
use raindrop_media_api::{NoSound, Pixels, Screen, Size};

use super::Stop;
use crate::picture;

/// What small pictures fit into.
const SMALL: Size = Size {
    width: 320,
    height: 180,
};

/// How long one source may take over its small picture. It is listed without one otherwise.
const FOR_A_SMALL_ONE: Duration = Duration::from_millis(400);

/// How many small pictures are taken at once.
const AT_ONCE: usize = 4;

/// How long a screen or a window may take over its first picture. One that is folded away gives none until it is not.
const TO_BEGIN: Duration = Duration::from_secs(3);

/// The same when the person is asked by their system first.
const TO_BE_CHOSEN: Duration = Duration::from_secs(120);

/// What the system asks about by itself.
const CHOSEN_LATER: &str = "later";

const KINDS: [(DesktopCaptureSourceType, &str); 2] = [
    (DesktopCaptureSourceType::Screen, "screen"),
    (DesktopCaptureSourceType::Window, "window"),
];

fn asks_by_itself() -> bool {
    cfg!(target_os = "linux") && std::env::var_os("WAYLAND_DISPLAY").is_some()
}

fn capturer(kind: DesktopCaptureSourceType) -> Option<DesktopCapturer> {
    let mut options = DesktopCapturerOptions::new(kind);
    options.set_include_cursor(true);
    DesktopCapturer::new(options)
}

/// Everything that can be shared, each with a small picture where there is one.
pub fn list() -> Vec<(Screen, Vec<u8>)> {
    if asks_by_itself() {
        let later = Screen {
            id: CHOSEN_LATER.into(),
            name: String::new(),
            is_window: false,
            // The system does not say what was chosen on it.
            no_sound: Some(raindrop_window_sound::screen_refusal().unwrap_or(NoSound::ProgramUnknown)),
            path: None,
            picture: None,
        };
        return vec![(later, Vec::new())];
    }
    let sources: Vec<_> = KINDS
        .into_iter()
        .flat_map(|(kind, name)| {
            let found = capturer(kind).map(|capturer| capturer.get_source_list());
            found
                .unwrap_or_default()
                .into_iter()
                .map(move |source| (kind, name, source))
        })
        .collect();
    let next = Mutex::new(sources.iter().enumerate());
    let taken = Mutex::new(vec![Vec::new(); sources.len()]);
    thread::scope(|scope| {
        for _ in 0..AT_ONCE.min(sources.len()) {
            scope.spawn(|| {
                loop {
                    let Some((at, (kind, _, source))) = next.lock().next() else {
                        return;
                    };
                    if let Some(small) = small_picture(*kind, source.clone()) {
                        taken.lock()[at] = small;
                    }
                }
            });
        }
    });
    let taken = taken.into_inner();
    let screens = sources
        .iter()
        .zip(taken)
        .enumerate()
        .map(|(at, ((kind, name, source), small))| {
            let is_window = *kind == DesktopCaptureSourceType::Window;
            let title = source.title();
            let screen = Screen {
                id: format!("{name} {}", source.id()),
                name: if is_window || !title.is_empty() {
                    title
                } else {
                    format!("Screen {}", at + 1)
                },
                is_window,
                no_sound: if is_window {
                    raindrop_window_sound::refusal(source.id())
                } else {
                    raindrop_window_sound::screen_refusal()
                },
                path: is_window.then(|| raindrop_window_sound::program(source.id())).flatten(),
                picture: u32::try_from(small.len()).ok().filter(|length| *length > 0),
            };
            (screen, small)
        });
    screens.collect()
}

fn small_picture(kind: DesktopCaptureSourceType, source: CaptureSource) -> Option<Vec<u8>> {
    let mut capturer = capturer(kind)?;
    let taken = Arc::new(Mutex::new(None));
    let taking = taken.clone();
    capturer.start_capture(Some(source), move |result| {
        if let Ok(frame) = result
            && let Some((size, bytes)) = packed(&frame)
        {
            *taking.lock() = picture::small_jpeg(size, &bytes, SMALL);
        }
    });
    let until = Instant::now() + FOR_A_SMALL_ONE;
    while Instant::now() < until {
        capturer.capture_frame();
        if let Some(small) = taken.lock().take() {
            return Some(small);
        }
        thread::sleep(Duration::from_millis(20));
    }
    None
}

/// Its rows without the gaps between them. `None` for a window that is folded away.
fn packed(frame: &DesktopFrame) -> Option<(Size, Vec<u8>)> {
    let size = Size {
        width: u32::try_from(frame.width()).ok()?,
        height: u32::try_from(frame.height()).ok()?,
    };
    if size.width < 2 || size.height < 2 {
        return None;
    }
    let (row, stride) = (size.width as usize * 4, frame.stride() as usize);
    let data = frame.data();
    if stride < row || data.len() < stride * (size.height as usize - 1) + row {
        return None;
    }
    let rows = data.chunks(stride).take(size.height as usize);
    Some((size, rows.flat_map(|line| &line[..row]).copied().collect()))
}

/// Films until it is stopped. `opened` is told whether it began, and this returns whether it ended by itself after that.
pub fn film(
    id: &str,
    frame_rate: u32,
    stop: &Stop,
    take: impl Fn(Size, Pixels, &[u8]) + Send + 'static,
    opened: impl FnOnce(Result<(), String>),
) -> bool {
    let (kind, source) = match find(id) {
        Ok(found) => found,
        Err(why) => {
            opened(Err(why));
            return false;
        }
    };
    let Some(mut capturer) = capturer(kind) else {
        opened(Err("this system does not show its screen".into()));
        return false;
    };
    let (has_begun, is_gone) = (Arc::new(AtomicBool::new(false)), Arc::new(AtomicBool::new(false)));
    let (begun, gone) = (has_begun.clone(), is_gone.clone());
    let mut last = Vec::new();
    capturer.start_capture(source, move |result| match result {
        Ok(frame) => {
            begun.store(true, Relaxed);
            if let Some((size, bytes)) = packed(&frame)
                // Most of the time nothing on a screen changes.
                && bytes != last
            {
                take(size, Pixels::Bgra, &bytes);
                last = bytes;
            }
        }
        Err(CaptureError::Temporary) => {}
        Err(CaptureError::Permanent) => gone.store(true, Relaxed),
    });
    let is_asked = id == CHOSEN_LATER;
    let until = Instant::now() + if is_asked { TO_BE_CHOSEN } else { TO_BEGIN };
    let every = Duration::from_secs(1) / frame_rate.max(1);
    let mut opened = Some(opened);
    loop {
        let started = Instant::now();
        capturer.capture_frame();
        if is_gone.load(Relaxed) {
            return match opened.take() {
                Some(opened) => {
                    opened(Err(if is_asked {
                        "nothing was chosen".into()
                    } else {
                        "it is not there any more".into()
                    }));
                    false
                }
                None => true,
            };
        }
        let is_late = Instant::now() > until;
        if (has_begun.load(Relaxed) || is_late)
            && let Some(opened) = opened.take()
        {
            if is_asked && is_late {
                opened(Err("nothing was chosen".into()));
                return false;
            }
            opened(Ok(()));
        }
        if stop.wait(every.saturating_sub(started.elapsed())) {
            return false;
        }
    }
}

fn find(id: &str) -> Result<(DesktopCaptureSourceType, Option<CaptureSource>), String> {
    #[cfg(any(target_os = "macos", target_os = "linux"))]
    if id == CHOSEN_LATER {
        return Ok((DesktopCaptureSourceType::Generic, None));
    }
    let gone = || "it is not there any more".to_owned();
    let (kind, number) = id.split_once(' ').ok_or_else(gone)?;
    let (kind, _) = KINDS.into_iter().find(|(_, name)| *name == kind).ok_or_else(gone)?;
    let sources = capturer(kind).map(|capturer| capturer.get_source_list());
    let mut sources = sources.unwrap_or_default().into_iter();
    let source = sources
        .find(|source| source.id().to_string() == number)
        .ok_or_else(gone)?;
    Ok((kind, Some(source)))
}

/// The window behind an id, for its sound.
pub fn window(id: &str) -> Option<u64> {
    id.strip_prefix("window ")?.parse().ok()
}
