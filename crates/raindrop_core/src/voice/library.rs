//! The call engine, and the connections it asks for.
//!
//! LiveKit brings one cryptography library and the encrypted store another, and on Windows, Linux and Android the
//! two corrupt each other's memory in one binary (livekit/rust-sdks#1187). There the engine is a library of its
//! own, loaded when the first call starts and never unloaded. Apple's store uses the system's cryptography, so
//! the engine is simply linked in.

use std::{collections::HashMap, ffi::c_void, sync::Arc};

use parking_lot::{Mutex, RwLock};
use raindrop_media_api::{Command, Event, Headers, Host, Library, LogLevel, VERSION, bytes};
use tokio::runtime::Handle;

use super::engine::{Engine, EngineError, Says};
use crate::net::{Pinner, Socket, SocketEvent, open_socket};

/// A running call engine. Dropping it ends its call and waits for its threads, up to two seconds.
pub struct MediaEngine {
    link: Arc<Link>,
    /// What the engine passes back with every event. Freed only once it has stopped.
    host: *mut Receiver,
}

// SAFETY: `host` is only read by the engine's threads, and only freed in `drop`.
unsafe impl Send for MediaEngine {}
unsafe impl Sync for MediaEngine {}

/// The way to the engine, for as long as it runs.
struct Link {
    library: &'static Library,
    engine: RwLock<Option<EngineHandle>>,
}

struct EngineHandle(*mut c_void);

// SAFETY: the engine takes commands from any thread.
unsafe impl Send for EngineHandle {}
unsafe impl Sync for EngineHandle {}

struct Receiver {
    link: Arc<Link>,
    runtime: Handle,
    /// Who the call's server has to be. `None` between calls, when nothing is to be reached.
    pinner: Mutex<Option<Arc<Pinner>>>,
    sockets: Arc<Mutex<HashMap<u64, Socket>>>,
    says: Says,
}

impl MediaEngine {
    /// Must be called within a Tokio runtime.
    ///
    /// `says` is called from the engine's threads. It hears nothing about connections: those are opened here, with the
    /// same check as every other one to that server.
    pub fn start(says: Says) -> Result<Self, EngineError> {
        let library = load()?;
        if library.version != VERSION {
            return Err(EngineError::WrongVersion);
        }
        let link = Arc::new(Link {
            library,
            engine: RwLock::new(None),
        });
        let host = Box::into_raw(Box::new(Receiver {
            link: link.clone(),
            runtime: Handle::current(),
            pinner: Mutex::default(),
            sockets: Arc::default(),
            says,
        }));
        // SAFETY: `receive` takes this context, from any thread, until `stop` has returned.
        let engine = unsafe {
            (library.start)(Host {
                context: host.cast_const().cast(),
                on_event: receive,
            })
        };
        *link.engine.write() = Some(EngineHandle(engine));
        Ok(Self { link, host })
    }
}

impl Engine for MediaEngine {
    fn say(&self, command: &Command, data: &[u8]) {
        self.link.send(command, data);
    }

    fn reach(&self, server: Option<Arc<Pinner>>) {
        // SAFETY: only `drop` frees it.
        *unsafe { &*self.host }.pinner.lock() = server;
    }
}

impl Drop for MediaEngine {
    fn drop(&mut self) {
        let engine = self.link.engine.write().take();
        if let Some(EngineHandle(engine)) = engine {
            // SAFETY: nobody else can reach the handle any more, and the lock waited for whoever was using it.
            unsafe { (self.link.library.stop)(engine) };
        }
        // SAFETY: made by `Box::into_raw` in `start`, and the engine no longer calls anybody.
        drop(unsafe { Box::from_raw(self.host) });
    }
}

impl Link {
    fn send(&self, command: &Command, data: &[u8]) {
        let text = serde_json::to_vec(command).expect("a command is always JSON");
        if let Some(EngineHandle(engine)) = &*self.engine.read() {
            // SAFETY: the handle is valid until `drop` takes it, which waits for this lock.
            unsafe { (self.library.command)(*engine, text.as_ptr(), text.len(), data.as_ptr(), data.len()) }
        }
    }
}

unsafe extern "C" fn receive(
    context: *const c_void,
    text: *const u8,
    text_length: usize,
    data: *const u8,
    length: usize,
) {
    // SAFETY: the engine passes the context it was started with, and bytes that are valid during this call.
    let (receiver, text, data) = unsafe {
        (
            &*context.cast::<Receiver>(),
            bytes(text, text_length),
            bytes(data, length),
        )
    };
    match serde_json::from_slice(text) {
        Ok(event) => receiver.receive(event, data),
        Err(error) => log::error!("the call engine said something unreadable: {error}"),
    }
}

