//! Groups on a real server, each step made by hand so that what is missed is known.

use raindrop_proto::v1::{ChannelMessage, DeleteMessageRequest, GetHistoryRequest, GetHistoryResponse};
use raindrop_testing::RaindropServer;

use super::*;
use crate::{messages::payload::PayloadKind, net::Lost, servers::ClaimCode, testing::Member, time::now_ms};

struct Person {
    member: Member,
    groups: Arc<ChannelGroups>,
}

impl From<Member> for Person {
    fn from(member: Member) -> Self {
        let groups = ChannelGroups::new(&member.session, member.me.clone(), None);
        Self { member, groups }
    }
}

impl Person {
    async fn join(server: &RaindropServer, name: &str) -> Self {
        let person = Self::from(Member::join(server, name).await);
        person.connected().await;
        person
    }

    /// What happens each time the event stream opens.
    async fn connected(&self) {
        self.groups.groups.connected().await;
    }

    fn api(&self) -> &Api {
        &self.member.session.api
    }

    async fn try_to_send(&self, channel: &str, text: &str) -> Result<ChannelMessage> {
        let payload = Payload::new(PayloadKind::Text, text, "local", now_ms());
        let payload = self.groups.attest(channel, payload).await?;
        self.groups.send_message(channel, &payload).await
    }

    async fn send(&self, channel: &str, text: &str) -> ChannelMessage {
        self.try_to_send(channel, text).await.unwrap()
    }

    async fn change(&self, message: &ChannelMessage, kind: PayloadKind, body: &str) {
        let mut payload = Payload::new(kind, body, "local", now_ms());
        payload.target = Some(message.message_id.clone());
        let payload = self.groups.attest(&message.channel_id, payload).await.unwrap();
        let sent = self
            .groups
            .send_update(&message.channel_id, &message.message_id, &payload)
            .await;
        sent.unwrap();
    }

    async fn history(&self, channel: &str) -> Vec<ChannelMessage> {
        let (mut all, mut before) = (Vec::new(), None);
        loop {
            let request = GetHistoryRequest {
                channel_id: channel.to_owned(),
                before,
                ..Default::default()
            };
            let page: GetHistoryResponse = self.api().get_history(request).await.unwrap();
            all.splice(0..0, page.messages);
            before = page.next_cursor;
            if before.is_none() {
                return all;
            }
        }
    }

    async fn open(&self, message: &ChannelMessage) -> String {
        let Some(sealed) = Sealed::message(message) else {
            return "Deleted".into();
        };
        let opened = self.groups.open(vec![sealed]).await.unwrap().remove(0);
        match opened {
            Opened::Read { payload, .. } => payload.body,
            other => format!("{other:?}"),
        }
    }

    /// Everything in the channel, as this person reads it.
    async fn read(&self, channel: &str) -> Vec<String> {
        let mut texts = Vec::new();
        for message in self.history(channel).await {
            texts.push(self.open(&message).await);
        }
        texts
    }

    async fn generation(&self, channel: &str) -> i64 {
        self.groups.groups.turn().await.generation(channel).await.unwrap()
    }

    async fn epoch(&self, channel: &str) -> u64 {
        let mut turn = self.groups.groups.turn().await;
        let group = turn.group(channel).await.unwrap();
        turn.epoch(&group).await.unwrap()
    }

    fn lose(&self, call: &'static str, lost: Lost) {
        self.api().faults.lose(call, lost);
    }
}

/// Ana owns the server and Bob is on it. They share a channel with one message in it that both have read.
async fn two(settings: &[(&str, &str)]) -> Option<(RaindropServer, Person, Person, String)> {
    let server = RaindropServer::start(settings)?;
    let ana = Person::join(&server, "ana").await;
    let bob = Person::join(&server, "bob").await;
    let channel = ana.member.make_channel("general", "text").await;
    ana.send(&channel, "first").await;
    bob.connected().await;
    assert_eq!(bob.read(&channel).await, ["first"]);
    Some((server, ana, bob, channel))
}

