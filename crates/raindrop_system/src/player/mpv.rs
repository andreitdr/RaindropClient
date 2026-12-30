//! The player of Linux, and of a Mac that has mpv, to try it on. The library is loaded when it is first needed, so that
//! the app runs without it.

use std::{
    ffi::{CStr, CString, c_char, c_double, c_int, c_void},
    os::unix::ffi::OsStrExt,
    ptr::{self, NonNull},
    sync::{OnceLock, mpsc::Sender},
    time::Duration,
};

use libloading::Library;

use super::{Frame, Job, Order, fitting};

const NAMES: &[&str] = if cfg!(target_os = "macos") {
    &["/opt/homebrew/lib/libmpv.2.dylib"]
} else {
    &["libmpv.so.2", "libmpv.so.1"]
};

/// What is set before it starts. A file comes from somebody else, so nothing of this computer goes into playing it, and
/// nothing beside the file itself is read.
const SETTINGS: &[(&CStr, &CStr)] = &[
    (c"config", c"no"),
    (c"load-scripts", c"no"),
    (c"ytdl", c"no"),
    (c"osc", c"no"),
    (c"input-default-bindings", c"no"),
    (c"terminal", c"no"),
    (c"access-references", c"no"),
    (c"load-unsafe-playlists", c"no"),
    (c"sub-auto", c"no"),
    (c"audio-file-auto", c"no"),
    (c"cover-art-auto", c"no"),
    (c"audio-display", c"no"),
    (c"sid", c"no"),
    (c"osd-level", c"0"),
    (c"keep-open", c"yes"),
    (c"keepaspect", c"no"),
    (c"sw-fast", c"yes"),
    // Any name but its own: it is what the system's mixer shows.
    (c"title", c"Raindrop"),
    (c"audio-client-name", c"Raindrop"),
    #[cfg(any(test, feature = "silent"))]
    (c"ao", c"null"),
];

mod event {
    pub const NONE: i32 = 0;
    pub const SHUTDOWN: i32 = 1;
    pub const END_FILE: i32 = 7;
    pub const PROPERTY_CHANGE: i32 = 22;
}

mod format {
    pub const FLAG: i32 = 3;
    pub const DOUBLE: i32 = 5;
}

mod param {
    pub const END: i32 = 0;
    pub const API_TYPE: i32 = 1;
    pub const SW_SIZE: i32 = 17;
    pub const SW_FORMAT: i32 = 18;
    pub const SW_STRIDE: i32 = 19;
    pub const SW_POINTER: i32 = 20;
}

const ENDED_IN_ERROR: i32 = 4;
const HAS_FRAME: u64 = 1;

#[repr(C)]
struct Event {
    id: c_int,
    error: c_int,
    about: u64,
    data: *mut c_void,
}

#[repr(C)]
struct Property {
    name: *const c_char,
    format: c_int,
    data: *mut c_void,
}

#[repr(C)]
struct EndFile {
    reason: c_int,
    error: c_int,
}

#[repr(C)]
struct Param {
    kind: c_int,
    data: *mut c_void,
}

enum Handle {}
enum Drawing {}
type Callback = unsafe extern "C" fn(*mut c_void);

macro_rules! library {
    ($($field:ident = $name:literal: fn($($type:ty),*) $(-> $result:ty)?;)+) => {
        struct Mpv {
            $($field: unsafe extern "C" fn($($type),*) $(-> $result)?,)+
        }

        impl Mpv {
            fn load() -> Option<Self> {
                // SAFETY: the library is what its name says, and its functions have been the same since they came.
                let library = NAMES.iter().find_map(|name| unsafe { Library::new(*name) }.ok())?;
                // It stays for as long as the app.
                let library: &'static Library = Box::leak(Box::new(library));
                Some(Self {
                    // SAFETY: as above.
                    $($field: *unsafe { library.get($name) }.ok()?,)+
                })
            }
        }
    };
}

