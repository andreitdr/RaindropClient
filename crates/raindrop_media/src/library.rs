//! The C interface of `raindrop_media_api`.

use std::{ffi::c_void, sync::Arc};

use raindrop_media_api::{Command, Event, Host, Library, VERSION, bytes};

use crate::engine::{Engine, Report};

static LIBRARY: Library = Library {
    version: VERSION,
    start,
    command,
    stop,
};

/// The one function this library exports.
#[unsafe(no_mangle)]
pub extern "C" fn raindrop_media() -> *const Library {
    &raw const LIBRARY
}

struct HostReport(Host);

impl Report for HostReport {
    fn report(&self, event: Event, data: &[u8]) {
        let text = serde_json::to_vec(&event).expect("an event is always JSON");
        // SAFETY: the host promised `on_event` can be called from any thread until the engine stops, and both
        // runs of bytes outlive the call.
        unsafe { (self.0.on_event)(self.0.context, text.as_ptr(), text.len(), data.as_ptr(), data.len()) }
    }
}

unsafe extern "C" fn start(host: Host) -> *mut c_void {
    Box::into_raw(Box::new(Engine::start(Arc::new(HostReport(host))))).cast()
}

unsafe extern "C" fn command(engine: *mut c_void, text: *const u8, text_length: usize, data: *const u8, length: usize) {
    // SAFETY: the app passes the handle `start` returned, not yet stopped, and bytes that are valid for this call.
    let (engine, text, data) = unsafe { (&*engine.cast::<Engine>(), bytes(text, text_length), bytes(data, length)) };
    match serde_json::from_slice::<Command>(text) {
        Ok(command) => engine.handle(command, data),
        Err(error) => log::error!("a command the call engine cannot read: {error}"),
    }
}

unsafe extern "C" fn stop(engine: *mut c_void) {
    // SAFETY: the app passes the handle `start` returned, once.
    drop(unsafe { Box::from_raw(engine.cast::<Engine>()) });
}