#[tokio::test(flavor = "multi_thread")]
async fn a_channel_is_read_by_those_who_belong_from_when_they_came() {
    let Some((server, ana, bob, channel)) = two(&[]).await else {
        return;
    };
    let second = bob.send(&channel, "second").await;
    assert_eq!(ana.read(&channel).await, ["first", "second"]);
    assert_eq!(bob.read(&channel).await, ["first", "second"], "his own too");

    let carol = Person::join(&server, "carol").await;
    carol.groups.ensure_joined(&channel).await.unwrap();
    ana.send(&channel, "third").await;
    assert_eq!(carol.read(&channel).await, ["Unreadable", "Unreadable", "third"]);

    // What the server says about a message has to fit what the encryption proves.
    let someone_else = ChannelMessage {
        author_id: ana.member.me.user_id.clone(),
        ..second.clone()
    };
    assert_eq!(ana.open(&someone_else).await, "WrongAuthor");
    let another_device = ChannelMessage {
        sender_device_id: Some(ana.member.me.device_id.clone()),
        ..second
    };
    assert_eq!(ana.open(&another_device).await, "Unproven");
}

#[tokio::test(flavor = "multi_thread")]
async fn what_was_missed_is_read_whichever_is_opened_first() {
    let Some((_server, ana, bob, channel)) = two(&[]).await else {
        return;
    };
    let mut texts = vec!["first".to_owned()];
    for i in 0..60 {
        texts.push(format!("unread {i}"));
        let sent = ana.send(&channel, &texts[i + 1]).await;
        if i % 20 == 5 {
            ana.change(&sent, PayloadKind::Edit, "changed").await;
        }
    }
    bob.connected().await;
    // The newest first, as a notification has it.
    let history = bob.history(&channel).await;
    assert_eq!(bob.open(history.last().unwrap()).await, "unread 59");
    assert_eq!(bob.read(&channel).await, texts);
    let changes = history.iter().flat_map(|message| &message.updates).map(Sealed::update);
    let changes = bob.groups.open(changes.collect()).await.unwrap();
    assert_eq!(changes.len(), 3);
    assert!(
        changes
            .iter()
            .all(|change| matches!(change, Opened::Read { payload, .. } if payload.body == "changed"))
    );

    // Each epoch takes the keys of the last but one with it.
    for i in 0..5 {
        texts.push(format!("epoch {i}"));
        ana.send(&channel, texts.last().unwrap()).await;
        ana.groups.rotate(&channel).await.unwrap();
    }
    bob.connected().await;
    assert_eq!(bob.read(&channel).await, texts);
    assert_eq!(bob.epoch(&channel).await, ana.epoch(&channel).await);
    let keys = (
        bob.groups.media_key(&channel).await,
        ana.groups.media_key(&channel).await,
    );
    assert_eq!(keys.0.unwrap(), keys.1.unwrap(), "both take part in the same call");
}

/// An open conversation follows the stream by itself, and may be ahead of what the groups have heard.
#[tokio::test(flavor = "multi_thread")]
async fn whoever_is_ahead_of_the_stream_loses_nothing() {
    let Some((_server, ana, bob, channel)) = two(&[]).await else {
        return;
    };
    // Everything up to here was heard.
    let mut texts = vec!["first".to_owned()];
    for i in 0..70 {
        texts.push(format!("line {i}"));
        ana.send(&channel, &texts[i + 1]).await;
    }
    // A page of the newest, opened while the groups are still at the first.
    let history = bob.history(&channel).await;
    assert_eq!(bob.open(&history[40]).await, "line 39");
    assert_eq!(bob.read(&channel).await, texts);
}

#[tokio::test(flavor = "multi_thread")]
async fn a_channel_that_cannot_be_read_is_not_tried_for_every_message() {
    let Some((_server, ana, bob, channel)) = two(&[]).await else {
        return;
    };
    let mut texts = vec!["first".to_owned()];
    for i in 0..5 {
        texts.push(format!("line {i}"));
        ana.send(&channel, &texts[i + 1]).await;
    }
    let history = bob.history(&channel).await;
    let mut turn = bob.groups.groups.turn().await;
    turn.forget_heard();
    bob.lose("get_history", Lost::Request);
    bob.lose("get_history", Lost::Request);
    let mut put_off = HashSet::new();
    for message in &history[1..] {
        turn.hear_next(&Event::MessageCreated(message.clone()), &mut put_off)
            .await;
    }
    drop(turn);
    assert_eq!(bob.api().faults.left(), 1, "it was tried once");

    // Nor is any passed over later.
    let last = Sealed::message(&history[5]).unwrap();
    assert!(bob.groups.open(vec![last]).await.is_err());
    assert_eq!(bob.read(&channel).await, texts);
}

