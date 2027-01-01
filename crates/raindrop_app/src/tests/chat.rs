//! Channels and what is said in them, by people who each have a device.

use super::*;
use crate::{
    ChatBody, ChatRow, ChatView, Composer, ComposerKey, FileLook, FileState, MainPane, MessageRow, ServerView,
    SidebarChannel, SidebarList, SidebarSection, SpanLook,
};

impl Device {
    /// Somebody new, who joins `server`.
    pub(super) async fn of(server: &RaindropServer, username: &str) -> Self {
        let device = Self::new();
        device.begins().await;
        device.joins(server, "Home", username).await;
        device
    }

    pub(super) fn view(&self) -> Arc<ServerView> {
        match self.app.home().content {
            Content::Server { view } => view,
            _ => panic!("no server is open"),
        }
    }

    /// Waits until `found` has an answer. `what` is said when it never does.
    pub(super) async fn waits<T>(&self, what: &str, mut found: impl FnMut() -> Option<T>) -> T {
        let search = async {
            loop {
                if let Some(answer) = found() {
                    return answer;
                }
                pause().await;
            }
        };
        match timeout(SOON, search).await {
            Ok(answer) => answer,
            Err(_) => panic!("no {what}, but {:#?} {:#?}", self.view().sidebar(), self.rows()),
        }
    }

    fn sections(&self) -> Vec<SidebarSection> {
        match self.view().sidebar().list {
            SidebarList::Channels { sections, .. } => sections,
            _ => Vec::new(),
        }
    }

    pub(super) fn listed(&self, name: &str) -> Option<SidebarChannel> {
        let mut channels = self.sections().into_iter().flat_map(|section| section.channels);
        channels.find(|channel| channel.title == name)
    }

    /// The conversation in the channel with this name, once it is the one that is shown.
    pub(super) async fn chat(&self, channel: &str) -> Arc<ChatView> {
        self.waits(channel, || match self.view().main() {
            MainPane::Chat { chat } if chat.state().title == channel => Some(chat),
            _ => None,
        })
        .await
    }

    pub(super) fn rows(&self) -> Vec<(String, ChatRow)> {
        let MainPane::Chat { chat } = self.view().main() else {
            return Vec::new();
        };
        let marks = chat.rows().rows.into_iter();
        marks
            .filter_map(|mark| Some((mark.id.clone(), chat.clone().row(&mark.id)?)))
            .collect()
    }

    /// The message that `is_it`, with its id.
    async fn message(&self, what: &str, is_it: impl Fn(&MessageRow) -> bool) -> (String, MessageRow) {
        let find = || {
            self.rows().into_iter().find_map(|(id, row)| match row {
                ChatRow::Message { message } if is_it(&message) => Some((id, *message)),
                _ => None,
            })
        };
        self.waits(what, find).await
    }

    /// The message that says this, once the server has it.
    pub(super) async fn reads(&self, text: &str) -> (String, MessageRow) {
        self.message(text, |message| words(&message.text) == text && !message.is_sending)
            .await
    }

    async fn composes(&self, chat: &ChatView, what: &str, is_it: impl Fn(&Composer) -> bool) -> Composer {
        self.waits(what, || Some(chat.composer()).filter(|composer| is_it(composer)))
            .await
    }

    /// Waits until this device can read what is said from now on.
    pub(super) async fn is_ready(&self, chat: &ChatView) {
        self.waits("conversation", || {
            matches!(chat.state().body, ChatBody::Empty { .. }).then_some(())
        })
        .await;
    }

    pub(super) async fn sends(&self, chat: &Arc<ChatView>, text: &str) -> String {
        self.composes(chat, "place to write", |composer| composer.can_send)
            .await;
        write(chat, text, "");
        chat.clone().send();
        self.reads(text).await.0
    }
}

/// What a UI does from its own thread, on which nothing of the core's runs.
fn outside<T: Send>(act: impl FnOnce() -> T + Send) -> T {
    std::thread::scope(|threads| threads.spawn(act).join().unwrap())
}

fn write(chat: &ChatView, before: &str, after: &str) {
    outside(|| chat.write(chat.composer().version, before.into(), after.into()));
}

fn key(chat: &Arc<ChatView>, key: ComposerKey) -> bool {
    outside(|| chat.clone().key(key))
}

