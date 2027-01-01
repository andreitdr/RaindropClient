//! LiveKit's sockets, opened by the app.
//!
//! The engine never opens a connection to a server itself: it asks the app, whose own TLS check (the system's
//! trust first, then the pinned certificate) is then the only one there is. Media goes over WebRTC, whose
//! certificates LiveKit's signalling vouches for.

use std::{
    collections::HashMap,
    sync::{
        Arc, OnceLock,
        atomic::{AtomicU64, Ordering},
    },
    time::Duration,
};

use livekit_net::{
    Header, HttpClient, HttpMethod, HttpResponse, TransportError, WsClient, WsConnectResult, WsConnection,
};
use parking_lot::Mutex;
use tokio::{
    runtime,
    sync::{Mutex as AsyncMutex, mpsc, oneshot},
};

pub use raindrop_media_api::Headers;

/// How long a request that is not a socket may take.
const REQUEST_TIMEOUT: Duration = Duration::from_secs(10);

/// What the app does for the engine. Every call returns at once; the outcome comes back through [`Network`].
pub trait NetworkHost: Send + Sync + 'static {
    fn open_socket(&self, id: u64, url: String, headers: Headers);
    fn send(&self, id: u64, frame: Vec<u8>);
    fn close_socket(&self, id: u64);
    fn request(&self, id: u64, post: bool, url: String, headers: Headers, body: Option<Vec<u8>>);
}

type Opened = oneshot::Sender<Result<(), String>>;
type Response = Result<HttpResponse, TransportError>;

struct Socket {
    /// Taken when the app says how opening went.
    opened: Option<Opened>,
    frames: mpsc::UnboundedSender<Vec<u8>>,
}

/// The sockets and requests under way. LiveKit takes one transport for the whole process, so this is one too.
#[derive(Default)]
pub struct Network {
    /// Whoever opens the sockets that are asked for on a runtime. Each engine has one of its own.
    hosts: Mutex<HashMap<runtime::Id, Arc<dyn NetworkHost>>>,
    next: AtomicU64,
    sockets: Mutex<HashMap<u64, Socket>>,
    requests: Mutex<HashMap<u64, oneshot::Sender<Response>>>,
}

impl Network {
    /// The process's network, registered with LiveKit the first time.
    pub fn shared() -> &'static Arc<Self> {
        static SHARED: OnceLock<Arc<Network>> = OnceLock::new();
        SHARED.get_or_init(|| {
            let network = Arc::new(Self::default());
            livekit_net::set_ws_client(network.clone());
            livekit_net::set_http_client(network.clone());
            network
        })
    }

    /// Has `host` open the sockets that are asked for on `runtime`. `None` once nobody does any more.
    pub fn set_host(&self, runtime: runtime::Id, host: Option<Arc<dyn NetworkHost>>) {
        let mut hosts = self.hosts.lock();
        match host {
            Some(host) => hosts.insert(runtime, host),
            None => hosts.remove(&runtime),
        };
    }

    pub fn socket_opened(&self, id: u64) {
        if let Some(opened) = self.sockets.lock().get_mut(&id).and_then(|socket| socket.opened.take()) {
            let _ = opened.send(Ok(()));
        }
    }

    pub fn socket_received(&self, id: u64, frame: Vec<u8>) {
        if let Some(socket) = self.sockets.lock().get(&id) {
            let _ = socket.frames.send(frame);
        }
    }

    /// The socket is gone, or never opened. What it delivered before can still be read.
    pub fn socket_closed(&self, id: u64, reason: String) {
        let socket = self.sockets.lock().remove(&id);
        if let Some(opened) = socket.and_then(|socket| socket.opened) {
            let _ = opened.send(Err(reason));
        }
    }

    pub fn responded(&self, id: u64, status: u16, headers: Headers, body: Vec<u8>) {
        let headers = headers
            .into_iter()
            .map(|(name, value)| Header { name, value })
            .collect();
        self.answer(id, Ok(HttpResponse { status, headers, body }));
    }

    pub fn request_failed(&self, id: u64, reason: String) {
        self.answer(id, Err(TransportError::Connection(reason)));
    }

    fn answer(&self, id: u64, response: Response) {
        if let Some(waiting) = self.requests.lock().remove(&id) {
            let _ = waiting.send(response);
        }
    }

    fn host(&self) -> Result<Arc<dyn NetworkHost>, TransportError> {
        self.hosts
            .lock()
            .get(&runtime::Handle::current().id())
            .cloned()
            .ok_or_else(|| TransportError::Other("nobody opens sockets for the call engine".into()))
    }

    fn new_id(&self) -> u64 {
        self.next.fetch_add(1, Ordering::Relaxed)
    }
}

