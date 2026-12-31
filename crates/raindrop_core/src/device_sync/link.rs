//! An encrypted connection to another device that holds the person's root. All that protects it is the
//! [`Channel`]'s, so it goes over plain TCP. Which device it is says its key; whether that is one the person approved is
//! for whoever uses the link to find out before telling it anything.

use std::{
    collections::VecDeque,
    io,
    net::{IpAddr, Ipv4Addr, Ipv6Addr, SocketAddr},
    sync::{
        Arc,
        atomic::{AtomicUsize, Ordering::Relaxed},
    },
    time::Duration,
};

use parking_lot::Mutex;
use raindrop_crypto::{channel::Channel, error::CryptoError, root::RootSecret};
use socket2::{Domain, Socket, Type};
use tokio::{
    io::{AsyncRead, AsyncReadExt, AsyncWrite, AsyncWriteExt, ReadHalf},
    net::{TcpListener, TcpStream},
    sync::{mpsc, oneshot, watch},
    time::{sleep, timeout},
};

use super::{
    address,
    peers::{PeerKey, SyncKey},
};
use crate::tasks::Tasks;

/// How many bytes of frames may have arrived without being taken. Reading must go on while a send waits, or two devices
/// that send each other much at once would wait for one another, so one that sends faster than this one works is cut off
/// instead. Two of the largest frames; requests go one at a time, so an honest device is nowhere near it.
const MOST_QUEUED: usize = 32 << 20;
/// How long they may be over that.
const QUEUED_FOR: Duration = Duration::from_millis(100);
/// How long the other side has to answer at all, and then to prove who it is.
const CONNECTING: Duration = Duration::from_secs(5);
const HANDSHAKE: Duration = Duration::from_secs(10);
/// How long the other side has to read a frame before it is given up: whatever is sent after waits for it.
const SENDING: Duration = Duration::from_secs(30);

/// How many connections may be in the middle of proving who they are, and how many of those from one address. When they
/// are all taken the one that has waited longest is let go and not the newcomer, so that silent ones cannot keep real
/// devices out.
const MOST_PENDING: usize = 8;
const MOST_PENDING_FROM_ONE: usize = 2;
/// How many ports are tried: few are held by other programs, but a system may give them out one after another.
const PORTS: usize = 100;

/// The connection has ended.
#[derive(Clone, Copy, Debug, PartialEq, Eq, thiserror::Error)]
#[error("the connection to the other device has ended")]
pub struct Closed;

#[derive(Debug, thiserror::Error)]
pub enum LinkError {
    #[error("nobody answers: {0}")]
    Unreachable(io::Error),
    /// Somebody answered who does not hold the root.
    #[error("not one of the person's devices")]
    Stranger,
}

/// It ends when this is dropped.
pub struct Link {
    /// The sync key the other device proved it holds.
    pub peer_key: PeerKey,
    /// Whether this side made the connection.
    pub is_dialled: bool,
    pub frames: Frames,
    pub sender: Sender,
}

/// What the other device sends, in order.
pub struct Frames {
    arrived: mpsc::UnboundedReceiver<Vec<u8>>,
    wire: Arc<Wire>,
}

impl Frames {
    /// `None` when the connection has ended, for whatever reason.
    pub async fn next(&mut self) -> Option<Vec<u8>> {
        let frame = self.arrived.recv().await?;
        self.wire.queued.fetch_sub(frame.len(), Relaxed);
        Some(frame)
    }
}

impl Drop for Frames {
    fn drop(&mut self) {
        self.wire.close();
    }
}

#[derive(Clone)]
pub struct Sender(Arc<Wire>);

impl Sender {
    /// Sends one frame. Each is written out before the next is encrypted, so a slow network holds the sender back.
    pub async fn send(&self, frame: &[u8]) -> Result<(), Closed> {
        let wire = &self.0;
        let mut writer = wire.writer.lock().await;
        if wire.is_closed() {
            return Err(Closed);
        }
        let encrypted = wire.channel.lock().send(frame);
        let encrypted = encrypted.map_err(|error| wire.give_up(&error))?;
        wire.write(&mut writer, &encrypted).await
    }