fn actions(message: &MessageRow) -> Vec<&str> {
    message.actions.iter().map(|action| action.id.as_str()).collect()
}

fn menu(channel: &SidebarChannel) -> Vec<&str> {
    channel.menu.iter().map(|item| item.id.as_str()).collect()
}

#[tokio::test(flavor = "multi_thread")]
async fn channels_are_made_changed_and_put_in_order() {
    let Some(server) = RaindropServer::start(&[]) else {
        return;
    };
    // Whoever is first owns the server.
    let ana = Device::of(&server, "ana").await;
    let view = ana.view();
    let buttons = ana.waits("buttons", || match view.sidebar().list {
        SidebarList::Empty { buttons, .. } if !buttons.is_empty() => Some(buttons),
        _ => None,
    });
    assert_eq!(buttons.await.len(), 2);
    assert!(matches!(view.main(), MainPane::Nothing { .. }));
    let sidebar = view.sidebar();
    assert_eq!((sidebar.title.as_str(), sidebar.person.name.as_str()), ("Home", "ana"));

    view.clone().press("text".into());
    ana.write("Channel name", "two words").await;
    ana.press("Create").await;
    ana.sees("may only contain letters").await;
    ana.write("Channel name", "general").await;
    ana.press("Create").await;
    let chat = ana.chat("general").await;
    let title = ana.waits("a welcome", || match chat.state().body {
        ChatBody::Empty { title, .. } => Some(title),
        _ => None,
    });
    assert_eq!(title.await, "Welcome to #general");
    assert_eq!(chat.composer().example, "Message #general");

    // The one that was just made is the one that opens.
    view.clone().press("text".into());
    ana.write("Channel name", "food").await;
    ana.press("Create").await;
    ana.chat("food").await;
    let food = ana.listed("food").unwrap();
    assert!(food.selected);
    assert_eq!(menu(&food), ["disappearing", "rename", "topic", "up", "delete"]);
    let general = ana.listed("general").unwrap();
    assert!(menu(&general).contains(&"down"));

    view.clone().pick(general.id.clone(), "down".into());
    let titles = || -> Vec<_> {
        let sections = ana.sections();
        sections[0]
            .channels
            .iter()
            .map(|channel| channel.title.clone())
            .collect()
    };
    ana.waits("another order", || (titles() == ["food", "general"]).then_some(()))
        .await;

    view.clone().press("category".into());
    ana.write("Name", "Plans").await;
    ana.press("Create").await;
    let plans = ana.waits("a category", || {
        ana.sections().into_iter().find(|section| section.title == "Plans")
    });
    let plans = plans.await;
    view.clone().move_channel(food.id.clone(), plans.id.clone(), None);
    let moved = || {
        let sections = ana.sections().into_iter();
        let mut plans = sections.filter(|section| section.title == "Plans");
        (plans.next()?.channels.first()?.title == "food").then_some(())
    };
    ana.waits("food among the plans", moved).await;
    view.clone().pick(food.id.clone(), "move".into());
    ana.press("No category").await;
    ana.waits("food outside", || (titles() == ["general", "food"]).then_some(()))
        .await;

    view.clone().pick(food.id.clone(), "topic".into());
    ana.write("What this channel is about", "Lunch, mostly").await;
    ana.press("Save").await;
    let chat = ana.chat("food").await;
    ana.waits("the topic", || {
        chat.state().topic.filter(|topic| topic == "Lunch, mostly")
    })
    .await;
    view.clone().pick(food.id.clone(), "disappearing".into());
    let screen = ana.sees("Messages disappear after").await;
    screen.choose("after", &(7 * 24 * 60 * 60).to_string());
    ana.finds("a week", |page| {
        let mut rows = page.sections.iter().flat_map(|section| &section.rows);
        rows.any(|row| matches!(row, Row::Choice { chosen, .. } if chosen == "604800"))
    })
    .await;
    ana.press("Save").await;
    let timer = ana.waits("a timer", || chat.state().timer).await;
    assert_eq!((timer.label.as_str(), timer.can_change), ("1 week", true));
    assert_eq!(ana.listed("food").unwrap().menu[0].detail.as_deref(), Some("1 week"));

    view.clone().pick(food.id, "delete".into());
    ana.sees("Delete #food?").await;
    ana.press("Delete").await;
    ana.chat("general").await;
    view.clone().pick(plans.id, "delete".into());
    ana.press("Delete").await;
    ana.waits("one section less", || (ana.sections().len() == 2).then_some(()))
        .await;
}