#[tokio::test(flavor = "multi_thread")]
async fn a_commit_whose_answer_is_lost_is_neither_made_twice_nor_forgotten() {
    let Some((_server, ana, bob, channel)) = two(&[]).await else {
        return;
    };
    let epoch = ana.epoch(&channel).await;

    // The server has it: it comes back from the log.
    ana.lose("submit_commit", Lost::Answer);
    ana.groups.rotate(&channel).await.unwrap();
    assert_eq!(ana.epoch(&channel).await, epoch + 1);

    // It never got there: the next one is made from the same epoch.
    ana.lose("submit_commit", Lost::Request);
    assert!(ana.groups.rotate(&channel).await.is_err());
    assert_eq!(ana.epoch(&channel).await, epoch + 1);

    // Nor can the server be asked: the next time it answers settles it.
    ana.lose("submit_commit", Lost::Answer);
    ana.lose("sync_group", Lost::Request);
    assert!(ana.groups.rotate(&channel).await.is_err());
    assert_eq!(ana.epoch(&channel).await, epoch + 1);
    ana.send(&channel, "second").await;
    assert_eq!(ana.epoch(&channel).await, epoch + 2);
    assert_eq!(ana.api().faults.left(), 0);

    // Somebody else's commit is first.
    bob.connected().await;
    assert_eq!(bob.read(&channel).await, ["first", "second"]);
    assert_eq!(ana.epoch(&channel).await, bob.epoch(&channel).await);
    bob.groups.rotate(&channel).await.unwrap();
    ana.lose("submit_commit", Lost::Request);
    ana.send(&channel, "third").await;
    assert_eq!(bob.read(&channel).await, ["first", "second", "third"]);
}

#[tokio::test(flavor = "multi_thread")]
async fn joining_goes_on_when_the_answer_is_lost() {
    let Some((server, ana, _bob, channel)) = two(&[]).await else {
        return;
    };
    for lost in [Lost::Answer, Lost::Request] {
        let carol = Person::join(&server, if lost == Lost::Answer { "carol" } else { "dave" }).await;
        carol.lose("submit_commit", lost);
        let joined = carol.groups.ensure_joined(&channel).await;
        assert_eq!(joined.is_ok(), lost == Lost::Answer);
        carol.groups.ensure_joined(&channel).await.unwrap();
        let text = format!("hello {lost:?}");
        ana.send(&channel, &text).await;
        assert_eq!(carol.read(&channel).await.last(), Some(&text));
    }
}

/// A commit with the right outside and nothing in it that anybody can decrypt.
fn garbage(group: &[u8], epoch: u64) -> Vec<u8> {
    let mut commit = vec![0, 1, 0, 2, group.len() as u8];
    commit.extend(group);
    commit.extend(epoch.to_be_bytes());
    commit.push(3);
    commit.extend([0xab; 96]);
    commit
}

#[tokio::test(flavor = "multi_thread")]
async fn a_group_that_somebody_breaks_is_replaced_and_what_was_read_stays() {
    let Some((_server, ana, bob, channel)) = two(&[]).await else {
        return;
    };
    let break_it = async |generation| {
        let request = raindrop_proto::v1::SubmitCommitRequest {
            channel_id: channel.clone(),
            commit: garbage(&group_id(&channel, generation).unwrap(), bob.epoch(&channel).await),
            ..Default::default()
        };
        bob.api().submit_commit(request).await
    };
    break_it(0).await.unwrap();
    ana.send(&channel, "after").await;
    assert_eq!(ana.generation(&channel).await, 1);
    // Bob hears of it from the message, which tells him where to go.
    assert_eq!(bob.read(&channel).await, ["first", "after"]);
    assert_eq!(bob.generation(&channel).await, 1);
    bob.send(&channel, "still here").await;
    assert_eq!(ana.read(&channel).await, ["first", "after", "still here"]);
    assert!(break_it(0).await.unwrap_err().is("wrong_group"));

    // He is told, and follows. Going back is not possible.
    let mut turn = bob.groups.groups.turn().await;
    turn.move_to(&channel, 0).await.unwrap();
    assert_eq!(turn.generation(&channel).await.unwrap(), 1);
}

