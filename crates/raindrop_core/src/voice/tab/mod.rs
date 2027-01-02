//! One tab of a browser, its picture and its sound. No system can take a tab out of its browser, but browsers made from
//! Chromium can: a page may ask for one, and the person chooses it in a window of the browser's own. So this opens a page
//! of Raindrop's in that browser, which hands over what it gets.
//!
//! The page comes from this program and is only there while a tab is shared. Nobody but this computer reaches it, its
//! address cannot be guessed, and each of its two sockets is opened once.

use std::{
    net::Ipv4Addr,
    sync::{
        Arc,
        atomic::{AtomicBool, Ordering::Relaxed},
    },
    time::Duration,
};

use async_trait::async_trait;
use futures_util::{SinkExt, StreamExt};
use parking_lot::Mutex;
use raindrop_media_api::{Pixels, Size};
use serde::{Deserialize, Serialize};
use tokio::{
    io::{AsyncReadExt, AsyncWriteExt},
    net::{TcpListener, TcpStream},
    sync::watch,
    task::{AbortHandle, JoinSet},
    time::{sleep, timeout},
};
use tokio_tungstenite::{
    WebSocketStream, accept_async_with_config,
    tungstenite::{Message, protocol::WebSocketConfig},
};
use uuid::Uuid;

use super::capture::{
    CameraDevice, CameraWanted, Capture, Film, NoSound, Program, ScreenSource, ScreenStarted, ScreenWanted,
    ScreensError, ShareSound,
};

/// What the id of a shared tab begins with. The browser follows, as [`Browsers`] knows it.
pub const TAB: &str = "tab ";

const PAGE: &str = include_str!("page.html");

/// How long a browser may take to start and to open the page.
const TO_OPEN: Duration = Duration::from_secs(30);

/// How long the person may take to choose.
const TO_CHOOSE: Duration = Duration::from_secs(180);

/// How long whoever connects may take to say what they want.
const TO_ASK: Duration = Duration::from_secs(5);

/// A request is longer than this only when it is not from the page.
const LONGEST_REQUEST: usize = 8 * 1024;

/// More than the largest picture that the page is asked for.
const LONGEST_MESSAGE: usize = 32 * 1024 * 1024;

/// Opens pages in the person's browsers.
pub trait Browsers: Send + Sync {
    fn open(&self, browser: &str, url: &str) -> Result<(), String>;
}

/// Where there are none, and in tests.
pub struct NoBrowsers;

impl Browsers for NoBrowsers {
    fn open(&self, _: &str, _: &str) -> Result<(), String> {
        Err("there is no browser".into())
    }
}

/// Cameras, screens and windows as the system gives them, and tabs beside them.
pub(super) struct WithTabs {
    system: Arc<dyn Capture>,
    browsers: Arc<dyn Browsers>,
    tab: Mutex<Option<Tab>>,
}

impl WithTabs {
    pub fn new(system: Arc<dyn Capture>, browsers: Arc<dyn Browsers>) -> Self {
        Self {
            system,
            browsers,
            tab: Mutex::default(),
        }
    }
}

#[async_trait]
impl Capture for WithTabs {
    fn load_engine(&self) {
        self.system.load_engine();
    }

    async fn cameras(&self) -> Vec<CameraDevice> {
        self.system.cameras().await
    }

    async fn start_camera(&self, wanted: CameraWanted, film: Film) -> Result<(), String> {
        self.system.start_camera(wanted, film).await
    }

    async fn stop_camera(&self) {
        self.system.stop_camera().await;
    }

    async fn screens(&self) -> Result<Vec<ScreenSource>, ScreensError> {
        self.system.screens().await
    }

    async fn prepare_screen(&self, id: Option<&str>, with_sound: bool) -> Result<bool, String> {
        self.tab.lock().take();
        let Some(browser) = id.and_then(|id| id.strip_prefix(TAB)) else {
            return self.system.prepare_screen(id, with_sound).await;
        };
        let tab = Tab::serve().await.map_err(|error| error.to_string())?;
        self.browsers.open(browser, &tab.address)?;
        let is_chosen = tab.is_chosen().await?;
        *self.tab.lock() = is_chosen.then_some(tab);
        Ok(is_chosen)
    }