#[tokio::test(flavor = "multi_thread")]
async fn two_people_talk() {
    let Some(server) = RaindropServer::start(&[]) else {
        return;
    };
    let ana = Device::of(&server, "ana").await;
    ana.view().press("text".into());
    ana.write("Channel name", "general").await;
    ana.press("Create").await;
    let anas = ana.chat("general").await;
    let bob = Device::of(&server, "bob").await;
    let bobs = bob.chat("general").await;
    bob.is_ready(&bobs).await;

    ana.sends(&anas, "hello").await;
    // Her name may come after what she says.
    let is_hers = |message: &MessageRow| words(&message.text) == "hello" && message.author == "ana";
    let (hello, shown) = bob.message("hello", is_hers).await;
    assert_eq!(shown.avatar.as_ref().unwrap().initial, "A");
    assert_eq!(actions(&shown), ["reply", "report"]);
    assert!(matches!(&bob.rows()[0].1, ChatRow::Day { .. }));

    // A name is completed with the keys.
    write(&bobs, "sure, @a", " !");
    let offered = bob
        .composes(&bobs, "an offer", |composer| !composer.offers.is_empty())
        .await;
    assert_eq!(offered.offers[0].name, "ana");
    assert!(offered.offers[0].is_online);
    assert!(key(&bobs, ComposerKey::Escape));
    bob.composes(&bobs, "no offer", |composer| composer.offers.is_empty())
        .await;
    assert!(!key(&bobs, ComposerKey::Enter), "it sends");
    write(&bobs, "sure, ", " !");
    write(&bobs, "sure, @a", " !");
    bob.composes(&bobs, "the offer again", |composer| !composer.offers.is_empty())
        .await;
    assert!(key(&bobs, ComposerKey::Tab));
    let composer = bob
        .composes(&bobs, "the whole name", |composer| composer.offers.is_empty())
        .await;
    assert_eq!(
        (composer.before.as_str(), composer.after.as_str()),
        ("sure, @ana ", "!")
    );

    bobs.clone().act(hello.clone(), "reply".into());
    bob.composes(&bobs, "what it answers", |composer| {
        composer
            .about
            .as_ref()
            .is_some_and(|about| about.text == "Replying to ana: hello")
    })
    .await;
    bobs.clone().send();
    let (sure, shown) = ana.reads("sure, @ana !").await;
    assert!(shown.mentions_you);
    let looks: Vec<_> = shown.text.iter().map(|span| span.look).collect();
    assert_eq!(looks, [SpanLook::Plain, SpanLook::MentionOfYou, SpanLook::Plain]);
    let reply = shown.reply.unwrap();
    assert_eq!((reply.author.as_deref(), reply.text.as_str()), (Some("ana"), "hello"));

    // The next goes on from it, and is changed with the arrow key.
    bob.sends(&bobs, "one mor").await;
    let (_, shown) = ana.reads("one mor").await;
    assert_eq!((shown.author.as_str(), shown.avatar), ("bob", None));
    bob.composes(&bobs, "an empty place", |composer| composer.before.is_empty())
        .await;
    write(&bobs, "a thought", "");
    assert!(!key(&bobs, ComposerKey::Up));
    write(&bobs, "", "");
    assert!(key(&bobs, ComposerKey::Up));
    let composer = bob.composes(&bobs, "the message", |composer| composer.is_editing).await;
    assert_eq!(composer.before, "one mor");
    write(&bobs, "one more", "");
    bobs.clone().send();
    let (more, shown) = ana.reads("one more").await;
    assert!(shown.is_edited);
    anas.clone().act(more, "edits".into());
    ana.sees("one mor").await;
    ana.press("Report this version").await;
    ana.sees("Report message?").await;
    ana.press("Cancel").await;

    anas.clone().react(sure.clone(), "👍".into());
    let has_thumb = |message: &MessageRow| {
        message
            .reactions
            .iter()
            .any(|chip| chip.emoji == "👍" && chip.names == "ana")
    };
    let (_, shown) = bob.message("a thumb", has_thumb).await;
    assert!(!shown.reactions[0].is_mine && shown.can_react);

    // Ana runs the server, so she may pin and delete.
    anas.clone().act(sure.clone(), "pin".into());
    bob.message("a pin", |message| message.is_pinned).await;
    bob.app.clone().press_tool("messages.pins".into());
    bob.sees("sure, @ana !").await;
    bob.press("sure, @ana !").await;
    let (_, shown) = bob.message("what it leads to", |message| message.is_highlighted).await;
    assert_eq!(words(&shown.text), "sure, @ana !");
    assert_eq!(bobs.rows().aim.row, Some(sure.clone()));
    anas.clone().act(sure, "delete".into());
    ana.sees("nobody keeps a copy").await;
    ana.press("Delete").await;
    let is_deleted = |message: &MessageRow| message.note.as_ref().is_some_and(|note| note.text == "Message deleted");
    bob.message("the deleted one", is_deleted).await;

    bobs.clone().press("search".into());
    let screen = bob.sees("Type at least two characters").await;
    screen.write("query", "hel".into());
    bob.press("hello").await;
    bob.message("what was found", |message| {
        message.is_highlighted && words(&message.text) == "hello"
    })
    .await;
}