#[tokio::test(flavor = "multi_thread")]
async fn messages_under_a_changed_identity_wait_for_the_person() {
    let Some((mut server, ana, bob, channel)) = two(&[]).await else {
        return;
    };
    let old = bob.send(&channel, "from bob").await;
    ana.read(&channel).await;
    server.type_line("reclaim bob", "Type 'yes'");
    let claim = server.type_line("yes", "RDC1-").expect("a claim code");
    let taken = Person::from(Member::claim(&server, ClaimCode::parse(&claim).unwrap()).await);
    assert_eq!(taken.member.me.user_id, bob.member.me.user_id);
    taken.connected().await;

    // They join by themselves, which is a commit under a key that Ana does not know.
    taken.send(&channel, "it is me").await;
    let mut changes = ana.groups.identity_changes();
    assert!(changes.borrow_and_update().is_empty());
    ana.connected().await;
    let read = ana.try_to_send(&channel, "who are you?").await;
    let refused = |error| matches!(error, GroupError::Crypto(CryptoError::IdentityChanged { .. }));
    assert!(read.is_err_and(refused));
    let waiting = changes.borrow_and_update().clone();
    assert_eq!(waiting.len(), 1);
    assert_eq!(waiting[0].user_id, bob.member.me.user_id);
    assert_eq!(waiting[0].left_group_ids, [group_id(&channel, 0).unwrap()]);
    assert_eq!(ana.open(&old).await, "from bob", "what was read before stays");

    let key = waiting[0].presented_key.clone();
    ana.groups.accept_identity(&waiting[0].user_id, &key).await.unwrap();
    assert!(changes.borrow_and_update().is_empty());
    ana.send(&channel, "welcome back").await;
    taken.send(&channel, "thank you").await;
    let read = ana.read(&channel).await;
    assert_eq!(read[read.len() - 2..], ["welcome back", "thank you"]);
}

#[tokio::test(flavor = "multi_thread")]
async fn what_is_deleted_or_out_of_reach_is_erased_here() {
    let Some((_server, ana, bob, channel)) = two(&[]).await else {
        return;
    };
    let sent = ana.send(&channel, "oops").await;
    ana.change(&sent, PayloadKind::Edit, "never mind").await;
    ana.change(&sent, PayloadKind::Reaction, "👍").await;
    let kept = ana.send(&channel, "kept").await;
    ana.change(&kept, PayloadKind::Reaction, "👍").await;
    let count = async |person: &Person| {
        let group = group_id(&channel, 0).unwrap();
        let store = &person.member.session.store;
        let all = store.run(move |store| store.store().messages(&group, None, 100)).await;
        all.unwrap().len()
    };
    bob.connected().await;
    bob.read(&channel).await;
    assert_eq!((count(&ana).await, count(&bob).await), (6, 6));
    let request = DeleteMessageRequest {
        message_id: sent.message_id.clone(),
    };
    let deleted = ana.api().delete_message(request).await.unwrap().message.unwrap();
    let mut turn = bob.groups.groups.turn().await;
    turn.hear(&Event::MessageDeleted(deleted)).await.unwrap();
    drop(turn);
    assert_eq!(count(&bob).await, 3, "and the changes to it with it");

    // Taken out of the group, and all that was read there goes. As the server says that he belongs, he comes back.
    let group = group_id(&channel, 0).unwrap();
    let him = bob.member.me.clone();
    let removal = ana.groups.groups.in_group(&group, move |store, group| {
        let members = store.members(group)?;
        let leaf = members.iter().find(|member| member.device_id == him.device_id);
        store.remove_members(group, &[leaf.unwrap().leaf_index])
    });
    let (removal, mut turn) = (removal.await.unwrap(), ana.groups.groups.turn().await);
    let submitted = turn.submit(&channel, removal, Vec::new()).await.unwrap();
    drop(turn);
    assert_eq!(submitted, Submitted::Merged);
    bob.groups
        .groups
        .turn()
        .await
        .catch_up(&channel, true, None)
        .await
        .unwrap();
    assert_eq!(count(&bob).await, 0);
    bob.groups.ensure_joined(&channel).await.unwrap();
    ana.send(&channel, "back again").await;
    assert_eq!(bob.read(&channel).await.last().unwrap(), "back again");
}
