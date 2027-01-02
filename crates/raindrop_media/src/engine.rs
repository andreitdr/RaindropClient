//! The engine's threads, and where commands go.

use std::{
    collections::HashMap,
    sync::{
        Arc,
        atomic::{AtomicU64, Ordering},
    },
    time::Duration,
};

use parking_lot::Mutex;
use raindrop_media_api::{Camera, Command, Effect, Event, FeedId, Headers, Join, Left, Lens, Size};
use tokio::{
    runtime::Runtime,
    sync::{Notify, mpsc},
};

#[cfg(not(any(target_os = "ios", target_os = "android")))]
use crate::capture::Captures;
use crate::{
    call::Call,
    journal,
    lane::{Course, Drawn, Lane},
    network::{Network, NetworkHost},
    sound::{self, ShareSounds},
};

/// How long the threads may take to end once the engine stops.
const STOP_TIMEOUT: Duration = Duration::from_secs(2);

/// Where the engine says what happens. Called from any of its threads.
pub trait Report: Send + Sync + 'static {
    fn report(&self, event: Event, data: &[u8]);
}

pub struct Engine {
    runtime: Option<Runtime>,
    commands: mpsc::UnboundedSender<Command>,
    /// Told when the call is to end, for what is under way in it and would be waited for.
    leaving: Arc<Notify>,
    lanes: Arc<Lanes>,
    #[cfg(not(any(target_os = "ios", target_os = "android")))]
    captures: Captures,
}

/// The ways of this device's own pictures, and the numbers of everything that is drawn.
pub struct Lanes {
    report: Arc<dyn Report>,
    open: Mutex<HashMap<Lens, Lane>>,
    /// Where a share's sound goes, while it is sent.
    share_sound: Mutex<Option<ShareSounds>>,
    next: AtomicU64,
}

impl Lanes {
    pub fn new_feed(&self) -> FeedId {
        self.next.fetch_add(1, Ordering::Relaxed)
    }

    fn open(&self, lens: Lens, course: Course) {
        let lane = Lane::open(lens, course, self.report.clone());
        self.open.lock().insert(lens, lane);
    }

    fn close(&self, lens: Lens) {
        self.open.lock().remove(&lens);
    }

    pub fn set_share_sound(&self, sound: Option<ShareSounds>) {
        *self.share_sound.lock() = sound;
    }

    /// `None` while there is none.
    pub fn change_share_sound<T>(&self, change: impl FnOnce(&mut ShareSounds) -> T) -> Option<T> {
        self.share_sound.lock().as_mut().map(change)
    }

    /// Changes what becomes of the pictures, if they are taken.
    pub fn set(&self, lens: Lens, change: impl FnOnce(&mut Course)) {
        if let Some(lane) = self.open.lock().get(&lens) {
            lane.set(change);
        }
    }
}

impl Engine {
    pub fn start(report: Arc<dyn Report>) -> Self {
        journal::write_to(&report);
        let runtime = tokio::runtime::Builder::new_multi_thread()
            .worker_threads(3)
            .thread_name("raindrop-media")
            .enable_all()
            .build()
            .expect("the system starts threads");
        let network = Arc::new(HostNetwork(report.clone()));
        Network::shared().set_host(runtime.handle().id(), Some(network));
        let lanes = Arc::new(Lanes {
            report: report.clone(),
            open: Mutex::default(),
            share_sound: Mutex::default(),
            next: AtomicU64::new(100),
        });
        #[cfg(not(any(target_os = "ios", target_os = "android")))]
        let captures = Captures::new(report.clone());
        let (commands, given) = mpsc::unbounded_channel();
        let leaving = Arc::new(Notify::new());
        let calls = Calls {
            report,
            leaving: leaving.clone(),
            lanes: lanes.clone(),
            call: None,
            drawn: HashMap::new(),
        };
        runtime.spawn(calls.run(given));
        Self {
            runtime: Some(runtime),
            commands,
            leaving,
            lanes,
            #[cfg(not(any(target_os = "ios", target_os = "android")))]
            captures,
        }
    }

