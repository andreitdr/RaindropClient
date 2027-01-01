//! Sockets without TLS.

use std::{collections::HashMap, sync::Arc};

use futures_util::{SinkExt, StreamExt};
use parking_lot::Mutex;
use raindrop_media::network::{Headers, Network, NetworkHost};
use tokio::{runtime::Handle, sync::mpsc};
use tokio_tungstenite::tungstenite::{Message, client::IntoClientRequest, http::HeaderName};

/// Opens the engine's sockets without TLS, as the app does with it.
pub struct PlainSockets {
    runtime: Handle,
    writers: Mutex<HashMap<u64, mpsc::UnboundedSender<Vec<u8>>>>,
}

impl PlainSockets {
    /// For whoever uses LiveKit directly on this runtime.
    pub fn install() -> Arc<Self> {
        let sockets = Arc::new(Self {
            runtime: Handle::current(),
            writers: Mutex::default(),
        });
        Network::shared().set_host(Handle::current().id(), Some(sockets.clone()));
        sockets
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
