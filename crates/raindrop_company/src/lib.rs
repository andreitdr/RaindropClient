//! A server with Bob on it, who has made a few channels, and who has a lot to say to whoever writes in the first of
//! them. The three UIs are looked at with him.

mod call;
mod files;
mod teller;

use std::{collections::HashSet, net::SocketAddr, path::Path, sync::Arc, time::Duration};

use futures_util::future::BoxFuture;
use raindrop_core::{
    app::{Host, Raindrop},
    channels::ChannelKind,
    chat::{Chat, Draft, Message, Timeline},
    device_sync::finding::{Discovery, NoDiscovery},
    files::{OutgoingFile, Still, Stills},
    identity::{
        pairing::{PairingCode, PairingPayload},
        vault::Vault,
    },
    messages::mentions,
    net::{Api, ServerChannel},
    servers::{
        Connecting, Connection, OpenServer, ThisDevice,
        followed::Reading,
        pairing::{Approving, Asking, PairingError},
        sign_in::Answers,
    },
    storage::MemoryKeystore,
    voice::CallHost,
};
use raindrop_testing::{MediaServer, RaindropServer, SOON};
use tempfile::TempDir;
use tokio::{
    sync::watch,
    task::JoinHandle,
    time::{sleep, timeout},
};

pub use call::{Scene, WINDOW, paint};
pub use teller::{ANOTHER_KEY, GOOD_NIGHT, LINES, STORY, Teller};

/// What Bob ends with, so that whoever waits for him knows that he is done.
pub const LAST_WORDS: &str = "Say something back whenever you like.";

pub struct Company {
    server: RaindropServer,
    /// Bob, who goes on for as long as this.
    talking: JoinHandle<()>,
    _app: Arc<Raindrop>,
    _folder: TempDir,
    /// Whoever else is in the call, and what carries it.
    _call: Option<(Raindrop, TempDir, MediaServer)>,
}

impl Drop for Company {
    fn drop(&mut self) {
        self.talking.abort();
    }
}

impl Company {
    /// `None` without the server that `tool/test-server.sh` builds.
    pub async fn start(settings: &[(&str, &str)]) -> Option<Self> {
        Self::gather(settings, None).await
    }

    /// The same, with Bob and somebody else in a call. `None` also without `livekit-server`.
    pub async fn in_a_call() -> Option<Self> {
        let media = MediaServer::start()?;
        let settings = media.settings();
        let settings: Vec<_> = settings.iter().map(|(name, value)| (*name, value.as_str())).collect();
        Self::gather(&settings, Some(media)).await
    }

    async fn gather(settings: &[(&str, &str)], media: Option<MediaServer>) -> Option<Self> {
        // Off unless the owner says so, and there is more to see with them.
        let settings: Vec<_> = [("notifications.enabled", "true")]
            .iter()
            .chain(settings)
            .copied()
            .collect();
        let server = RaindropServer::start(&settings)?;
        let folder = tempfile::tempdir().expect("a folder");
        let app = Arc::new(start(&folder, "linux", "Laptop", Arc::new(NoDiscovery), call::host()));
        let open = join(&app, server.address(), "bob").await;
        let general = furnish(&open).await;
        let call = match media {
            Some(media) => {
                call::sit(app.clone(), open.clone()).await;
                let (listener, folder) = call::listen(server.address()).await;
                Some((listener, folder, media))
            }
            None => None,
        };
        let talking = tokio::spawn(talk(open, general, folder.path().to_owned()));
        Some(Self {
            server,
            talking,
            _app: app,
            _folder: folder,
            _call: call,
        })
    }

    pub fn address(&self) -> SocketAddr {
        self.server.address()
    }
}

/// The one video there is, seen once.
struct OwnStills;