#[tokio::test(flavor = "multi_thread")]
async fn files_are_sent_shown_and_saved() {
    let Some(server) = RaindropServer::start(&[]) else {
        return;
    };
    let ana = Device::of(&server, "ana").await;
    ana.view().press("text".into());
    ana.write("Channel name", "general").await;
    ana.press("Create").await;
    let anas = ana.chat("general").await;
    let bob = Device::of(&server, "bob").await;
    let bobs = bob.chat("general").await;
    bob.is_ready(&bobs).await;

    let folder = tempfile::tempdir().unwrap();
    // The smallest picture there is.
    let gif = b"GIF89a\x01\0\x01\0\x80\0\0\xff\xff\xff\0\0\0!\xf9\x04\0\0\0\0\0,\0\0\0\0\x01\0\x01\0\0\x02\x02D\x01\0;";
    let file = |name: &str, bytes: &[u8]| {
        let path = folder.path().join(name);
        std::fs::write(&path, bytes).unwrap();
        PickedFile {
            name: name.into(),
            path: path.to_str().unwrap().into(),
        }
    };
    ana.composes(&anas, "a way to add files", |composer| composer.can_attach)
        .await;
    *ana.machine.picks.lock() = vec![
        file("dot.gif", gif),
        file("notes.txt", b"milk"),
        file("fake.png", b"text"),
    ];
    anas.clone().attach();
    let composer = ana
        .composes(&anas, "two files", |composer| composer.files.len() == 2)
        .await;
    assert_eq!(composer.files[1].label, "notes.txt · 4 B");
    assert!(composer.files[0].picture.is_some());
    ana.waits("a refusal", || {
        ana.is_told("fake.png: This .png file is not what its name says.")
            .then_some(())
    })
    .await;
    write(&anas, "look", "");
    anas.clone().send();

    let (_, shown) = bob
        .message("a picture", |message| {
            let picture = message.files.first();
            picture.is_some_and(|picture| matches!(picture.state, FileState::Ready { .. }))
        })
        .await;
    assert_eq!(words(&shown.text), "look");
    let [picture, notes] = &shown.files[..] else {
        panic!("two files")
    };
    assert!(matches!(
        picture.look,
        FileLook::Image {
            width: 80.,
            height: 60.
        }
    ));
    assert_eq!((notes.look, notes.can_save), (FileLook::Card, true));

    bobs.files().show(&picture.id);
    let viewer = bob.waits("the picture alone", || bob.app.window().viewer).await;
    assert_eq!(std::fs::read(viewer.path).unwrap(), gif);
    bob.app.close_viewer();

    *bob.machine.saves_to.lock() = Some(folder.path().join("saved"));
    std::fs::create_dir(folder.path().join("saved")).unwrap();
    bobs.files().save(&notes.id);
    bob.waits("a word that it is saved", || {
        bob.is_told("Saved notes.txt.").then_some(())
    })
    .await;
    assert_eq!(std::fs::read(folder.path().join("saved/notes.txt")).unwrap(), b"milk");
}