    async fn start_screen(&self, wanted: ScreenWanted, film: Film) -> Result<ScreenStarted, String> {
        let is_tab = wanted.id.as_ref().is_some_and(|id| id.starts_with(TAB));
        if is_tab {
            let tab = self.tab.lock();
            return tab.as_ref().ok_or("it is no longer shared")?.start(&wanted, film);
        }
        self.system.start_screen(wanted, film).await
    }

    async fn set_screen_sound(&self, sound: Option<ShareSound>) -> bool {
        if let Some(tab) = &*self.tab.lock() {
            return tab.set_sound(sound.is_some());
        }
        self.system.set_screen_sound(sound).await
    }

    fn no_sound(&self) -> Option<NoSound> {
        self.system.no_sound()
    }

    async fn playing(&self) -> Vec<Program> {
        self.system.playing().await
    }

    async fn stop_screen(&self) {
        self.tab.lock().take();
        self.system.stop_screen().await;
    }

    async fn begin_sound(&self, is_loud: bool) -> bool {
        self.system.begin_sound(is_loud).await
    }

    fn set_loud(&self, is_loud: bool) {
        self.system.set_loud(is_loud);
    }

    fn end_sound(&self) {
        self.system.end_sound();
    }
}

/// What the page is asked for.
#[derive(Clone, Copy, Debug, PartialEq, Serialize)]
struct Asked {
    sound: bool,
    width: u32,
    height: u32,
    rate: u32,
}

/// What the page says once a tab was chosen.
#[derive(Clone, Copy, Debug, PartialEq, Deserialize)]
struct Chosen {
    /// Whether the browser lets its sound be heard.
    sound: bool,
}

#[derive(Clone, Copy, Debug, PartialEq)]
enum Stage {
    /// The browser is still to open the page.
    Opening,
    /// The person is still to choose.
    Choosing,
    Shared(Chosen),
    Over,
}

/// The page, for as long as this is kept. Then it says that the share is over.
struct Tab {
    address: String,
    shared: Arc<Shared>,
    serving: AbortHandle,
}

struct Shared {
    /// What comes after the address, which nobody else knows.
    secret: String,
    host: String,
    asked: watch::Sender<Asked>,
    stage: watch::Sender<Stage>,
    film: Mutex<Option<Arc<Film>>>,
    has_pictures: AtomicBool,
    has_sound: AtomicBool,
}

impl Drop for Tab {
    fn drop(&mut self) {
        // Whoever let go of it knows that it is over.
        self.shared.film.lock().take();
        self.serving.abort();
    }
}

impl Tab {
    async fn serve() -> std::io::Result<Self> {
        let listener = TcpListener::bind((Ipv4Addr::LOCALHOST, 0)).await?;
        let host = format!("127.0.0.1:{}", listener.local_addr()?.port());
        let shared = Arc::new(Shared {
            secret: Uuid::new_v4().simple().to_string(),
            host,
            asked: watch::Sender::new(Asked {
                sound: false,
                width: 1920,
                height: 1080,
                rate: 30,
            }),
            stage: watch::Sender::new(Stage::Opening),
            film: Mutex::default(),
            has_pictures: AtomicBool::default(),
            has_sound: AtomicBool::default(),
        });
        let address = format!("http://{}/{}", shared.host, shared.secret);
        let serving = shared.clone();
        let serving = tokio::spawn(async move {
            // Ends them all with itself.
            let mut connections = JoinSet::new();
            loop {
                tokio::select! {
                    connected = listener.accept() => match connected {
                        Ok((stream, _)) => drop(connections.spawn(serving.clone().answer(stream))),
                        // Too many files are open, which passes.
                        Err(_) => sleep(Duration::from_millis(100)).await,
                    },
                    Some(_) = connections.join_next() => {}
                }
            }
        });
        Ok(Self {
            address,
            shared,
            serving: serving.abort_handle(),
        })
    }

    /// Waits for the person. `false` when they would rather not.
    async fn is_chosen(&self) -> Result<bool, String> {
        let mut stage = self.shared.stage.subscribe();
        let opened = timeout(TO_OPEN, stage.wait_for(|stage| *stage != Stage::Opening)).await;
        opened
            .map_err(|_| "the browser did not open Raindrop's page")?
            .map_err(|error| error.to_string())?;
        let chosen = stage.wait_for(|stage| matches!(stage, Stage::Shared(_) | Stage::Over));
        let chosen = timeout(TO_CHOOSE, chosen).await;
        Ok(chosen.is_ok_and(|stage| stage.is_ok_and(|stage| *stage != Stage::Over)))
    }

