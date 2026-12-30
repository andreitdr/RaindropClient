//! Conversations between people on a real server, each with the whole app running.

use std::fs;

use raindrop_proto::v1::GetHistoryRequest;
use raindrop_testing::RaindropServer;

use super::*;
use crate::{
    channels::ChannelKind,
    files::OutgoingFile,
    messages::mentions,
    net::Lost,
    testing::{Resident, until},
};

struct Side {
    who: Resident,
    chat: Chat,
}

impl Side {
    fn new(who: Resident, channel: &str) -> Self {
        let chat = who.open.chat(channel);
        Self { who, chat }
    }

    /// Waits until the timeline is as `found` wants it.
    async fn sees<F>(&self, mut found: impl FnMut(&Timeline) -> Option<F>) -> F {
        until(self.chat.timeline(), |shown| found(shown.ready()?)).await
    }

    async fn reads(&self, texts: &[&str]) {
        let mut last = Vec::new();
        let shows = self.sees(|timeline| {
            last = texts_of(timeline);
            (last == texts).then_some(())
        });
        let shows = std::panic::AssertUnwindSafe(shows);
        if futures_util::FutureExt::catch_unwind(shows).await.is_err() {
            panic!("{last:?} is shown, not {texts:?}");
        }
    }

    async fn message(&self, text: &str) -> Arc<Message> {
        self.sees(|timeline| {
            let message = timeline.messages.iter().find(|message| message.text() == Some(text));
            message.cloned()
        })
        .await
    }

    async fn send(&self, text: &str) {
        self.chat.send(says(text)).await.unwrap();
    }

    fn timeline(&self) -> Arc<Timeline> {
        self.chat.timeline().borrow().ready().unwrap().clone()
    }

    fn lose(&self, call: &'static str, lost: Lost) {
        self.who.open.session.api.faults.lose(call, lost);
    }
}

fn says(text: &str) -> Draft {
    Draft {
        text: text.into(),
        ..Default::default()
    }
}

fn texts_of(timeline: &Timeline) -> Vec<String> {
    let shown = |message: &Arc<Message>| message.text().map_or(format!("{:?}", message.body), str::to_owned);
    timeline.messages.iter().map(shown).collect()
}

/// Ana, who owns the server, and Bob, both looking at the same channel.
async fn two(settings: &[(&str, &str)]) -> Option<(RaindropServer, Side, Side, String)> {
    let server = RaindropServer::start(settings)?;
    let ana = Resident::join(&server, "ana").await;
    let bob = Resident::join(&server, "bob").await;
    let channel = ana.open.channels().create("general", ChannelKind::Text).await.unwrap();
    let ana = Side::new(ana, &channel);
    ana.reads(&[]).await;
    ana.send("hello").await;
    let bob = Side::new(bob, &channel);
    bob.reads(&["hello"]).await;
    Some((server, ana, bob, channel))
}

#[tokio::test(flavor = "multi_thread")]
async fn people_talk_change_their_words_and_react() {
    let Some((_server, ana, bob, channel)) = two(&[]).await else {
        return;
    };
    assert!(bob.chat.takes_updates());
    let hello = bob.message("hello").await;
    let mut answer = says("hi @ana");
    answer.reply_to = Some(hello.id.clone());
    let me = ana.who.id().to_owned();
    answer.mentions = mentions::find(&answer.text, |name| (name == "ana").then(|| me.clone()));
    bob.chat.send(answer).await.unwrap();
    let answer = ana.message("hi @ana").await;
    assert_eq!(answer.reply_to(), Some(hello.id.as_str()));
    assert!(answer.mentions_member(ana.who.id()));
    bob.reads(&["hello", "hi @ana"]).await;
    assert!(bob.timeline().pending.is_empty());

    let hello = ana.message("hello").await;
    ana.chat.edit(&hello, "hello all", Vec::new()).await.unwrap();
    bob.reads(&["hello all", "hi @ana"]).await;
    assert!(bob.message("hello all").await.is_edited());

    let hello = bob.message("hello all").await;
    bob.chat.toggle_reaction(&hello, "👍").await.unwrap();
    ana.chat.toggle_reaction(&hello, "👍").await.unwrap();
    let reactions = |timeline: &Timeline, count: usize| {
        let reactions = timeline.messages[0].reactions();
        (reactions.first().map_or(0, |reaction| reaction.members.len()) == count).then_some(())
    };
    ana.sees(|timeline| reactions(timeline, 2)).await;
    bob.sees(|timeline| reactions(timeline, 2)).await;
    bob.chat.toggle_reaction(&hello, "👍").await.unwrap();
    ana.sees(|timeline| reactions(timeline, 1)).await;
    let answer = ana.message("hi @ana").await;
    assert!(!answer.can_be_deleted(ana.who.id(), false));
    // The owner may.
    ana.chat.delete(&answer.id).await.unwrap();
    bob.reads(&["hello all", "Deleted"]).await;
    ana.reads(&["hello all", "Deleted"]).await;

    // Somebody who opens it later sees it as it is now.
    let again = bob.who.open.chat(&channel);
    let shown = until(again.timeline(), |shown| shown.ready().cloned()).await;
    assert_eq!(texts_of(&shown), ["hello all", "Deleted"]);
    assert_eq!(shown.messages[0].reactions().len(), 1);

    bob.chat.typed();
    let writers = until(ana.chat.writers(), |writers| {
        (!writers.is_empty()).then(|| writers.clone())
    })
    .await;
    assert_eq!(writers, [bob.who.id()]);
    bob.send("done").await;
    until(ana.chat.writers(), |writers| writers.is_empty().then_some(())).await;
}