    pub fn handle(&self, command: Command, data: &[u8]) {
        let network = Network::shared();
        match command {
            Command::SocketOpened { id } => network.socket_opened(id),
            Command::SocketReceived { id } => network.socket_received(id, data.to_vec()),
            Command::SocketClosed { id, reason } => network.socket_closed(id, reason),
            Command::Responded { id, status, headers } => network.responded(id, status, headers, data.to_vec()),
            Command::RequestFailed { id, reason } => network.request_failed(id, reason),
            // Not after what else there is to do: it would come late.
            Command::Frame { from, size, pixels } => {
                if let Some(lane) = self.lanes.open.lock().get(&from) {
                    lane.take(size, pixels, data);
                }
            }
            Command::Heard => {
                if let Some(sound) = &*self.lanes.share_sound.lock() {
                    sound.take(data);
                }
            }
            command => {
                #[cfg(not(any(target_os = "ios", target_os = "android")))]
                let Some(command) = self.captures.handle(command) else {
                    return;
                };
                let is_end = matches!(command, Command::Leave);
                let _ = self.commands.send(command);
                if is_end {
                    self.leaving.notify_waiters();
                }
            }
        }
    }
}

impl Drop for Engine {
    fn drop(&mut self) {
        // Leaving is the call task's, which ends when nobody can send it anything any more.
        let (closed, _) = mpsc::unbounded_channel();
        self.commands = closed;
        self.leaving.notify_waiters();
        if let Some(runtime) = self.runtime.take() {
            let id = runtime.handle().id();
            // On a thread of its own, since this may be one of the app's own Tokio threads, which must not wait.
            let stopping = std::thread::spawn(move || runtime.shutdown_timeout(STOP_TIMEOUT));
            let _ = stopping.join();
            Network::shared().set_host(id, None);
        }
    }
}

/// Does one thing after the other. Only the end of a call does not wait for its turn.
struct Calls {
    report: Arc<dyn Report>,
    leaving: Arc<Notify>,
    lanes: Arc<Lanes>,
    call: Option<Call>,
    drawn: HashMap<FeedId, Drawn>,
}

impl Calls {
    /// Follows commands until nobody can send any.
    async fn run(mut self, mut commands: mpsc::UnboundedReceiver<Command>) {
        loop {
            let occurrence = async {
                match &mut self.call {
                    Some(call) => call.next().await,
                    None => std::future::pending().await,
                }
            };
            let command = tokio::select! {
                command = commands.recv() => command,
                occurrence = occurrence => {
                    let call = self.call.as_mut().expect("something occurred in it");
                    let leaving = self.leaving.clone();
                    let end = tokio::select! {
                        end = call.handle(occurrence) => end,
                        () = leaving.notified() => None,
                    };
                    if let Some((why, reason)) = end {
                        self.end(why, reason);
                    }
                    continue;
                }
            };
            let Some(command) = command else {
                self.call.take().map(Call::end).unwrap_or_default();
                return;
            };
            let leaving = self.leaving.clone();
            tokio::select! {
                () = self.handle(command) => {}
                () = leaving.notified() => {}
            }
        }
    }

    async fn handle(&mut self, command: Command) {
        match command {
            Command::Join(join) => self.join(join).await,
            Command::Leave => self.end(Left::HungUp, String::new()),
            Command::ListDevices => {
                // The system may take its time over it.
                if let Ok((microphones, speakers)) = tokio::task::spawn_blocking(sound::list).await {
                    self.report.report(Event::Devices { microphones, speakers }, &[]);
                }
            }
            Command::Draw { feed, size, pixels } => {
                let drawn = size.map(|size| Drawn { size, pixels });
                match drawn {
                    Some(drawn) => drop(self.drawn.insert(feed, drawn)),
                    None => drop(self.drawn.remove(&feed)),
                }
                for lens in Lens::ALL {
                    if lens.feed() == feed {
                        self.lanes.set(lens, |course| course.drawn = drawn);
                    }
                }
                if let Some(call) = &mut self.call {
                    call.draw(feed, drawn);
                }
            }
            Command::StartPreview(effect) => self.open(Lens::Preview, effect, None),
            Command::SetEffect { on, effect } => self.lanes.set(on, |course| course.effect = effect),
            Command::StopPreview => self.lanes.close(Lens::Preview),
            command => self.handle_in_call(command).await,
        }
    }

