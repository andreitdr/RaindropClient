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
    port: u16,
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
        let mut server = Self { process, port };
        let deadline = Instant::now() + Duration::from_secs(10);
        while TcpStream::connect(("127.0.0.1", port)).is_err() {
            if !matches!(server.process.try_wait(), Ok(None)) {
                return Some(Err("it ended"));
            }
            if Instant::now() > deadline {
                return Some(Err("it does not listen"));
            }
            std::thread::sleep(Duration::from_millis(50));
        }
        Some(Ok(server))
    }

    pub fn address(&self) -> SocketAddr {
        ([127, 0, 0, 1], self.port).into()
    }

    /// Has a [`RaindropServer`](crate::RaindropServer) carry its calls over this one.
    pub fn settings(&self) -> Vec<(&'static str, String)> {
        vec![
            ("voice.provider", "\"livekit\"".into()),
            ("voice.livekit.apiUrl", format!("\"http://127.0.0.1:{}\"", self.port)),
            ("voice.livekit.apiKey", format!("\"{KEY}\"")),
            ("voice.livekit.apiSecret", format!("\"{SECRET}\"")),
        ]
    }

    /// For a client that needs no TLS.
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