impl Receiver {
    fn receive(&self, event: Event, data: &[u8]) {
        match event {
            Event::OpenSocket { id, url, headers } => self.open(id, url, headers),
            Event::SendFrame { id } => {
                if let Some(socket) = self.sockets.lock().get(&id) {
                    socket.send(data.to_vec());
                }
            }
            Event::CloseSocket { id } => {
                self.sockets.lock().remove(&id);
            }
            Event::Request { id, url, headers, .. } => self.request(id, url, headers),
            // Linked in, it writes to the log that this would. What comes here did so before the app had one, and would
            // come back for ever.
            Event::Log { .. } if cfg!(feature = "linked-media") => {}
            Event::Log { level, of, line } => {
                let level = match level {
                    LogLevel::Error => log::Level::Error,
                    LogLevel::Warning => log::Level::Warn,
                    LogLevel::Info => log::Level::Info,
                    LogLevel::Debug => log::Level::Debug,
                };
                log::log!(target: &of, level, "{line}");
            }
            event => (self.says)(event, data),
        }
    }

    fn open(&self, id: u64, url: String, headers: Headers) {
        let (link, sockets) = (self.link.clone(), self.sockets.clone());
        let Some(pinner) = self.pinner.lock().clone() else {
            let reason = "there is no call".into();
            return link.send(&Command::SocketClosed { id, reason }, &[]);
        };
        self.runtime.spawn(async move {
            let events = {
                let (link, sockets) = (link.clone(), sockets.clone());
                move |event| match event {
                    SocketEvent::Received(frame) => link.send(&Command::SocketReceived { id }, &frame),
                    SocketEvent::Closed(reason) => {
                        sockets.lock().remove(&id);
                        link.send(&Command::SocketClosed { id, reason }, &[]);
                    }
                }
            };
            match open_socket(&pinner, &url, headers, events).await {
                Ok(socket) => {
                    sockets.lock().insert(id, socket);
                    link.send(&Command::SocketOpened { id }, &[]);
                }
                Err(reason) => link.send(&Command::SocketClosed { id, reason }, &[]),
            }
        });
    }

    /// LiveKit only asks for something over HTTP to learn why a socket was refused.
    fn request(&self, id: u64, url: String, headers: Headers) {
        let link = self.link.clone();
        let Some(pinner) = self.pinner.lock().clone() else {
            let reason = "there is no call".into();
            return link.send(&Command::RequestFailed { id, reason }, &[]);
        };
        self.runtime.spawn(async move {
            match crate::net::get(&pinner, &url, headers).await {
                Ok(response) => {
                    let command = Command::Responded {
                        id,
                        status: response.status,
                        headers: response.headers,
                    };
                    link.send(&command, &response.body);
                }
                Err(reason) => link.send(&Command::RequestFailed { id, reason }, &[]),
            }
        });
    }
}

#[cfg(feature = "linked-media")]
fn load() -> Result<&'static Library, EngineError> {
    // SAFETY: the function returns a static.
    Ok(unsafe { &*raindrop_media::library::raindrop_media() })
}

#[cfg(not(feature = "linked-media"))]
fn load() -> Result<&'static Library, EngineError> {
    use std::{path::PathBuf, sync::OnceLock};

    use raindrop_media_api::{ENTRY, Entry};

    static LOADED: OnceLock<Result<&'static Library, EngineError>> = OnceLock::new();

    /// Beside the program, never wherever the system would look: a library with this name elsewhere is not ours.
    /// Android has unpacked it already, and knows it by its name alone.
    fn paths() -> Vec<PathBuf> {
        let name = libloading::library_filename("raindrop_media");
        if cfg!(target_os = "android") {
            return vec![name.into()];
        }
        let program = std::env::current_exe().unwrap_or_default();
        let folder = program.parent().map(PathBuf::from).unwrap_or_default();
        vec![folder.join(&name), folder.join("../lib").join(&name)]
    }

    LOADED
        .get_or_init(|| {
            let mut reason = String::from("the call engine is missing");
            for path in paths() {
                // SAFETY: the library is ours, and its only start-up code is LiveKit's.
                let library = match unsafe { libloading::Library::new(&path) } {
                    Ok(library) => library,
                    Err(error) => {
                        reason = error.to_string();
                        continue;
                    }
                };
                // SAFETY: the entry point has this type in every version, and returns a static of a library that is
                // never unloaded.
                return match unsafe { library.get::<Entry>(ENTRY) } {
                    Ok(entry) => {
                        let table = unsafe { &*entry() };
                        std::mem::forget(library);
                        Ok(table)
                    }
                    Err(error) => Err(EngineError::NotLoaded(error.to_string())),
                };
            }
            Err(EngineError::NotLoaded(reason))
        })
        .clone()
}