library! {
    create = b"mpv_create": fn() -> *mut Handle;
    set_option = b"mpv_set_option_string": fn(*mut Handle, *const c_char, *const c_char) -> c_int;
    initialize = b"mpv_initialize": fn(*mut Handle) -> c_int;
    terminate = b"mpv_terminate_destroy": fn(*mut Handle);
    command = b"mpv_command_async": fn(*mut Handle, u64, *mut *const c_char) -> c_int;
    observe = b"mpv_observe_property": fn(*mut Handle, u64, *const c_char, c_int) -> c_int;
    wait_event = b"mpv_wait_event": fn(*mut Handle, c_double) -> *mut Event;
    on_event = b"mpv_set_wakeup_callback": fn(*mut Handle, Option<Callback>, *mut c_void);
    draw_with = b"mpv_render_context_create": fn(*mut *mut Drawing, *mut Handle, *mut Param) -> c_int;
    on_frame = b"mpv_render_context_set_update_callback": fn(*mut Drawing, Option<Callback>, *mut c_void);
    what_to_draw = b"mpv_render_context_update": fn(*mut Drawing) -> u64;
    draw = b"mpv_render_context_render": fn(*mut Drawing, *mut Param) -> c_int;
    end_drawing = b"mpv_render_context_free": fn(*mut Drawing);
}

fn mpv() -> Option<&'static Mpv> {
    static MPV: OnceLock<Option<Mpv>> = OnceLock::new();
    MPV.get_or_init(Mpv::load).as_ref()
}

/// Nothing can be played, for a reason that nobody could do anything about.
pub struct Failed;

fn check(code: c_int) -> Result<(), Failed> {
    if code < 0 { Err(Failed) } else { Ok(()) }
}

/// One that is running. Everything but the callbacks happens on the thread that made it.
struct Running {
    mpv: &'static Mpv,
    handle: NonNull<Handle>,
    drawing: *mut Drawing,
    /// What the callbacks send with, here so that it outlives them.
    tell: Box<Sender<Order>>,
}

impl Drop for Running {
    fn drop(&mut self) {
        // SAFETY: both were made by this library and end here, the drawing first as it must.
        unsafe {
            if !self.drawing.is_null() {
                (self.mpv.end_drawing)(self.drawing);
            }
            (self.mpv.terminate)(self.handle.as_ptr());
        }
    }
}

unsafe extern "C" fn look(tell: *mut c_void) {
    // SAFETY: `Running` keeps it for as long as there are callbacks.
    let _ = unsafe { &*tell.cast::<Sender<Order>>() }.send(Order::Look);
}

unsafe extern "C" fn draw(tell: *mut c_void) {
    // SAFETY: as in `look`.
    let _ = unsafe { &*tell.cast::<Sender<Order>>() }.send(Order::Draw);
}

impl Running {
    fn new(tell: Sender<Order>, plays: bool, is_seen: bool) -> Result<Self, Failed> {
        let mpv = mpv().ok_or(Failed)?;
        // SAFETY: nothing is asked of whoever calls it.
        let handle = NonNull::new(unsafe { (mpv.create)() }).ok_or(Failed)?;
        let mut it = Self {
            mpv,
            handle,
            drawing: ptr::null_mut(),
            tell: Box::new(tell),
        };
        let handle = handle.as_ptr();
        let own: [(&CStr, &CStr); 5] = [
            (c"vo", if is_seen { c"libmpv" } else { c"null" }),
            (c"vid", if is_seen { c"auto" } else { c"no" }),
            (c"hwdec", c"auto-copy-safe"),
            (c"pause", if plays { c"no" } else { c"yes" }),
            (c"aid", if plays { c"auto" } else { c"no" }),
        ];
        for (name, value) in SETTINGS.iter().chain(&own) {
            // One that this version does not have is no reason not to play.
            // SAFETY: the handle is there, and the texts end in a zero.
            let _ = unsafe { (mpv.set_option)(handle, name.as_ptr(), value.as_ptr()) };
        }
        let to: *mut c_void = ptr::from_ref(&*it.tell).cast_mut().cast();
        // SAFETY: the handle is there, what the parameters point to lives through the call, and `tell` longer than the
        // callbacks.
        unsafe {
            check((mpv.initialize)(handle))?;
            if is_seen {
                let mut how = [
                    Param {
                        kind: param::API_TYPE,
                        data: c"sw".as_ptr().cast_mut().cast(),
                    },
                    Param {
                        kind: param::END,
                        data: ptr::null_mut(),
                    },
                ];
                check((mpv.draw_with)(&mut it.drawing, handle, how.as_mut_ptr()))?;
                (mpv.on_frame)(it.drawing, Some(draw), to);
            }
            (mpv.on_event)(handle, Some(look), to);
        }
        Ok(it)
    }

