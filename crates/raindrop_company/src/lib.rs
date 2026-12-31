//! A server with Bob on it, who has made a few channels, and who has a lot to say to whoever writes in the first of
//! them. The three UIs are looked at with him.

mod files;

use std::{collections::HashSet, net::SocketAddr, path::Path, sync::Arc, time::Duration};

use futures_util::future::BoxFuture;
use raindrop_core::{
    app::{Host, Raindrop},
    channels::ChannelKind,
    chat::{Chat, Draft, Message, Timeline},
    device_sync::finding::NoDiscovery,
    files::{OutgoingFile, Still, Stills},
    identity::vault::Vault,
    messages::mentions,
    servers::{Connecting, Connection, OpenServer, ThisDevice, followed::Reading, sign_in::Answers},
    storage::MemoryKeystore,
};
use raindrop_testing::{RaindropServer, SOON};
use tempfile::TempDir;
use tokio::{
    sync::watch,
    task::JoinHandle,
    time::{sleep, timeout},
};

/// What Bob ends with, so that whoever waits for him knows that he is done.
pub const LAST_WORDS: &str = "Say something back whenever you like.";

pub struct Company {
    server: RaindropServer,
    /// Bob, who goes on for as long as this.
    talking: JoinHandle<()>,
    _app: Arc<Raindrop>,
    _folder: TempDir,
}

impl Drop for Company {
    fn drop(&mut self) {
        self.talking.abort();
    }
}

impl Company {
    /// `None` without the server that `tool/test-server.sh` builds.
    pub async fn start(settings: &[(&str, &str)]) -> Option<Self> {
        // Off unless the owner says so, and there is more to see with them.
        let settings: Vec<_> = [("notifications.enabled", "true")]
            .iter()
            .chain(settings)
            .copied()
            .collect();
        let server = RaindropServer::start(&settings)?;
        let folder = tempfile::tempdir().expect("a folder");
        let (app, open) = join(&server, &folder).await;
        let general = furnish(&open).await;
        let talking = tokio::spawn(talk(open, general, folder.path().to_owned()));
        Some(Self {
            server,
            talking,
            _app: Arc::new(app),
            _folder: folder,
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

async fn join(server: &RaindropServer, folder: &TempDir) -> (Raindrop, Arc<OpenServer>) {
    let host = Host {
        folder: folder.path().join("data"),
        cache: folder.path().join("cache"),
        keystore: Arc::new(MemoryKeystore::default()),
        device: ThisDevice {
            platform: "linux".into(),
            name: "Laptop".into(),
        },
        stills: Arc::new(OwnStills),
        discovery: Arc::new(NoDiscovery),
    };
    let app = Raindrop::start(host).expect("the app starts");
    let shared = &app.shared;
    shared.identity.create().expect("an identity");
    let person = shared.identity.current().expect("the identity");
    let (vault, port) = (Vault::default(), server.address().port());
    let connecting = Connecting::reach(shared.list.clone(), person, &vault, "127.0.0.1", port);
    let connecting = connecting.await.expect("the server answers");
    let answers = Answers {
        username: Some("bob"),
        ..Default::default()
    };
    let session = connecting.sign_in(answers).await.expect("Bob signs up");
    let id = app.add(connecting, session, "Home").await.expect("Bob joins");
    let standing = app.server(&id).expect("the server").standing();
    let open = until(standing, |standing| match &standing.connection {
        Connection::Open(open) if !standing.trying => Some(open.clone()),
        _ => None,
    });
    let open = open.await;
    until(open.groups(), |groups| groups.as_ref().map(|_| ())).await;
    app.show(&id).expect("it is noted");
    (app, open)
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