#[tokio::test(flavor = "multi_thread")]
async fn what_does_not_get_there_waits_for_the_person() {
    let Some((_server, ana, bob, channel)) = two(&[]).await else {
        return;
    };
    // Written before the messages are here, it waits for them.
    let early = ana.who.open.chat(&channel);
    early.send(says("early")).await.unwrap();
    bob.reads(&["hello", "early"]).await;
    ana.message("early").await;
    ana.chat.delete(&ana.message("early").await.id).await.unwrap();
    bob.reads(&["hello", "Deleted"]).await;

    ana.lose("send_encrypted_message", Lost::Request);
    let failed = ana.chat.send(says("lost")).await.unwrap_err();
    assert!(matches!(failed, ChatError::Group(GroupError::Api(error)) if error.is_network()));
    let pending = ana.timeline().pending.clone();
    assert!(pending.len() == 1 && pending[0].has_failed);
    ana.chat.retry(&pending[0].id).await.unwrap();
    bob.reads(&["hello", "Deleted", "lost"]).await;
    assert!(ana.timeline().pending.is_empty());

    // The server had it, and says so by the event.
    ana.lose("send_encrypted_message", Lost::Answer);
    let _ = ana.chat.send(says("once")).await;
    ana.sees(|timeline| timeline.pending.is_empty().then_some(())).await;
    bob.reads(&["hello", "Deleted", "lost", "once"]).await;
    ana.reads(&["hello", "Deleted", "lost", "once"]).await;

    ana.lose("send_encrypted_message", Lost::Request);
    let _ = ana.chat.send(says("never mind")).await;
    ana.chat.discard(&ana.timeline().pending[0].id);
    assert!(ana.timeline().pending.is_empty());

    let hello = ana.message("hello").await;
    ana.lose("send_message_update", Lost::Request);
    assert!(ana.chat.edit(&hello, "changed", Vec::new()).await.is_err());
    ana.chat.toggle_reaction(&hello, "👍").await.unwrap();
    ana.lose("delete_message_update", Lost::Request);
    assert!(ana.chat.toggle_reaction(&hello, "👍").await.is_err());
    let hello = ana.message("hello").await;
    assert_eq!((hello.is_edited(), hello.reactions().len()), (false, 1));
}