    fn observe(&self, about: u64, name: &CStr, format: c_int) -> Result<(), Failed> {
        // SAFETY: the handle is there, and the name ends in a zero.
        check(unsafe { (self.mpv.observe)(self.handle.as_ptr(), about, name.as_ptr(), format) })
    }

    fn command(&self, words: &[&CStr]) -> Result<(), Failed> {
        let mut words: Vec<_> = words.iter().map(|word| word.as_ptr()).chain([ptr::null()]).collect();
        // SAFETY: the list ends in a null, and the library copies it.
        check(unsafe { (self.mpv.command)(self.handle.as_ptr(), 0, words.as_mut_ptr()) })
    }

    fn set_paused(&self, is_paused: bool) -> Result<(), Failed> {
        self.command(&[c"set", c"pause", if is_paused { c"yes" } else { c"no" }])
    }

    fn seek(&self, to: Duration) -> Result<(), Failed> {
        let to = CString::new(format!("{:.3}", to.as_secs_f64())).map_err(|_| Failed)?;
        self.command(&[c"seek", &to, c"absolute+exact"])
    }

    /// The picture of now, this large.
    fn draw(&self, (width, height): (u32, u32)) -> Result<Frame, Failed> {
        let mut size = [width.cast_signed(), height.cast_signed()];
        let mut stride = width as usize * 4;
        let mut pixels = vec![0; stride * height as usize];
        let mut how = [
            (param::SW_SIZE, size.as_mut_ptr().cast()),
            (param::SW_FORMAT, c"rgb0".as_ptr().cast_mut().cast()),
            (param::SW_STRIDE, ptr::from_mut(&mut stride).cast()),
            (param::SW_POINTER, pixels.as_mut_ptr().cast()),
            (param::END, ptr::null_mut()),
        ]
        .map(|(kind, data): (_, *mut c_void)| Param { kind, data });
        // SAFETY: the drawing is there, as it was only asked for with one, and the pixels have the size that is said.
        check(unsafe { (self.mpv.draw)(self.drawing, how.as_mut_ptr()) })?;
        // The library leaves anything at all in the fourth.
        for [.., other] in pixels.as_chunks_mut::<4>().0 {
            *other = u8::MAX;
        }
        Ok(Frame { width, height, pixels })
    }
}

const PAUSED: u64 = 1;
const POSITION: u64 = 2;
const LENGTH: u64 = 3;
const WIDTH: u64 = 4;
const HEIGHT: u64 = 5;
const HAS_ENDED: u64 = 6;
const TURN: u64 = 7;