    pub fn close(&self) {
        self.0.close();
    }
}

type Writer = Option<Box<dyn AsyncWrite + Send + Unpin>>;

struct Wire {
    channel: Mutex<Channel>,
    /// Gone once the connection is closed.
    writer: tokio::sync::Mutex<Writer>,
    closed: watch::Sender<bool>,
    queued: AtomicUsize,
    most_queued: usize,
}

impl Wire {
    fn close(&self) {
        self.closed.send_replace(true);
    }

    fn is_closed(&self) -> bool {
        *self.closed.borrow()
    }

    fn give_up(&self, reason: &dyn std::fmt::Display) -> Closed {
        log::info!("device sync: {reason}");
        self.close();
        Closed
    }

    async fn until_closed(&self) {
        let mut closed = self.closed.subscribe();
        drop(closed.wait_for(|closed| *closed).await);
    }

    /// The other side would take half a message for the beginning of the next, so when this is given up half way, so is
    /// the connection.
    async fn write(&self, writer: &mut Writer, bytes: &[u8]) -> Result<(), Closed> {
        let Some(writer) = writer else {
            return Err(Closed);
        };
        let mut half_way = CloseOnDrop(Some(self));
        let writing = async {
            writer.write_all(bytes).await?;
            writer.flush().await
        };
        let written = tokio::select! {
            () = self.until_closed() => return Err(Closed),
            written = timeout(SENDING, writing) => written,
        };
        match written {
            Ok(Ok(())) => {
                half_way.0 = None;
                Ok(())
            }
            Ok(Err(error)) => Err(self.give_up(&error)),
            Err(_) => Err(self.give_up(&"the other device does not read what it is sent")),
        }
    }

    /// Takes what arrives, in order: each message builds on the one before.
    async fn read<S: AsyncRead + Send>(
        &self,
        mut reader: ReadHalf<S>,
        frames: mpsc::UnboundedSender<Vec<u8>>,
        opened: oneshot::Sender<PeerKey>,
    ) {
        let mut opened = Some(opened);
        let mut buffer = vec![0; 64 << 10];
        loop {
            let read = tokio::select! {
                () = self.until_closed() => return,
                read = reader.read(&mut buffer) => read,
            };
            let bytes = match read {
                Ok(0) | Err(_) => return,
                Ok(length) => &buffer[..length],
            };
            let (received, peer_key) = {
                let mut channel = self.channel.lock();
                (channel.receive(bytes), channel.peer_key())
            };
            let received = match received {
                Ok(received) => received,
                // Not one of the person's devices, or a connection somebody tampered with.
                Err(error) => return log::info!("device sync: {error}"),
            };
            if !received.reply.is_empty() {
                let mut writer = self.writer.lock().await;
                if self.write(&mut writer, &received.reply).await.is_err() {
                    return;
                }
            }
            if let Some(key) = peer_key
                && let Some(opened) = opened.take()
                && opened.send(key).is_err()
            {
                return;
            }
            for frame in received.frames {
                self.queued.fetch_add(frame.len(), Relaxed);
                if frames.send(frame).is_err() {
                    return;
                }
            }
            if self.queued.load(Relaxed) > self.most_queued {
                sleep(QUEUED_FOR).await;
                if self.queued.load(Relaxed) > self.most_queued {
                    return log::warn!("device sync: the other device sends more than this one can take");
                }
            }
        }
    }
}

struct CloseOnDrop<'a>(Option<&'a Wire>);

impl Drop for CloseOnDrop<'_> {
    fn drop(&mut self) {
        if let Some(wire) = self.0 {
            wire.close();
        }
    }
}