impl Stills for OwnStills {
    fn take<'a>(&'a self, _: &'a Path) -> BoxFuture<'a, Option<Still>> {
        let still = Still {
            image: files::picture(640, 360),
            width: Some(640),
            height: Some(360),
            duration_ms: Some(6000),
        };
        Box::pin(async { Some(still) })
    }
}

/// The first answer that `found` has, now or after a change.
async fn until<T, F>(mut watched: watch::Receiver<T>, mut found: impl FnMut(&T) -> Option<F>) -> F {
    let search = async {
        loop {
            if let Some(answer) = found(&watched.borrow_and_update()) {
                return answer;
            }
            watched.changed().await.expect("it goes on");
        }
    };
    let in_time = timeout(SOON, search).await;
    in_time.unwrap_or_else(|_| panic!("waited in vain for {}", std::any::type_name::<T>()))
}

/// Another device of the person who tries the app, for them to pair. It goes on until this is dropped.
pub struct OtherDevice {
    pub app: Raindrop,
    asking: Asking,
    is_here: bool,
    _folder: TempDir,
}

/// Somebody who is on the server already, and has written a lot in Bob's channel. All of it goes on until what this
/// returns is dropped.
pub async fn settle(server: SocketAddr, username: &str, discovery: Arc<dyn Discovery>) -> (Raindrop, TempDir) {
    let folder = tempfile::tempdir().expect("a folder");
    let app = start(&folder, "macos", "Desk", discovery, CallHost::silent());
    let open = join(&app, server, username).await;
    app.lock.unlock();
    let chat = open.chat(&general(&open).await);
    for number in 1..=120 {
        say(
            &chat,
            &format!("Line {number} of what was written before the phone came."),
        )
        .await;
    }
    (app, folder)
}

impl OtherDevice {
    /// Without a `discovery` the two are on one computer, which may be on no network.
    pub async fn ask(server: SocketAddr, discovery: Option<Arc<dyn Discovery>>) -> Self {
        let folder = tempfile::tempdir().expect("a folder");
        let is_here = discovery.is_none();
        let discovery = discovery.unwrap_or(Arc::new(NoDiscovery));
        let app = start(&folder, "ios", "Phone", discovery, CallHost::silent());
        let api = Api::anonymous(ServerChannel::new("127.0.0.1", server.port(), None));
        let asking = Asking::start(api, "Phone", "ios").await.expect("the server answers");
        Self {
            app,
            asking,
            is_here,
            _folder: folder,
        }
    }

    /// Hands who this device is of, and what they have read, to the device that shows `code`.
    pub async fn pair(app: &Raindrop, code: &str) -> Result<(), PairingError> {
        let code = PairingCode::parse(code).ok_or(PairingError::UnknownCode)?;
        let servers = app.servers().borrow().clone();
        let apis = servers
            .values()
            .filter_map(|server| Some(server.open()?.session.api.clone()));
        let asking = Approving::find(code, apis).await?;
        let shared = &app.shared;
        let payload = PairingPayload {
            identity: (*shared.identity.current().expect("the identity")).clone(),
            vault: shared.vault.up_to_date().expect("the vault"),
            sync: shared.sync.invite().await.expect("an invitation"),
        };
        asking.approve(&payload).await
    }

    /// For the person to type in.
    pub fn code(&self) -> String {
        self.asking.code().to_string()
    }

    /// Waits for the person, and takes on what they hand it.
    pub async fn is_paired(&self) {
        let mut payload = self.asking.approval().await.expect("the person pairs it");
        if let Some(invitation) = payload.sync.as_mut().filter(|_| self.is_here) {
            invitation.addresses = vec!["127.0.0.1".into()];
        }
        self.app.lock.unlock();
        self.app.take_pairing(payload).await.expect("it is the person's");
    }
}