#[tokio::test(flavor = "multi_thread")]
async fn old_messages_are_read_back_and_jumped_to() {
    let Some((_server, ana, bob, channel)) = two(&[]).await else {
        return;
    };
    drop(bob.chat);
    for i in 1..=230 {
        ana.send(&format!("{i}")).await;
    }
    let bob = Side::new(bob.who, &channel);
    let has = |count| move |timeline: &Timeline| (timeline.messages.len() == count).then_some(());
    bob.sees(has(50)).await;
    assert!(bob.timeline().has_older());
    let (one, two) = tokio::join!(bob.chat.load_older(), bob.chat.load_older());
    assert!(one.is_ok() && two.is_ok());
    assert_eq!(bob.timeline().messages.len(), 100, "asked twice, read once");
    assert_eq!(bob.timeline().messages[0].text(), Some("131"));

    let request = GetHistoryRequest {
        channel_id: channel.clone(),
        limit: Some(100),
        ..Default::default()
    };
    let mut oldest = bob.who.open.session.api.get_history(request.clone()).await.unwrap();
    while let Some(before) = oldest.next_cursor.take() {
        let request = GetHistoryRequest {
            before: Some(before),
            ..request.clone()
        };
        oldest = bob.who.open.session.api.get_history(request).await.unwrap();
    }
    let oldest = &oldest.messages[0].message_id;
    let bob = Side::new(bob.who, &channel);
    assert!(bob.chat.find(oldest).await);
    let there = bob.timeline();
    assert!(there.is_detached() && !there.has_older());
    assert_eq!(there.messages[0].text(), Some("hello"));
    // It would leave a hole.
    ana.send("new").await;
    while bob.timeline().is_detached() {
        assert!(!texts_of(&bob.timeline()).contains(&"new".to_owned()));
        bob.chat.load_newer().await.unwrap();
    }
    bob.message("new").await;
    assert_eq!(bob.timeline().messages.len(), 232);
    assert!(!bob.chat.find("00000000-0000-0000-0000-000000000000").await);

    bob.chat.start_over();
    bob.sees(has(50)).await;
    let search = bob.who.open.search();
    let hits = search.find("hel", std::slice::from_ref(&channel), 10, 0).await.unwrap();
    assert_eq!(hits.len(), 1);
    assert_eq!((&hits[0].message, hits[0].author.as_str()), (oldest, ana.who.id()));
    assert_eq!(hits[0].snippet, format!("{MATCH_START}hello{MATCH_END}"));
    assert!(search.find("hel", &[], 10, 0).await.unwrap().is_empty());
}

#[tokio::test(flavor = "multi_thread")]
async fn a_message_carries_files_and_can_be_pinned_and_reported() {
    let Some((_server, ana, bob, _)) = two(&[]).await else {
        return;
    };
    let file = |name: &str, bytes: &[u8]| {
        let path = ana.who.folder.path().join(name);
        fs::write(&path, bytes).unwrap();
        OutgoingFile {
            path,
            name: name.into(),
            size: bytes.len() as u64,
        }
    };
    let mut draft = says("look");
    draft.files = vec![file("a.txt", b"first"), file("b.txt", b"second")];
    // The first is there already when the second fails, and is not sent again.
    ana.lose("complete_upload", Lost::Request);
    let failed = ana.chat.send(draft).await.unwrap_err();
    assert!(matches!(failed, ChatError::File(FileError::Api(_))), "{failed:?}");
    let pending = ana.timeline().pending[0].clone();
    ana.chat.retry(&pending.id).await.unwrap();

    let look = bob.message("look").await;
    let names: Vec<_> = look.attachments.iter().map(|file| file.file.name.as_str()).collect();
    assert_eq!(names, ["a.txt", "b.txt"]);
    assert!(look.attachments.iter().all(|file| !file.is_misnamed()));
    let second = look.attachments[1].received().unwrap();
    let opened = bob.who.open.files().open(&second, false, &|_| {}).await.unwrap();
    assert_eq!(fs::read(opened).unwrap(), b"second");

    let pins = ana.chat.pins().unwrap();
    pins.pin(&look.id).await.unwrap();
    let seen = bob.chat.pins().unwrap();
    let pinned = until(seen.list().watch(), |pins| pins.ready()?.first().cloned()).await;
    assert_eq!(pinned.pinned_by, ana.who.id());
    let read = bob.chat.read(vec![pinned.message]).await.unwrap();
    assert_eq!(read[0].text(), Some("look"));
    assert!(seen.has(&look.id));
    pins.unpin(&look.id).await.unwrap();
    until(seen.list().watch(), |pins| pins.ready()?.is_empty().then_some(())).await;

    assert!(look.can_be_reported());
    let reported = bob.chat.report(&look, None, Some("rude".into()), true).await;
    reported.unwrap();
    let hello = ana.message("hello").await;
    ana.chat.edit(&hello, "worse", Vec::new()).await.unwrap();
    let worse = bob.message("worse").await;
    let edit = worse.edits().next_back();
    bob.chat.report(&worse, edit, None, false).await.unwrap();
}