#[async_trait::async_trait]
impl WsClient for Network {
    async fn connect(
        &self,
        url: String,
        headers: Vec<Header>,
        timeout_ms: u64,
    ) -> Result<WsConnectResult, TransportError> {
        let host = self.host()?;
        let id = self.new_id();
        let (opened, outcome) = oneshot::channel();
        let (frames, received) = mpsc::unbounded_channel();
        let socket = Socket {
            opened: Some(opened),
            frames,
        };
        self.sockets.lock().insert(id, socket);
        // From here on, giving up closes it: LiveKit drops this future when it stops waiting.
        let connection = Connection {
            id,
            host: host.clone(),
            received: AsyncMutex::new(received),
        };
        host.open_socket(id, url, pairs(headers));
        match tokio::time::timeout(Duration::from_millis(timeout_ms), outcome).await {
            Ok(Ok(Ok(()))) => Ok(WsConnectResult {
                connection: Arc::new(connection),
            }),
            Ok(Ok(Err(reason))) => Err(TransportError::Connection(reason)),
            Ok(Err(_)) => Err(TransportError::Closed),
            Err(_) => Err(TransportError::Timeout),
        }
    }
}

#[async_trait::async_trait]
impl HttpClient for Network {
    async fn request(
        &self,
        method: HttpMethod,
        url: String,
        headers: Vec<Header>,
        body: Option<Vec<u8>>,
    ) -> Result<HttpResponse, TransportError> {
        let host = self.host()?;
        let id = self.new_id();
        let (answer, response) = oneshot::channel();
        self.requests.lock().insert(id, answer);
        host.request(id, method == HttpMethod::Post, url, pairs(headers), body);
        let response = tokio::time::timeout(REQUEST_TIMEOUT, response).await;
        self.requests.lock().remove(&id);
        match response {
            Ok(Ok(response)) => response,
            Ok(Err(_)) => Err(TransportError::Closed),
            Err(_) => Err(TransportError::Timeout),
        }
    }
}

struct Connection {
    id: u64,
    host: Arc<dyn NetworkHost>,
    received: AsyncMutex<mpsc::UnboundedReceiver<Vec<u8>>>,
}

impl Connection {
    fn is_open(&self) -> bool {
        Network::shared().sockets.lock().contains_key(&self.id)
    }

    fn end(&self) {
        if Network::shared().sockets.lock().remove(&self.id).is_some() {
            self.host.close_socket(self.id);
        }
    }
}

#[async_trait::async_trait]
impl WsConnection for Connection {
    async fn send(&self, frame: Vec<u8>) -> Result<(), TransportError> {
        if !self.is_open() {
            return Err(TransportError::Closed);
        }
        self.host.send(self.id, frame);
        Ok(())
    }

    async fn recv(&self) -> Result<Option<Vec<u8>>, TransportError> {
        Ok(self.received.lock().await.recv().await)
    }

    async fn close(&self) {
        self.end();
    }
}

impl Drop for Connection {
    fn drop(&mut self) {
        self.end();
    }
}

fn pairs(headers: Vec<Header>) -> Headers {
    headers.into_iter().map(|header| (header.name, header.value)).collect()
}
