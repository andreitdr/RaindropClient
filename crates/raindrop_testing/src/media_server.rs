//! A throwaway LiveKit server, and tokens for it.

use std::{
    net::{SocketAddr, TcpListener, TcpStream},
    process::{Child, Command, Stdio},
    time::{Duration, Instant},
};

const KEY: &str = "devkey";
const SECRET: &str = "a-secret-only-this-throwaway-test-server-knows";

/// A port that was free may be another program's by the time the server asks for it.
const TRIES: usize = 3;

pub struct MediaServer {
    process: Child,
    /// For signals, and for media over TCP and UDP.
    ports: [u16; 3],
}

impl MediaServer {
    /// Starts one, or `None` where `livekit-server` is not installed (the test then skips).
    pub fn start() -> Option<Self> {
        for _ in 0..TRIES {
            match Self::start_on_some_ports()? {
                Ok(server) => return Some(server),
                Err(why) => eprintln!("livekit-server did not start, and is started again: {why}"),
            }
        }
        panic!("livekit-server did not start");
    }

    fn start_on_some_ports() -> Option<Result<Self, &'static str>> {
        let ports = free_ports();
        let mut server = Self {
            process: run(ports)?,
            ports,
        };
        Some(server.listens().map(|()| server))
    }

    fn listens(&mut self) -> Result<(), &'static str> {
        let deadline = Instant::now() + Duration::from_secs(10);
        while TcpStream::connect(self.address()).is_err() {
            if !matches!(self.process.try_wait(), Ok(None)) {
                return Err("it ended");
            }
            if Instant::now() > deadline {
                return Err("it does not listen");
            }
            std::thread::sleep(Duration::from_millis(50));
        }
        Ok(())
    }

    /// Everybody's connection is gone at once, and it knows nobody any more.
    pub fn stop(&mut self) {
        let _ = self.process.kill();
        let _ = self.process.wait();
    }

    /// Where it was before.
    pub fn start_again(&mut self) {
        self.process = run(self.ports).expect("it did before");
        self.listens().expect("the media server starts again");
    }

    pub fn address(&self) -> SocketAddr {
        ([127, 0, 0, 1], self.ports[0]).into()
    }

    /// Has a [`RaindropServer`](crate::RaindropServer) carry its calls over this one.
    pub fn settings(&self) -> Vec<(&'static str, String)> {
        vec![
            ("voice.provider", "\"livekit\"".into()),
            ("voice.livekit.apiUrl", format!("\"http://{}\"", self.address())),
            ("voice.livekit.apiKey", format!("\"{KEY}\"")),
            ("voice.livekit.apiSecret", format!("\"{SECRET}\"")),
        ]
    }

    /// For a client that needs no TLS.
    pub fn url(&self) -> String {
        format!("ws://{}", self.address())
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
        self.stop();
    }
}

/// `None` where it is not installed.
fn run([port, tcp, udp]: [u16; 3]) -> Option<Child> {
    // An Android emulator knows the computer that it runs on as 10.0.2.2.
    let address = std::env::var("RAINDROP_MEDIA_ADDRESS").unwrap_or_else(|_| "127.0.0.1".into());
    let config = format!(
        "port: {port}\nbind_addresses: [127.0.0.1]\nrtc:\n  tcp_port: {tcp}\n  udp_port: {udp}\n  use_external_ip: false\n  \
         node_ip: {address}\n  enable_loopback_candidate: true\nkeys:\n  {KEY}: {SECRET}\nlogging:\n  level: warn\n"
    );
    Command::new("livekit-server")
        .env("LIVEKIT_CONFIG", config)
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn()
        .ok()
}

fn free_ports() -> [u16; 3] {
    let held = [0; 3].map(|_| TcpListener::bind("127.0.0.1:0").expect("a free port"));
    held.map(|listener| listener.local_addr().expect("its address").port())
}