impl Link {
    /// Makes the connection at `address`, and the handshake over it.
    pub async fn dial(address: SocketAddr, root: &RootSecret, key: &SyncKey) -> Result<Self, LinkError> {
        let connecting = timeout(CONNECTING, TcpStream::connect(address)).await;
        let stream = connecting
            .map_err(io::Error::from)
            .and_then(|connected| connected)
            .map_err(LinkError::Unreachable)?;
        let _ = stream.set_nodelay(true);
        let dialled = Channel::dial(root, key.secret.as_slice());
        Self::open(
            stream,
            dialled.map(|(channel, first)| (channel, Some(first))),
            MOST_QUEUED,
        )
        .await
    }

    /// The handshake over a connection somebody else made to this device.
    pub async fn accept<S>(stream: S, root: &RootSecret, key: &SyncKey) -> Result<Self, LinkError>
    where
        S: AsyncRead + AsyncWrite + Send + Unpin + 'static,
    {
        let listening = Channel::listen(root, key.secret.as_slice());
        Self::open(stream, listening.map(|channel| (channel, None)), MOST_QUEUED).await
    }

    async fn open<S>(
        stream: S,
        channel: Result<(Channel, Option<Vec<u8>>), CryptoError>,
        most_queued: usize,
    ) -> Result<Self, LinkError>
    where
        S: AsyncRead + AsyncWrite + Send + Unpin + 'static,
    {
        let (channel, first) = channel.map_err(|_| LinkError::Stranger)?;
        let (reader, writer) = tokio::io::split(stream);
        let wire = Arc::new(Wire {
            channel: Mutex::new(channel),
            writer: tokio::sync::Mutex::new(Some(Box::new(writer))),
            closed: watch::Sender::new(false),
            queued: AtomicUsize::new(0),
            most_queued,
        });
        // From here on, so that giving up closes it.
        let (arriving, arrived) = mpsc::unbounded_channel();
        let frames = Frames {
            arrived,
            wire: wire.clone(),
        };
        let (opened, open) = oneshot::channel();
        let is_dialled = first.is_some();
        let reading = wire.clone();
        tokio::spawn(async move {
            reading.read(reader, arriving, opened).await;
            reading.close();
            *reading.writer.lock().await = None;
        });
        if let Some(first) = first {
            let mut writer = wire.writer.lock().await;
            let written = wire.write(&mut writer, &first).await;
            written.map_err(|Closed| LinkError::Stranger)?;
        }
        let peer_key = timeout(HANDSHAKE, open).await;
        let peer_key = peer_key.map_err(|late| LinkError::Unreachable(late.into()))?;
        Ok(Self {
            peer_key: peer_key.map_err(|_| LinkError::Stranger)?,
            is_dialled,
            frames,
            sender: Sender(wire),
        })
    }
}

/// Where this device can be connected to by the person's others. It is there until this is dropped.
pub struct Listener {
    pub port: u16,
    links: mpsc::UnboundedReceiver<Link>,
    _running: Arc<Tasks>,
}

struct Door {
    root: RootSecret,
    key: SyncKey,
    is_local: fn(IpAddr) -> bool,
    links: mpsc::UnboundedSender<Link>,
    /// In the order they came.
    pending: Mutex<VecDeque<Pending>>,
}

struct Pending {
    from: IpAddr,
    /// It is let go when this is dropped.
    held: oneshot::Sender<()>,
}

impl Listener {
    /// Only devices on the local network get in, whatever it is bound to. Must be called within a Tokio runtime.
    pub fn start(root: RootSecret, key: SyncKey) -> io::Result<Self> {
        Self::start_for(root, key, |ip| address::is_local(ip, &address::own()))
    }

    fn start_for(root: RootSecret, key: SyncKey, is_local: fn(IpAddr) -> bool) -> io::Result<Self> {
        let sockets = bind()?;
        let port = sockets[0].local_addr()?.port();
        let (links, arriving) = mpsc::unbounded_channel();
        let door = Arc::new(Door {
            root,
            key,
            is_local,
            links,
            pending: Mutex::default(),
        });
        let running = Arc::new(Tasks::default());
        for socket in sockets {
            // Held weakly, or the two would keep each other.
            let (door, handshakes) = (door.clone(), Arc::downgrade(&running));
            running.spawn(async move {
                loop {
                    let (stream, from) = match socket.accept().await {
                        Ok(accepted) => accepted,
                        Err(error) => {
                            log::warn!("device sync: listening: {error}");
                            sleep(Duration::from_secs(1)).await;
                            continue;
                        }
                    };
                    let Some(handshakes) = handshakes.upgrade() else {
                        return;
                    };
                    handshakes.spawn(door.clone().take(stream, from.ip().to_canonical()));
                }
            });
        }
        Ok(Self {
            port,
            links: arriving,
            _running: running,
        })
    }

