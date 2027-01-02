//! A throwaway LiveKit server, and tokens for it.

use std::{
    fs::File,
    net::{IpAddr, Ipv4Addr, SocketAddr, TcpListener, UdpSocket},
    process::{Child, Command},
    time::{Duration, Instant},
};

use tempfile::NamedTempFile;

const KEY: &str = "devkey";
const SECRET: &str = "a-secret-only-this-throwaway-test-server-knows";

/// A port that was free may be another program's by the time the server asks for it.
const TRIES: usize = 3;

pub struct MediaServer {
    process: Child,
    /// For signals, and for media over TCP and UDP.
    ports: [u16; 3],
    /// Printed when a test fails, which may be where nobody can look.
    log: NamedTempFile,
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
        let log = NamedTempFile::new().expect("a file for its log");
        let mut server = Self {
            process: run(ports, log.as_file())?,
            ports,
            log,
        };
        Some(server.listens().map(|()| server))
    }

    /// Goes by what it says, which it does once it has its ports. That something answers there proves nothing: it may be
    /// another test's, which was quicker.
    fn listens(&mut self) -> Result<(), &'static str> {
        let deadline = Instant::now() + Duration::from_secs(10);
        while !self.said().contains("starting LiveKit server") {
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

    fn said(&self) -> String {
        std::fs::read_to_string(self.log.path()).unwrap_or_else(|error| error.to_string())
    }

    /// Everybody's connection is gone at once, and it knows nobody any more.
    pub fn stop(&mut self) {
        let _ = self.process.kill();
        let _ = self.process.wait();
    }

    /// Where it was before.
    pub fn start_again(&mut self) {
        // Or it would count as started by what the last one said.
        self.log = NamedTempFile::new().expect("a file for its log");
        self.process = run(self.ports, self.log.as_file()).expect("it did before");
        self.listens().expect("the media server starts again");
    }

    pub fn address(&self) -> SocketAddr {
        ([127, 0, 0, 1], self.ports[0]).into()
    }

    /// Where it takes and sends media.
    pub fn media_port(&self) -> u16 {
        self.ports[2]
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
        if std::thread::panicking() {
            eprintln!("livekit-server said:\n{}", self.said());
        }
    }
}

/// Where a client on this computer can send media to. On Windows that is not 127.0.0.1: WebRTC sends from the network's
/// own address, and Windows lets nothing go from there to the loopback.
fn reachable_address() -> IpAddr {
    let loopback = Ipv4Addr::LOCALHOST.into();
    if !cfg!(windows) {
        return loopback;
    }
    // Nothing is sent by this: it only asks which way it would go. The address is one that nobody has.
    let ask = || {
        let socket = UdpSocket::bind((Ipv4Addr::UNSPECIFIED, 0))?;
        socket.connect((Ipv4Addr::new(192, 0, 2, 1), 9))?;
        socket.local_addr()
    };
    ask().map_or(loopback, |own| own.ip())
}

/// `None` where it is not installed.
fn run([port, tcp, udp]: [u16; 3], log: &File) -> Option<Child> {
    // An Android emulator knows the computer that it runs on as 10.0.2.2, and apps on the computer itself do not.
    let given = std::env::var("RAINDROP_MEDIA_ADDRESS").ok();
    let both = given.is_some();
    let address = given.unwrap_or_else(|| reachable_address().to_string());
    // `debug` says what becomes of each track.
    let level = std::env::var("RAINDROP_MEDIA_LOG").unwrap_or_else(|_| "info".into());
    let config = format!(
        "port: {port}\nbind_addresses: [127.0.0.1]\nrtc:\n  tcp_port: {tcp}\n  udp_port: {udp}\n  use_external_ip: false\n  \
         node_ip: {address}\n  advertise_internal_ip: {both}\n  enable_loopback_candidate: true\nkeys:\n  {KEY}: {SECRET}\nlogging:\n  level: {level}\n"
    );
    let writer = || log.try_clone().expect("another handle of its log");
    Command::new("livekit-server")
        .env("LIVEKIT_CONFIG", config)
        .stdout(writer())
        .stderr(writer())
        .spawn()
        .ok()
}

/// All held until each is found, so that no two are the same.
fn free_ports() -> [u16; 3] {
    const ANY: &str = "127.0.0.1:0";
    let held = [0; 2].map(|_| TcpListener::bind(ANY).expect("a free port"));
    let [signals, tcp] = held.each_ref().map(TcpListener::local_addr);
    let media = UdpSocket::bind(ANY).expect("a free port");
    [signals, tcp, media.local_addr()].map(|address| address.expect("its address").port())
}