/// Plays until it is told to close.
pub fn play(job: Job) -> Result<(), Failed> {
    let it = Running::new(job.tell, job.plays, job.edge.is_some())?;
    it.observe(PAUSED, c"pause", format::FLAG)?;
    it.observe(POSITION, c"time-pos", format::DOUBLE)?;
    it.observe(LENGTH, c"duration", format::DOUBLE)?;
    it.observe(WIDTH, c"dwidth", format::DOUBLE)?;
    it.observe(HEIGHT, c"dheight", format::DOUBLE)?;
    it.observe(HAS_ENDED, c"eof-reached", format::FLAG)?;
    it.observe(TURN, c"video-params/rotate", format::DOUBLE)?;
    let path = CString::new(job.path.as_os_str().as_bytes()).map_err(|_| Failed)?;
    it.command(&[c"loadfile", &path])?;

    let (mut edge, mut has_ended, mut is_drawn) = (job.edge.unwrap_or_default(), false, true);
    // As the video is kept, and by how many right angles it is then turned.
    let (mut size, mut turns) = ((0, 0), 0);
    for order in job.orders {
        match order {
            Order::Play => {
                if has_ended {
                    it.seek(Duration::ZERO)?;
                }
                it.set_paused(false)?;
            }
            Order::Pause => it.set_paused(true)?,
            Order::Seek(to) => it.seek(to)?,
            Order::Edge(other) => {
                edge = other;
                is_drawn = false;
            }
            Order::Look => {
                while let Some(news) = news(&it) {
                    match news {
                        News::Failed => return Err(Failed),
                        News::Value(HAS_ENDED, value) => has_ended = value != 0.,
                        News::Value(about, value) => job.shared.update(|playing| match about {
                            PAUSED => playing.is_playing = value == 0.,
                            POSITION => playing.position = time(value),
                            LENGTH => playing.length = time(value),
                            WIDTH => size.0 = value as u32,
                            HEIGHT => size.1 = value as u32,
                            _ => turns = value as u32 / 90 % 4,
                        }),
                        News::Other => {}
                    }
                }
            }
            // SAFETY: the drawing is there, as this only comes from one.
            Order::Draw => is_drawn &= unsafe { (it.mpv.what_to_draw)(it.drawing) } & HAS_FRAME == 0,
            Order::Close => return Ok(()),
        }
        let turned = if turns % 2 == 0 { size } else { (size.1, size.0) };
        job.shared.update(|playing| playing.size = turned);
        // The first picture may be there before its size.
        if !is_drawn && !it.drawing.is_null() && size.0 > 0 && size.1 > 0 {
            is_drawn = true;
            // The library only does this where it draws with the graphics card.
            let frame = (0..turns).fold(it.draw(fitting(size, edge))?, |frame, _| turned_right(&frame));
            job.shared.show(frame);
        }
    }
    Ok(())
}

/// The same picture, a quarter further.
fn turned_right(frame: &Frame) -> Frame {
    let (width, height) = (frame.width as usize, frame.height as usize);
    let (rows, _) = frame.pixels.as_chunks::<4>();
    let mut pixels = Vec::with_capacity(frame.pixels.len());
    for x in 0..width {
        for y in (0..height).rev() {
            pixels.extend(rows[y * width + x]);
        }
    }
    Frame {
        width: frame.height,
        height: frame.width,
        pixels,
    }
}

fn time(seconds: f64) -> Duration {
    Duration::try_from_secs_f64(seconds).unwrap_or_default()
}

enum News {
    Failed,
    /// What is observed, a flag as one or zero.
    Value(u64, f64),
    Other,
}

/// The next thing that happened, if anything did.
fn news(it: &Running) -> Option<News> {
    // SAFETY: the library returns an event that is good until the next call, with what its number says in it.
    unsafe {
        let event = &*(it.mpv.wait_event)(it.handle.as_ptr(), 0.);
        match event.id {
            event::NONE => None,
            event::SHUTDOWN => Some(News::Failed),
            event::END_FILE => {
                let end = &*event.data.cast::<EndFile>();
                Some(if end.reason == ENDED_IN_ERROR {
                    News::Failed
                } else {
                    News::Other
                })
            }
            event::PROPERTY_CHANGE => {
                let property = &*event.data.cast::<Property>();
                Some(match property.format {
                    format::FLAG => News::Value(event.about, f64::from(*property.data.cast::<c_int>())),
                    format::DOUBLE => News::Value(event.about, *property.data.cast::<c_double>()),
                    _ => News::Other,
                })
            }
            _ => Some(News::Other),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_picture_is_turned_to_the_right() {
        let pixels = |shades: &[u8]| shades.iter().flat_map(|shade| [*shade; 4]).collect::<Vec<_>>();
        let frame = Frame {
            width: 3,
            height: 2,
            pixels: pixels(&[1, 2, 3, 4, 5, 6]),
        };
        let turned = turned_right(&frame);
        assert_eq!((turned.width, turned.height), (2, 3));
        assert_eq!(turned.pixels, pixels(&[4, 1, 5, 2, 6, 3]));
    }
}