    /// The next connection whose other side holds the root.
    pub async fn next(&mut self) -> Option<Link> {
        self.links.recv().await
    }
}

impl Door {
    async fn take(self: Arc<Self>, stream: TcpStream, from: IpAddr) {
        // Before anything is read or counted.
        if !(self.is_local)(from) {
            return;
        }
        let _ = stream.set_nodelay(true);
        let mut let_go = self.wait_in_line(from);
        let link = tokio::select! {
            _ = &mut let_go => return,
            link = Link::accept(stream, &self.root, &self.key) => link,
        };
        // Its place is free as soon as the other end of it is gone.
        drop(let_go);
        self.pending.lock().retain(|pending| !pending.held.is_closed());
        match link {
            Ok(link) => drop(self.links.send(link)),
            Err(error) => log::info!("device sync: a connection came to nothing: {error}"),
        }
    }

    /// Takes a place, from the one that has waited longest if need be, one from the same address first.
    fn wait_in_line(&self, from: IpAddr) -> oneshot::Receiver<()> {
        let (held, let_go) = oneshot::channel();
        let mut pending = self.pending.lock();
        pending.retain(|pending| !pending.held.is_closed());
        let same: Vec<_> = (0..pending.len()).filter(|at| pending[*at].from == from).collect();
        if same.len() >= MOST_PENDING_FROM_ONE {
            pending.remove(same[0]);
        }
        if pending.len() >= MOST_PENDING {
            pending.pop_front();
        }
        pending.push_back(Pending { from, held });
        let_go
    }
}

/// A free port for IPv4, and for IPv6 where there is any.
///
/// Each has a socket of its own, and neither may share its port (`SO_REUSEADDR`): Apple's systems give out a port that
/// another program holds at one address only, and that program would then get the connections. Windows does the same
/// unless a socket asks to be the only one.
fn bind() -> io::Result<Vec<TcpListener>> {
    let bind_both = || {
        let first = listen_on(Ipv4Addr::UNSPECIFIED.into(), 0)?;
        let port = first.local_addr()?.port();
        match listen_on(Ipv6Addr::UNSPECIFIED.into(), port) {
            Ok(second) => Ok(vec![first, second]),
            Err(error) if is_taken(&error) => Err(error),
            // There is no IPv6 on this device.
            Err(_) => Ok(vec![first]),
        }
    };
    let mut bound = bind_both();
    for _ in 1..PORTS {
        match &bound {
            Err(error) if is_taken(error) => bound = bind_both(),
            _ => break,
        }
    }
    bound
}

/// Windows says that it is not allowed when the other program asked to be the only one.
fn is_taken(error: &io::Error) -> bool {
    error.kind() == io::ErrorKind::AddrInUse || cfg!(windows) && error.kind() == io::ErrorKind::PermissionDenied
}

fn listen_on(ip: IpAddr, port: u16) -> io::Result<TcpListener> {
    let address = SocketAddr::new(ip, port);
    let socket = Socket::new(Domain::for_address(address), Type::STREAM, None)?;
    #[cfg(windows)]
    socket.set_exclusive_address(true)?;
    if address.is_ipv6() {
        socket.set_only_v6(true)?;
    }
    socket.bind(&address.into())?;
    socket.listen(16)?;
    socket.set_nonblocking(true)?;
    TcpListener::from_std(socket.into())
}

#[cfg(test)]
#[path = "link_tests.rs"]
pub(super) mod tests;