    /// Also when it is shared already, and something about it is to be another.
    fn start(&self, wanted: &ScreenWanted, film: Film) -> Result<ScreenStarted, String> {
        *self.shared.film.lock() = Some(Arc::new(film));
        // Ended between the two: whoever ends it after this finds the film.
        let Stage::Shared(chosen) = *self.shared.stage.borrow() else {
            return Err("it is no longer shared".into());
        };
        let has_sound = wanted.sound.is_some() && chosen.sound;
        self.shared.asked.send_replace(Asked {
            sound: has_sound,
            width: wanted.size.width,
            height: wanted.size.height,
            rate: wanted.frame_rate,
        });
        Ok(ScreenStarted {
            has_sound,
            no_sound: (!chosen.sound).then_some(NoSound::TabIsSilent),
        })
    }

    fn set_sound(&self, on: bool) -> bool {
        let Stage::Shared(chosen) = *self.shared.stage.borrow() else {
            return false;
        };
        let has_sound = on && chosen.sound;
        self.shared.asked.send_modify(|asked| asked.sound = has_sound);
        has_sound
    }
}

/// What a browser asks for, as far as it matters here.
#[derive(Debug, Default, PartialEq)]
struct Request {
    path: String,
    host: String,
    origin: String,
}

impl Request {
    /// `None` until all of it is there.
    fn read(head: &[u8]) -> Option<Self> {
        let end = head.windows(4).position(|end| end == b"\r\n\r\n")?;
        let head = String::from_utf8_lossy(&head[..end]);
        let mut lines = head.split("\r\n");
        let path = lines.next()?.strip_prefix("GET ")?.split(' ').next()?.to_owned();
        let mut request = Self {
            path,
            ..Self::default()
        };
        for (name, value) in lines.filter_map(|line| line.split_once(':')) {
            let value = value.trim().to_owned();
            match name.to_ascii_lowercase().as_str() {
                "host" => request.host = value,
                "origin" => request.origin = value,
                _ => {}
            }
        }
        Some(request)
    }
}

impl Shared {
    async fn answer(self: Arc<Self>, mut stream: TcpStream) {
        let Ok(Some((request, length))) = timeout(TO_ASK, peek(&stream)).await else {
            return;
        };
        // A page of somebody else's can reach this address too, by a name of its own or from where it is.
        let is_own = request.host == self.host;
        let is_from_page = request.origin == format!("http://{}", self.host);
        let asked = request
            .path
            .strip_prefix('/')
            .and_then(|path| path.strip_prefix(&self.secret));
        match asked {
            Some("") if is_own => self.hand_out(&mut stream, length).await,
            Some("/pictures") if is_own && is_from_page && !self.has_pictures.swap(true, Relaxed) => {
                if let Some(socket) = accept(stream).await {
                    self.take_pictures(socket).await;
                }
            }
            Some("/sound") if is_own && is_from_page && !self.has_sound.swap(true, Relaxed) => {
                if let Some(socket) = accept(stream).await {
                    self.take_sound(socket).await;
                }
            }
            _ => {
                read_away(&mut stream, length).await;
                let _ = stream
                    .write_all(b"HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n")
                    .await;
            }
        }
    }

    async fn hand_out(&self, stream: &mut TcpStream, length: usize) {
        read_away(stream, length).await;
        let nonce = Uuid::new_v4().simple().to_string();
        let page = PAGE.replace("{nonce}", &nonce);
        let head = format!(
            "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: {}\r\nConnection: close\r\n\
             Cache-Control: no-store\r\nReferrer-Policy: no-referrer\r\nX-Content-Type-Options: nosniff\r\n\
             Cross-Origin-Opener-Policy: same-origin\r\nPermissions-Policy: display-capture=(self)\r\n\
             Content-Security-Policy: default-src 'none'; script-src 'nonce-{nonce}'; style-src 'nonce-{nonce}'; \
             img-src data:; connect-src ws://{}; base-uri 'none'; form-action 'none'; frame-ancestors 'none'\r\n\r\n",
            page.len(),
            self.host,
        );
        if stream.write_all(head.as_bytes()).await.is_ok() {
            let _ = stream.write_all(page.as_bytes()).await;
            let _ = stream.shutdown().await;
        }
    }

