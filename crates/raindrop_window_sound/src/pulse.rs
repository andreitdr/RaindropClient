//! What PulseAudio plays, program by program, which PipeWire does as PulseAudio would. Each stream that somebody plays can
//! be listened to by itself, so what is wanted is added up here, and the call is never among it.

use std::{
    collections::{HashMap, HashSet},
    ffi::CString,
    fs,
    io::{self, BufReader, Cursor, Read},
    net::Shutdown,
    os::unix::net::UnixStream,
    sync::{
        Arc, Mutex, MutexGuard, PoisonError,
        atomic::{AtomicBool, Ordering::Relaxed},
    },
    thread::{self, JoinHandle},
    time::{Duration, Instant},
};

use pulseaudio::protocol::{
    self, AuthParams, AuthReply, ChannelMap, ClientInfo, Command, CreateRecordStreamReply, Descriptor, Prop, Props,
    ProtocolError, RecordStreamParams, SampleFormat, SampleSpec, SetClientNameReply, SinkInputInfo, SubscriptionMask,
    stream::{BufferAttr, StreamFlags},
};
use raindrop_media_api::{Program, SOUND_RATE};

use crate::players::{Mixer, Own, PIECE, Player, Whose, programs, wanted};

const EVERY: Duration = Duration::from_millis(10);

/// How long the sound server may take over an answer.
const PATIENCE: Duration = Duration::from_secs(3);

impl Player {
    /// Some only say who they are when they introduce themselves, and not of each stream.
    fn of(info: &SinkInputInfo, clients: &HashMap<u32, Props>) -> Self {
        let client = info.client_index.and_then(|client| clients.get(&client));
        let text = |name: &str| -> String {
            let name = CString::new(name).unwrap_or_default();
            let value = info.props.get_bytes(&name);
            let value = value.or_else(|| client?.get_bytes(&name)).unwrap_or_default();
            String::from_utf8_lossy(value).trim_end_matches('\0').to_owned()
        };
        let name = text("application.name");
        let about = [
            name.as_str(),
            &text("application.id"),
            &text("node.name"),
            &text("media.name"),
        ]
        .map(str::to_lowercase);
        let changes_sound = ["easyeffects", "easy effects", "pulseeffects", "jamesdsp"];
        Self {
            input: info.index,
            process: text("application.process.id").parse().ok(),
            binary: text("application.process.binary"),
            is_filter: info.owner_module_index.is_some() && info.client_index.is_none()
                || !text("node.link-group").is_empty()
                || about
                    .iter()
                    .any(|about| changes_sound.iter().any(|known| about.contains(known))),
            name,
        }
    }
}

fn parent(process: u32) -> Option<u32> {
    // The program's name is in brackets before it, and may have any sign in it.
    let about = fs::read_to_string(format!("/proc/{process}/stat")).ok()?;
    let (_, rest) = about.rsplit_once(')')?;
    rest.split_whitespace()
        .nth(1)?
        .parse()
        .ok()
        .filter(|parent| *parent != 0)
}

/// Every program that plays something, once each.
pub fn playing() -> Vec<Program> {
    let players = Server::connect().and_then(|mut server| server.players());
    let players = players.unwrap_or_else(|error| {
        log::debug!("what plays is not known: {error}");
        Vec::new()
    });
    programs(&players, &Own::find())
}

pub fn is_there() -> bool {
    Server::connect().is_ok()
}

/// The sound server, which is asked one thing after the other until it is listened to.
struct Server {
    socket: BufReader<UnixStream>,
    version: u16,
    next: u32,
}

type Answer<T> = Result<T, ProtocolError>;

impl Server {
    fn connect() -> Answer<Self> {
        let place = pulseaudio::socket_path_from_env();
        let place = place.ok_or_else(|| io::Error::new(io::ErrorKind::NotFound, "there is no sound server"))?;
        let socket = UnixStream::connect(place)?;
        socket.set_read_timeout(Some(PATIENCE))?;
        socket.set_write_timeout(Some(PATIENCE))?;
        let mut server = Self {
            socket: BufReader::new(socket),
            version: protocol::MAX_VERSION,
            next: 0,
        };
        let cookie = pulseaudio::cookie_path_from_env().and_then(|path| fs::read(path).ok());
        let introduced: AuthReply = server.ask(&Command::Auth(AuthParams {
            version: protocol::MAX_VERSION,
            supports_shm: false,
            supports_memfd: false,
            cookie: cookie.unwrap_or_default(),
        }))?;
        server.version = introduced.version.min(protocol::MAX_VERSION);
        let mut about = Props::new();
        about.set(Prop::ApplicationName, c"Raindrop");
        let process = CString::new(std::process::id().to_string()).unwrap_or_default();
        about.set(Prop::ApplicationProcessId, process);
        let _: SetClientNameReply = server.ask(&Command::SetClientName(about))?;
        Ok(server)
    }