    async fn handle_in_call(&mut self, command: Command) {
        match &command {
            Command::StartCamera(camera) => {
                self.open(Lens::Camera, camera.effect.clone(), Some(Camera::asked(camera.height)));
            }
            Command::StartShare { quality } | Command::SetShareQuality(quality) => {
                let room = (quality.room(), quality.frame_rate);
                self.open(Lens::Screen, Effect::None, Some(room));
            }
            Command::StopCamera => self.lanes.close(Lens::Camera),
            Command::StopShare => self.lanes.close(Lens::Screen),
            _ => {}
        }
        let Some(call) = &mut self.call else {
            return;
        };
        match command {
            Command::SetKey(key) => call.set_key(&key),
            Command::SetMicrophone { on } => call.set_microphone(on).await,
            Command::SetSound(sound) => call.set_sound(&sound),
            Command::Hear(hearing) => call.hear(hearing),
            Command::See(seeing) => call.see(seeing),
            Command::StartCamera(camera) => call.start_camera(&camera).await,
            Command::StopCamera => call.end_camera(None).await,
            Command::StartShare { quality } => call.start_share(quality).await,
            // How it is sent is fixed as it begins, so it begins again. Nobody has to choose the screen for it.
            Command::SetShareQuality(quality) if call.is_sharing() => call.start_share(quality).await,
            Command::StopShare => {
                call.end_share(None).await;
                call.end_share_sound(None).await;
            }
            Command::SetShareSound { on: true } => call.start_share_sound().await,
            Command::SetShareSound { on: false } => call.end_share_sound(None).await,
            Command::SplitShareSound(may) => call.split_share_sound(may).await,
            _ => {}
        }
    }

    /// Lets pictures from this lens in, or changes what becomes of them.
    fn open(&self, lens: Lens, effect: Effect, fit: Option<(Size, u32)>) {
        let (room, frame_rate) = fit.unzip();
        let drawn = self.drawn.get(&lens.feed()).copied();
        if self.lanes.open.lock().contains_key(&lens) {
            self.lanes.set(lens, |course| {
                (course.room, course.frame_rate, course.effect) = (room, frame_rate, effect);
            });
            return;
        }
        self.lanes.open(
            lens,
            Course {
                to: None,
                room,
                frame_rate,
                effect,
                drawn,
            },
        );
    }

    async fn join(&mut self, join: Join) {
        self.call.take().map(Call::end).unwrap_or_default();
        self.report.report(Event::Joining { id: join.id }, &[]);
        match Call::join(join, self.report.clone(), self.lanes.clone()).await {
            Ok(mut call) => {
                for (feed, drawn) in &self.drawn {
                    call.draw(*feed, Some(*drawn));
                }
                self.call = Some(call);
                self.report.report(Event::Joined, &[]);
            }
            Err(error) => {
                let reason = error.to_string();
                self.report.report(
                    Event::Left {
                        why: Left::Lost,
                        reason,
                    },
                    &[],
                );
            }
        }
    }

    fn end(&mut self, why: Left, reason: String) {
        self.lanes.close(Lens::Camera);
        self.lanes.close(Lens::Screen);
        self.call.take().map(Call::end).unwrap_or_default();
        self.report.report(Event::Left { why, reason }, &[]);
    }
}

struct HostNetwork(Arc<dyn Report>);

impl NetworkHost for HostNetwork {
    fn open_socket(&self, id: u64, url: String, headers: Headers) {
        self.0.report(Event::OpenSocket { id, url, headers }, &[]);
    }

    fn send(&self, id: u64, frame: Vec<u8>) {
        self.0.report(Event::SendFrame { id }, &frame);
    }

    fn close_socket(&self, id: u64) {
        self.0.report(Event::CloseSocket { id }, &[]);
    }

    fn request(&self, id: u64, post: bool, url: String, headers: Headers, body: Option<Vec<u8>>) {
        let event = Event::Request { id, post, url, headers };
        self.0.report(event, &body.unwrap_or_default());
    }
}