    /// Goes on for as long as the page is open.
    async fn take_pictures(&self, mut socket: WebSocketStream<TcpStream>) {
        self.stage.send_replace(Stage::Choosing);
        let mut asked = self.asked.subscribe();
        asked.mark_changed();
        loop {
            tokio::select! {
                Ok(()) = asked.changed() => {
                    let wanted = *asked.borrow_and_update();
                    let wanted = serde_json::to_string(&wanted).expect("numbers can be written");
                    if socket.send(Message::text(wanted)).await.is_err() {
                        break;
                    }
                }
                said = socket.next() => match said {
                    Some(Ok(Message::Binary(picture))) => self.take(&picture),
                    Some(Ok(Message::Text(chosen))) => {
                        if let Ok(chosen) = serde_json::from_str(&chosen) {
                            self.stage.send_replace(Stage::Shared(chosen));
                        }
                    }
                    Some(Ok(Message::Close(_)) | Err(_)) | None => break,
                    Some(Ok(_)) => {}
                },
            }
        }
        self.stage.send_replace(Stage::Over);
        let film = self.film.lock().take();
        if let Some(film) = film {
            film.ended();
        }
    }

    /// How large it is and how it is written, in four bytes each and four more that are empty, and then its pixels.
    fn take(&self, picture: &[u8]) {
        let Some((head, bytes)) = picture.split_first_chunk::<16>() else {
            return;
        };
        let number = |at: usize| u32::from_le_bytes([head[at], head[at + 1], head[at + 2], head[at + 3]]);
        let size = Size {
            width: number(0),
            height: number(4),
        };
        let pixels = match number(8) {
            0 => Pixels::Nv12,
            1 => Pixels::I420,
            2 => Pixels::Rgba,
            _ => Pixels::Bgra,
        };
        let is_right = (2..=8192).contains(&size.width) && (2..=8192).contains(&size.height);
        let film = self.film.lock().clone();
        if let Some(film) = film
            && is_right
            && pixels.length(size) == bytes.len()
        {
            film.take(size, pixels, bytes);
        }
    }

    async fn take_sound(&self, mut socket: WebSocketStream<TcpStream>) {
        // 10 ms of two channels with 16 bits each.
        const PIECE: usize = raindrop_media_api::SOUND_RATE as usize / 100 * 4;
        let mut rest = Vec::new();
        while let Some(Ok(said)) = socket.next().await {
            let Message::Binary(samples) = said else {
                continue;
            };
            // What was on its way when it was turned off.
            if !self.asked.borrow().sound {
                rest.clear();
                continue;
            }
            rest.extend_from_slice(&samples);
            let film = self.film.lock().clone();
            let (pieces, _) = rest.as_chunks::<PIECE>();
            if let Some(film) = film {
                for piece in pieces {
                    film.hear(piece);
                }
            }
            rest.drain(..rest.len() / PIECE * PIECE);
        }
    }
}

/// Without that the connection ends as if something had gone wrong, and the browser shows nothing.
async fn read_away(stream: &mut TcpStream, length: usize) {
    let _ = stream.read_exact(&mut vec![0; length]).await;
}

/// What is asked for, and how long that is. It stays there to be read.
async fn peek(stream: &TcpStream) -> Option<(Request, usize)> {
    let mut head = vec![0; LONGEST_REQUEST];
    loop {
        let length = stream.peek(&mut head).await.ok().filter(|length| *length > 0)?;
        if let Some(request) = Request::read(&head[..length]) {
            return Some((request, length));
        }
        if length == head.len() {
            return None;
        }
        // What is there already is there at once, however often it is looked at.
        sleep(Duration::from_millis(5)).await;
    }
}

async fn accept(stream: TcpStream) -> Option<WebSocketStream<TcpStream>> {
    let _ = stream.set_nodelay(true);
    let limits = WebSocketConfig::default()
        .max_message_size(Some(LONGEST_MESSAGE))
        .max_frame_size(Some(LONGEST_MESSAGE));
    accept_async_with_config(stream, Some(limits)).await.ok()
}

#[cfg(test)]
mod tests;