    /// Returns the number that the answer has.
    fn say(&mut self, command: &Command) -> Answer<u32> {
        let number = self.next;
        self.next += 1;
        protocol::write_command_message(self.socket.get_mut(), number, command, self.version)?;
        Ok(number)
    }

    fn ask<T: protocol::CommandReply>(&mut self, command: &Command) -> Answer<T> {
        self.say(command)?;
        protocol::read_reply_message(&mut self.socket, self.version).map(|(_, answer)| answer)
    }

    fn players(&mut self) -> Answer<Vec<Player>> {
        let clients = clients(self.ask(&Command::GetClientInfoList)?);
        let inputs: Vec<SinkInputInfo> = self.ask(&Command::GetSinkInputInfoList)?;
        Ok(inputs.iter().map(|input| Player::of(input, &clients)).collect())
    }
}

fn clients(all: Vec<ClientInfo>) -> HashMap<u32, Props> {
    all.into_iter().map(|client| (client.index, client.props)).collect()
}

fn lock(mixer: &Mutex<Mixer>) -> MutexGuard<'_, Mixer> {
    mixer.lock().unwrap_or_else(PoisonError::into_inner)
}

/// What an answer is to.
enum Asked {
    /// Before the players, as some of them are only known by it.
    Clients,
    Players,
    /// To listen to this player.
    Listen(u32),
    Nothing,
}

/// Listens to whoever is wanted, also to who begins later.
struct Listener {
    server: Server,
    whose: Whose,
    own: Own,
    mixer: Arc<Mutex<Mixer>>,
    asked: HashMap<u32, Asked>,
    clients: HashMap<u32, Props>,
    /// Which stream listens to which player. `None` until the server has said.
    streams: HashMap<u32, Option<u32>>,
    /// Whether who plays is being asked already, and has to be once more after that.
    is_asking: bool,
    is_old: bool,
}

impl Listener {
    fn start(whose: Whose, mixer: Arc<Mutex<Mixer>>) -> Answer<Self> {
        let mut server = Server::connect()?;
        let number = server.say(&Command::Subscribe(SubscriptionMask::SINK_INPUT))?;
        let mut listener = Self {
            server,
            whose,
            own: Own::find(),
            mixer,
            asked: HashMap::from([(number, Asked::Nothing)]),
            clients: HashMap::new(),
            streams: HashMap::new(),
            is_asking: false,
            is_old: false,
        };
        listener.look()?;
        // From now on it may be quiet for long.
        listener.server.socket.get_ref().set_read_timeout(None)?;
        Ok(listener)
    }

    fn look(&mut self) -> Answer<()> {
        self.is_old = self.is_asking;
        if !self.is_asking {
            self.is_asking = true;
            for (command, asked) in [
                (Command::GetClientInfoList, Asked::Clients),
                (Command::GetSinkInputInfoList, Asked::Players),
            ] {
                let number = self.server.say(&command)?;
                self.asked.insert(number, asked);
            }
        }
        Ok(())
    }

    fn go_on(mut self) -> Answer<()> {
        let mut message = Vec::new();
        loop {
            let about = protocol::read_descriptor(&mut self.server.socket)?;
            if about.length as usize > protocol::MAX_MEMBLOCKQ_LENGTH {
                return Err(ProtocolError::Invalid("a message is too long".into()));
            }
            message.resize(about.length as usize, 0);
            self.server.socket.read_exact(&mut message)?;
            if about.channel == u32::MAX {
                self.follow(&about, &message)?;
            } else if self.streams.values().any(|stream| *stream == Some(about.channel)) {
                lock(&self.mixer).give(about.channel, &message);
            }
        }
    }

    fn follow(&mut self, about: &Descriptor, message: &[u8]) -> Answer<()> {
        let (number, command) = Command::read_tag_prefixed(&mut Cursor::new(message), self.server.version)?;
        match command {
            Command::Reply => {
                let mut whole = [0; protocol::DESCRIPTOR_SIZE];
                protocol::encode_descriptor(&mut whole, about);
                let mut whole = Cursor::new([&whole, message].concat());
                match self.asked.remove(&number) {
                    Some(Asked::Clients) => {
                        let (_, all) = protocol::read_reply_message(&mut whole, self.server.version)?;
                        self.clients = clients(all);
                    }
                    Some(Asked::Players) => {
                        let (_, inputs): (_, Vec<SinkInputInfo>) =
                            protocol::read_reply_message(&mut whole, self.server.version)?;
                        let players: Vec<_> = inputs.iter().map(|input| Player::of(input, &self.clients)).collect();
                        self.is_asking = false;
                        self.listen_to(&wanted(&self.whose, &self.own, &players, parent))?;
                        if self.is_old {
                            self.look()?;
                        }
                    }
                    Some(Asked::Listen(input)) => {
                        let (_, stream): (_, CreateRecordStreamReply) =
                            protocol::read_reply_message(&mut whole, self.server.version)?;
                        match self.streams.get_mut(&input) {
                            Some(listening) => *listening = Some(stream.channel),
                            // It ended meanwhile.
                            None => self.end(stream.channel)?,
                        }
                    }
                    Some(Asked::Nothing) | None => {}
                }
            }
            Command::Error(why) => match self.asked.remove(&number) {
                Some(Asked::Players) => return Err(ProtocolError::ServerError(why)),
                // Whoever was to be heard is gone already.
                Some(Asked::Listen(input)) => drop(self.streams.remove(&input)),
                _ => {}
            },
            Command::SubscribeEvent(_) => self.look()?,
            // What plays on another device from now on has to be listened to there.
            Command::RecordStreamKilled(stream) => {
                self.streams.retain(|_, listening| *listening != Some(stream));
                lock(&self.mixer).forget(stream);
                self.look()?;
            }
            _ => {}
        }
        Ok(())
    }