fn start(folder: &TempDir, platform: &str, name: &str, discovery: Arc<dyn Discovery>, calls: CallHost) -> Raindrop {
    let host = Host {
        folder: folder.path().join("data"),
        cache: folder.path().join("cache"),
        keystore: Arc::new(MemoryKeystore::default()),
        device: ThisDevice {
            platform: platform.into(),
            name: name.into(),
        },
        stills: Arc::new(OwnStills),
        discovery,
        cloud: None,
        calls,
    };
    Raindrop::start(host).expect("the app starts")
}

/// Somebody new joins a server.
async fn join(app: &Raindrop, server: SocketAddr, username: &str) -> Arc<OpenServer> {
    app.shared.identity.create().expect("an identity");
    sign_up(app, server, username).await
}

async fn sign_up(app: &Raindrop, server: SocketAddr, username: &str) -> Arc<OpenServer> {
    let shared = &app.shared;
    let person = shared.identity.current().expect("the identity");
    let (vault, port) = (Vault::default(), server.port());
    let connecting = Connecting::reach(shared.list.clone(), person, &vault, "127.0.0.1", port);
    let connecting = connecting.await.expect("the server answers");
    let answers = Answers {
        username: Some(username),
        ..Default::default()
    };
    let session = connecting.sign_in(answers).await.expect("they sign up");
    let id = app.add(connecting, session, "Home").await.expect("they join");
    let open = is_open(app, &id).await;
    app.show(&id).expect("it is noted");
    open
}

/// Waits until this device is in the server's encryption.
async fn is_open(app: &Raindrop, id: &str) -> Arc<OpenServer> {
    let standing = app.server(id).expect("the server").standing();
    let open = until(standing, |standing| match &standing.connection {
        Connection::Open(open) if !standing.trying => Some(open.clone()),
        _ => None,
    });
    let open = open.await;
    until(open.groups(), |groups| groups.as_ref().map(|_| ())).await;
    open
}

/// The id of the channel that Bob made to talk in.
async fn general(open: &OpenServer) -> String {
    until(open.channels().list().watch(), |list| {
        let mut channels = list.ready()?.channels.iter();
        let general = channels.find(|channel| channel.name == "general");
        general.map(|channel| channel.id.clone())
    })
    .await
}

/// Makes a few channels, and returns the id of the one to talk in.
async fn furnish(open: &OpenServer) -> String {
    let channels = open.channels();
    let make = async |name: &str, kind| channels.create(name, kind).await.expect("a channel");
    let general = make("general", ChannelKind::Text).await;
    let recipes = make("recipes", ChannelKind::Text).await;
    make("Lounge", ChannelKind::Voice).await;
    let release = make("release-notes", ChannelKind::Text).await;
    channels.create_category("Projects").await.expect("a category");
    let list = until(channels.list().watch(), |list| {
        list.ready().filter(|list| !list.categories.is_empty()).cloned()
    });
    let projects = list.await.categories.remove(0).id;
    let done = async {
        channels.move_channel(&release, Some(&projects), None).await?;
        channels
            .set_topic(
                &general,
                "Everything that has no place of its own, and a word of welcome",
            )
            .await?;
        channels.set_disappearing(&recipes, Some(7 * 24 * 60 * 60)).await
    };
    done.await.expect("the channels are arranged");
    general
}

/// Greets everybody who writes in `channel`, and answers each question they have afterwards.
async fn talk(open: Arc<OpenServer>, channel: String, folder: std::path::PathBuf) {
    let chat = open.chat(&channel);
    let me = open.session.user.user_id.clone();
    // Bob is in the channel's encryption before anybody else comes.
    say(&chat, "The kettle is on.").await;
    let mut greeted = HashSet::new();
    let mut heard = HashSet::new();
    let mut timeline = chat.timeline();
    loop {
        let news = {
            let now = timeline.borrow_and_update();
            let messages = now.ready().into_iter().flat_map(|timeline| &timeline.messages);
            messages
                .filter(|message| message.author != me && message.text().is_some())
                .find(|message| !heard.contains(&message.id))
                .cloned()
        };
        if let Some(message) = news {
            heard.insert(message.id.clone());
            if greeted.insert(message.author.clone()) {
                greet(&open, &chat, &message, &folder).await;
            } else if message.text().is_some_and(|text| text.ends_with('?')) {
                // Whoever asked has the time to look away, and to be told of it.
                sleep(Duration::from_secs(5)).await;
                say(&chat, "Yes, any time.").await;
            }
        } else if timeline.changed().await.is_err() {
            return;
        }
    }
}

