//! The engine's threads, and where commands go.

use std::{sync::Arc, time::Duration};

use raindrop_media_api::{Command, Event, Headers};
use tokio::{runtime::Runtime, sync::mpsc};

use crate::{
    call,
    network::{Network, NetworkHost},
};

/// How long the threads may take to end once the engine stops.
const STOP_TIMEOUT: Duration = Duration::from_secs(2);

/// Where the engine says what happens. Called from any of its threads.
pub trait Report: Send + Sync + 'static {
    fn report(&self, event: Event, data: &[u8]);
}

pub struct Engine {
    runtime: Option<Runtime>,
    call: mpsc::UnboundedSender<Command>,
}

impl Engine {
    pub fn start(report: Arc<dyn Report>) -> Self {
        let runtime = tokio::runtime::Builder::new_multi_thread()
            .worker_threads(2)
            .thread_name("raindrop-media")
            .enable_all()
            .build()
            .expect("the system starts threads");
        Network::shared().set_host(Arc::new(HostNetwork(report.clone())));
        let (call, commands) = mpsc::unbounded_channel();
        runtime.spawn(call::run(commands, report));
        Self {
            runtime: Some(runtime),
            call,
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
            command => {
                let _ = self.call.send(command);
            }
        }
    }
}

impl Drop for Engine {
    fn drop(&mut self) {
        // Leaving is the call task's, which ends when nobody can send it anything any more.
        let (closed, _) = mpsc::unbounded_channel();
        self.call = closed;
        if let Some(runtime) = self.runtime.take() {
            // On a thread of its own, since this may be one of the app's own Tokio threads, which must not wait.
            let stopping = std::thread::spawn(move || runtime.shutdown_timeout(STOP_TIMEOUT));
            let _ = stopping.join();
        }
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