    fn listen_to(&mut self, inputs: &HashSet<u32>) -> Answer<()> {
        let gone: Vec<_> = self
            .streams
            .keys()
            .filter(|input| !inputs.contains(input))
            .copied()
            .collect();
        for input in gone {
            if let Some(Some(stream)) = self.streams.remove(&input) {
                self.end(stream)?;
            }
        }
        for input in inputs {
            if self.streams.contains_key(input) {
                continue;
            }
            let number = self.server.say(&Command::CreateRecordStream(RecordStreamParams {
                sample_spec: SampleSpec {
                    format: SampleFormat::S16Le,
                    channels: 2,
                    sample_rate: SOUND_RATE,
                },
                channel_map: ChannelMap::stereo(),
                direct_on_input_index: Some(*input),
                buffer_attr: BufferAttr {
                    fragment_size: (PIECE * 2) as u32,
                    ..Default::default()
                },
                flags: StreamFlags {
                    adjust_latency: true,
                    // Else it would stay with the device when whoever plays goes to another.
                    no_move: true,
                    ..Default::default()
                },
                ..Default::default()
            }))?;
            self.asked.insert(number, Asked::Listen(*input));
            self.streams.insert(*input, None);
        }
        Ok(())
    }

    fn end(&mut self, stream: u32) -> Answer<()> {
        lock(&self.mixer).forget(stream);
        let number = self.server.say(&Command::DeleteRecordStream(stream))?;
        self.asked.insert(number, Asked::Nothing);
        Ok(())
    }
}

/// Heard until it is dropped.
pub struct Hearing {
    socket: UnixStream,
    is_over: Arc<AtomicBool>,
    threads: Vec<JoinHandle<()>>,
}

impl Hearing {
    /// `take` gets pieces of 10 ms, as [`SOUND_RATE`] says.
    pub fn start(whose: Whose, take: impl Fn(&[u8]) + Send + 'static) -> Result<Self, String> {
        let mixer = Arc::<Mutex<Mixer>>::default();
        let listener = Listener::start(whose, mixer.clone()).map_err(|error| error.to_string())?;
        let socket = listener.server.socket.get_ref().try_clone();
        let mut hearing = Self {
            socket: socket.map_err(|error| error.to_string())?,
            is_over: Arc::default(),
            threads: Vec::new(),
        };
        let (ending, is_over) = (hearing.is_over.clone(), hearing.is_over.clone());
        let listening = move || {
            if let Err(error) = listener.go_on()
                && !ending.load(Relaxed)
            {
                log::warn!("the sound of a share stopped: {error}");
            }
        };
        let mixing = move || {
            let mut next = Instant::now();
            while !is_over.load(Relaxed) {
                if let Some(piece) = lock(&mixer).take() {
                    let bytes: Vec<u8> = piece.into_iter().flat_map(i16::to_ne_bytes).collect();
                    take(&bytes);
                }
                // After a long break it goes on from now.
                next = (next + EVERY).max(Instant::now() - EVERY * 2);
                thread::sleep(next.saturating_duration_since(Instant::now()));
            }
        };
        for (name, work) in [
            ("raindrop-sound-in", Box::new(listening) as Box<dyn FnOnce() + Send>),
            ("raindrop-sound-mix", Box::new(mixing)),
        ] {
            let thread = thread::Builder::new().name(name.into()).spawn(work);
            hearing.threads.push(thread.map_err(|error| error.to_string())?);
        }
        Ok(hearing)
    }
}

impl Drop for Hearing {
    fn drop(&mut self) {
        self.is_over.store(true, Relaxed);
        let _ = self.socket.shutdown(Shutdown::Both);
        for thread in self.threads.drain(..) {
            let _ = thread.join();
        }
    }
}