async fn say(chat: &Chat, text: &str) {
    let draft = Draft {
        text: text.into(),
        ..Draft::default()
    };
    chat.send(draft).await.expect("it is sent");
}

/// The newest message that says this.
async fn said(chat: &Chat, text: &str) -> Arc<Message> {
    let find = |timeline: &Reading<Arc<Timeline>>| {
        let mut messages = timeline.ready()?.messages.iter().rev();
        messages.find(|message| message.text() == Some(text)).cloned()
    };
    until(chat.timeline(), find).await
}

async fn greet(open: &OpenServer, chat: &Chat, hello: &Message, folder: &Path) {
    let friend = hello.author.clone();
    let name = until(open.roster().watch(), |roster| {
        let member = roster.ready()?.iter().find(|member| member.id == friend)?;
        Some(member.username.clone())
    });
    let name = name.await;
    if name == teller::DORA {
        // She is of the house, and nobody waits for what would come in between.
        return;
    }
    let text = format!("Welcome, @{name}! Make yourself at home.");
    let mentions = mentions::find(&text, |found| (found == name.to_lowercase()).then(|| friend.clone()));
    let draft = Draft {
        text,
        mentions,
        reply_to: Some(hello.id.clone()),
        files: Vec::new(),
    };
    chat.send(draft).await.expect("a welcome");
    chat.toggle_reaction(hello, "👍").await.expect("a reaction");
    chat.toggle_reaction(hello, "🎉").await.expect("another");

    say(chat, "There is soup in the kitchn.").await;
    let soup = said(chat, "There is soup in the kitchn.").await;
    let edited = chat.edit(&soup, "There is soup in the kitchen.", Vec::new());
    edited.await.expect("an edit");
    say(
        chat,
        "The rest is a longer story, so it takes a few lines to tell. It has a beginning, which was on a Tuesday, and \
         a middle, in which somebody forgot the key, and it does not end until everybody has found a chair.\n\nThat \
         was all of it.",
    )
    .await;

    let file = |name: &str, bytes: Vec<u8>| {
        let path = folder.join(name);
        std::fs::write(&path, &bytes).expect("a file");
        OutgoingFile {
            path,
            name: name.into(),
            size: bytes.len() as u64,
        }
    };
    let pictures = Draft {
        text: "The view from here:".into(),
        files: vec![
            file("evening.png", files::picture(1200, 800)),
            file("clouds.mp4", include_bytes!("clouds.mp4").to_vec()),
        ],
        ..Draft::default()
    };
    chat.send(pictures).await.expect("a picture");
    let notes = Draft {
        files: vec![
            file("shopping list.txt", b"milk\nflour\ntwo lemons\n".to_vec()),
            file("bell.wav", files::sound(3)),
        ],
        ..Draft::default()
    };
    chat.send(notes).await.expect("the files");
    let welcome = said(chat, &format!("Welcome, @{name}! Make yourself at home.")).await;
    if let Some(pins) = chat.pins() {
        pins.pin(&welcome.id).await.expect("a pin");
    }

    // A word apart, once they have had the time to come into the channel's encryption.
    let direct = open.channels().open_direct(&friend).await.expect("a direct channel");
    let apart = open.chat(&direct);
    say(&apart, "Between the two of us: the good chair is by the window.").await;
    say(chat, LAST_WORDS).await;
    for _ in 0..8 {
        chat.typed();
        sleep(Duration::from_secs(3)).await;
    }
}
