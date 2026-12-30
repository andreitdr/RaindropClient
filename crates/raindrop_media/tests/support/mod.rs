//! A throwaway LiveKit server for a test, and tokens for it.

use std::{
    collections::HashMap,
    net::{TcpListener, TcpStream},
    process::{Child, Command, Stdio},
    sync::Arc,
    time::{Duration, Instant},
};

use futures_util::{SinkExt, StreamExt};
use parking_lot::Mutex;
use raindrop_media::network::{Headers, Network, NetworkHost};
use tokio::{runtime::Handle, sync::mpsc};
use tokio_tungstenite::tungstenite::{Message, client::IntoClientRequest, http::HeaderName};

const KEY: &str = "devkey";
const SECRET: &str = "a-secret-only-this-throwaway-test-server-knows";

pub struct MediaServer {
    process: Child,
    port: u16,
}

impl MediaServer {
    /// Starts one, or `None` where `livekit-server` is not installed (the test then skips).
    pub fn start() -> Option<Self> {
        let [port, tcp, udp] = free_ports();
        let config = format!(
            "port: {port}\nbind_addresses: [127.0.0.1]\nrtc:\n  tcp_port: {tcp}\n  udp_port: {udp}\n  use_external_ip: false\n  \
             node_ip: 127.0.0.1\n  enable_loopback_candidate: true\nkeys:\n  {KEY}: {SECRET}\nlogging:\n  level: warn\n"
        );
        let process = Command::new("livekit-server")
            .env("LIVEKIT_CONFIG", config)
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .spawn()
            .ok()?;
        let server = Self { process, port };
        let deadline = Instant::now() + Duration::from_secs(10);
        while TcpStream::connect(("127.0.0.1", port)).is_err() {
            assert!(Instant::now() < deadline, "livekit-server did not start listening");
            std::thread::sleep(Duration::from_millis(50));
        }
        Some(server)
    }

    pub fn url(&self) -> String {
        format!("ws://127.0.0.1:{}", self.port)
    }

    pub fn token(&self, room: &str, identity: &str) -> String {
        livekit_api::access_token::AccessToken::with_api_key(KEY, SECRET)
            .with_identity(identity)
            .with_grants(livekit_api::access_token::VideoGrants {
                room_join: true,
                room: room.to_owned(),
                ..Default::default()
            })
            .to_jwt()
            .expect("a token")
    }
}

impl Drop for MediaServer {
    fn drop(&mut self) {
        let _ = self.process.kill();
        let _ = self.process.wait();
    }
}

fn free_ports() -> [u16; 3] {
    let held = [0; 3].map(|_| TcpListener::bind("127.0.0.1:0").expect("a free port"));
    held.map(|listener| listener.local_addr().expect("its address").port())
}

/// Opens the engine's sockets without TLS, as the app does with it.
pub struct PlainSockets {
    runtime: Handle,
    writers: Mutex<HashMap<u64, mpsc::UnboundedSender<Vec<u8>>>>,
}

impl PlainSockets {
    pub fn install() {
        Network::shared().set_host(Arc::new(Self {
            runtime: Handle::current(),
            writers: Mutex::default(),
        }));
    }
}

impl NetworkHost for PlainSockets {
    fn open_socket(&self, id: u64, url: String, headers: Headers) {
        let mut request = url.into_client_request().expect("a web socket address");
        for (name, value) in headers {
            let name: HeaderName = name.parse().expect("a header's name");
            request
                .headers_mut()
                .insert(name, value.parse().expect("a header's value"));
        }
        let (writer, mut outgoing) = mpsc::unbounded_channel::<Vec<u8>>();
        self.writers.lock().insert(id, writer);
        self.runtime.spawn(async move {
            let network = Network::shared();
            let mut socket = match tokio_tungstenite::connect_async(request).await {
                Ok((socket, _)) => socket,
                Err(error) => return network.socket_closed(id, error.to_string()),
            };
            network.socket_opened(id);
            loop {
                tokio::select! {
                    frame = outgoing.recv() => match frame {
                        Some(frame) => {
                            if socket.send(Message::Binary(frame.into())).await.is_err() {
                                break;
                            }
                        }
                        None => {
                            let _ = socket.close(None).await;
                            break;
                        }
                    },
                    message = socket.next() => match message {
                        Some(Ok(Message::Binary(frame))) => network.socket_received(id, frame.to_vec()),
                        Some(Ok(_)) => {}
                        Some(Err(_)) | None => break,
                    },
                }
            }
            network.socket_closed(id, "closed".into());
        });
    }

    fn send(&self, id: u64, frame: Vec<u8>) {
        if let Some(writer) = self.writers.lock().get(&id) {
            let _ = writer.send(frame);
        }
    }

    fn close_socket(&self, id: u64) {
        self.writers.lock().remove(&id);
    }

    fn request(&self, id: u64, _post: bool, url: String, _headers: Headers, _body: Option<Vec<u8>>) {
        Network::shared().request_failed(id, format!("no requests in tests: {url}"));
    }
}
