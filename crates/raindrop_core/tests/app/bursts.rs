//! Many messages at once, which are followed by the channel's encryption, the open conversation and the notifications, each
//! at its own pace. A key is good for one message and gone with the next, so whoever is ahead of the others must not lose
//! what they have yet to read.

use futures_util::future::join_all;
use raindrop_core::{
    chat::{Chat, Draft},
    messages::groups::Sealed,
};

use super::*;

const MESSAGES: usize = 150;

async fn says(chat: &Chat, text: String) {
    let draft = Draft {
        text,
        ..Draft::default()
    };
    chat.send(draft).await.unwrap();
}

/// Everything in the channel, as this device has it once it has read all of it.
async fn read_through(open: &OpenServer, channel: &str) -> Vec<String> {
    let chat = open.chat(channel);
    let first = until(chat.timeline(), |timeline| timeline.ready().map(|_| ()));
    first.await;
    while chat
        .timeline()
        .borrow()
        .ready()
        .is_some_and(|timeline| timeline.has_older())
    {
        chat.load_older().await.unwrap();
    }
    let timeline = chat.timeline().borrow().ready().unwrap().clone();
    let text = |message: &Arc<_>| -> String {
        let message: &raindrop_core::chat::Message = message;
        message
            .text()
            .map_or_else(|| format!("{:?}", message.body), str::to_owned)
    };
    timeline.messages.iter().map(text).collect()
}

#[tokio::test(flavor = "multi_thread")]
async fn nothing_is_lost_in_a_burst() {
    let Some(server) = RaindropServer::start(&[]) else {
        return;
    };
    let (ana, bob) = (Device::first(), Device::first());
    let here = ana.ready(&ana.add(&server, "Home", "ana").await).await;
    let there = bob.ready(&bob.add(&server, "Home", "bob").await).await;
    let request = CreateChannelRequest {
        name: "general".into(),
        r#type: "text".into(),
    };
    let created = here.session.api.create_channel(request).await.unwrap();
    let channel = created.channel.unwrap().channel_id;
    let chat = here.chat(&channel);
    // Before that nobody can bring this device into a channel's encryption.
    until(there.groups(), Clone::clone).await;
    let packages = async || {
        there
            .session
            .api
            .get_key_package_count(GetKeyPackageCountRequest {})
            .await
            .unwrap()
    };
    while packages().await.one_time == 0 {
        tokio::time::sleep(Duration::from_millis(10)).await;
    }
    says(&chat, "first".into()).await;
    until(there.chat(&channel).timeline(), |timeline| {
        let timeline = timeline.ready()?;
        timeline
            .messages
            .iter()
            .any(|message| message.text() == Some("first"))
            .then_some(())
    })
    .await;

    for number in 0..40 {
        says(&chat, format!("line {number}")).await;
    }
    assert_eq!(read_through(&there, &channel).await.len(), 41);
    let request = GetHistoryRequest {
        channel_id: channel.clone(),
        ..Default::default()
    };
    let page = there.session.api.get_history(request).await.unwrap().messages;
    let page: Vec<_> = page.iter().filter_map(Sealed::message).collect();
    let groups = until(there.groups(), Clone::clone).await;
    // As slow as a phone: there is always somebody before the one whose turn it would be.
    let keeping_busy = join_all((0..12).map(|_| async {
        loop {
            groups.open(page.clone()).await.unwrap();
        }
    }));

    let telling = async {
        for number in 40..MESSAGES {
            says(&chat, format!("line {number}")).await;
        }
    };
    // Comes and goes, as somebody does who looks into other channels in between.
    let coming_and_going = async {
        loop {
            let chat = there.chat(&channel);
            until(chat.timeline(), |timeline| timeline.ready().map(|_| ())).await;
            tokio::time::sleep(Duration::from_millis(200)).await;
        }
    };
    // Opens each by itself, in any order, as notifications do.
    let mut updates = there.events.updates(None);
    let notifying = async {
        while let Some(update) = updates.next().await {
            if let Update::Event(event) = update
                && let Event::MessageCreated(message) = &*event
                && let Some(sealed) = Sealed::message(message)
            {
                let groups = groups.clone();
                tokio::spawn(async move { groups.open(vec![sealed]).await.unwrap() });
            }
        }
    };
    tokio::select! {
        () = telling => {}
        () = coming_and_going => unreachable!(),
        () = notifying => panic!("the stream ended"),
        _ = keeping_busy => unreachable!(),
    }
    let mut expected = vec!["first".to_owned()];
    expected.extend((0..MESSAGES).map(|number| format!("line {number}")));
    assert_eq!(read_through(&there, &channel).await, expected);
}
