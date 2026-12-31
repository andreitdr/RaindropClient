//! Looking after a real server, and what its members see of each other there.

use std::{fs, sync::Arc, time::Duration};

use raindrop_testing::RaindropServer;

use super::{
    Profile, Removal,
    reports::{Report, Reports, Status},
    roles::{Kind, can_give},
};
use crate::{
    channels::ChannelKind,
    chat::{Chat, Draft, Message},
    files::OutgoingFile,
    servers::{Connection, permissions},
    testing::{Resident, until},
};

async fn said(chat: &Chat, text: &str) -> Arc<Message> {
    let find = |message: &&Arc<Message>| message.text() == Some(text);
    until(chat.timeline(), |shown| {
        shown.ready()?.messages.iter().find(find).cloned()
    })
    .await
}

/// Waits for the first of these reports.
async fn first(reports: &Reports) -> Arc<Report> {
    until(reports.pages().watch(), |pages| pages.ready()?.reports.first().cloned()).await
}

/// Ana, who owns the server, and Bob, who has read each other's messages in a channel.
async fn two(settings: &[(&str, &str)]) -> Option<(RaindropServer, [Resident; 2], [Chat; 2], String)> {
    let server = RaindropServer::start(settings)?;
    let ana = Resident::join(&server, "ana").await;
    let bob = Resident::join(&server, "bob").await;
    let channel = ana.open.channels().create("general", ChannelKind::Text).await.unwrap();
    let chats = [ana.open.chat(&channel), bob.open.chat(&channel)];
    let says = |text: &str| Draft {
        text: text.into(),
        ..Draft::default()
    };
    // He reads only what is sent once he is in the channel's encryption.
    until(chats[1].timeline(), |shown| shown.ready().map(drop)).await;
    chats[0].send(says("hello")).await.unwrap();
    said(&chats[1], "hello").await;
    chats[1].send(says("hi")).await.unwrap();
    said(&chats[0], "hi").await;
    Some((server, [ana, bob], chats, channel))
}

#[tokio::test(flavor = "multi_thread")]
async fn roles_are_made_given_and_taken() {
    let Some((_server, [ana, bob], ..)) = two(&[]).await else {
        return;
    };
    let roles = ana.open.all_roles();
    let known = until(roles.permissions().watch(), |known| known.ready().cloned()).await;
    let moderate = known.iter().find(|known| known.name == permissions::MANAGE_MESSAGES);
    assert!(moderate.is_some_and(|known| !known.title.is_empty() && !known.summary.is_empty()));
    let held = until(ana.open.roles().roles().watch(), |held| held.ready().cloned()).await;
    assert!(can_give(&held.permissions, &[permissions::MANAGE_MESSAGES.into()]));

    let allowed = vec![permissions::MANAGE_MESSAGES.to_owned()];
    roles.create("Gardener", allowed).await.unwrap();
    let gardener = until(roles.all().watch(), |all| {
        all.ready()?.iter().find(|role| role.name == "Gardener").cloned()
    });
    let gardener = gardener.await;
    assert_eq!(gardener.kind, Kind::Custom);
    roles.give(&gardener.id, bob.id()).await.unwrap();
    until(bob.open.roles().roles().watch(), |held| {
        let held = &held.ready()?.permissions;
        held.iter()
            .any(|held| held == permissions::MANAGE_MESSAGES)
            .then_some(())
    })
    .await;
    assert_eq!(roles.one(&gardener.id).await.unwrap().1, [bob.id()]);
    assert!(roles.of(bob.id()).await.unwrap().contains(&gardener.id));
    // Bob may read them, and no more.
    let refused = bob
        .open
        .all_roles()
        .change(&gardener.id, Some("King".into()), None)
        .await;
    assert_eq!(refused.unwrap_err().code, "missing_permission");

    roles.change(&gardener.id, None, Some(Vec::new())).await.unwrap();
    let (changed, _) = roles.one(&gardener.id).await.unwrap();
    assert_eq!((changed.name.as_str(), changed.permissions.len()), ("Gardener", 0));
    roles.take(&gardener.id, bob.id()).await.unwrap();
    roles.delete(&gardener.id).await.unwrap();
    assert!(roles.one(&gardener.id).await.is_err());
}

#[tokio::test(flavor = "multi_thread")]
async fn profiles_open_for_those_who_have_read_a_message() {
    let Some((_server, [ana, bob], ..)) = two(&[]).await else {
        return;
    };
    let profile = Profile {
        picture: Some(vec![0xff, 0xd8, 0xff].into()),
        about: "Likes boats.".into(),
    };
    let (of_ana, of_bob) = (ana.open.profiles().unwrap(), bob.open.profiles().unwrap());
    of_bob.set_own(profile.clone()).await.unwrap();
    let find = |id: &str| {
        let id = id.to_owned();
        move |opened: &super::profiles::Opened| opened.get(&id).cloned()
    };
    let opened = until(of_ana.watch(), find(bob.id())).await;
    assert_eq!(*opened, profile);
    of_bob.set_own(Profile::default()).await.unwrap();
    let id = bob.id().to_owned();
    until(of_ana.watch(), move |opened| (!opened.contains_key(&id)).then_some(())).await;
    assert!(of_bob.get(bob.id()).is_none());
}

#[tokio::test(flavor = "multi_thread")]
async fn a_reported_message_is_judged_with_its_files() {
    let Some((_server, [ana, bob], [of_ana, of_bob], _)) = two(&[]).await else {
        return;
    };
    let path = bob.folder.path().join("a.txt");
    fs::write(&path, b"a letter").unwrap();
    let letter = OutgoingFile {
        path,
        name: "a.txt".into(),
        size: 8,
    };
    let draft = Draft {
        text: "rude words".into(),
        files: vec![letter],
        ..Draft::default()
    };
    of_bob.send(draft).await.unwrap();
    let rude = said(&of_ana, "rude words").await;
    of_ana
        .report(&rude, None, Some("It is rude.".into()), true)
        .await
        .unwrap();

    until(bob.open.roles().roles().watch(), |held| held.ready().map(drop)).await;
    assert!(bob.open.reports(true).is_none(), "they are not his to judge");
    until(ana.open.roles().roles().watch(), |held| held.ready().map(drop)).await;
    let (open, closed) = (ana.open.reports(true).unwrap(), ana.open.reports(false).unwrap());
    let report = first(open).await;
    assert_eq!(
        (report.text.as_str(), report.reason.as_deref()),
        ("rude words", Some("It is rude."))
    );
    assert_eq!((report.author.as_str(), report.reporter.as_str()), (bob.id(), ana.id()));
    let file = report.files[0].received.as_ref().unwrap();
    assert_eq!(file.file.name, "Reported file 1.txt");
    let opened = ana.open.files().open(file, false, &|_| {}).await.unwrap();
    assert_eq!(fs::read(opened).unwrap(), b"a letter");

    open.answer(&report.id, Status::Resolved, Some("Talked to him.".into()))
        .await
        .unwrap();
    assert!(open.pages().get().unwrap().reports.is_empty());
    let answered = first(closed).await;
    assert_eq!(
        (answered.status, answered.note.as_deref()),
        (Status::Resolved, Some("Talked to him."))
    );
    assert_eq!(answered.closed_by.as_deref(), Some(ana.id()));
    closed.answer(&report.id, Status::Open, None).await.unwrap();
    assert_eq!(first(open).await.status, Status::Open);
}

#[tokio::test(flavor = "multi_thread")]
async fn members_are_sent_away_let_back_in_and_invited() {
    let Some((_server, [ana, bob], ..)) = two(&[]).await else {
        return;
    };
    let moderation = ana.open.moderation();
    let day = Duration::from_secs(24 * 60 * 60);
    let refused = bob.open.moderation().remove(ana.id(), Removal::Ban).await;
    assert!(refused.is_err());
    moderation.remove(bob.id(), Removal::Kick(day)).await.unwrap();
    until(ana.open.roster().watch(), |roster| {
        (roster.ready()?.len() == 1).then_some(())
    })
    .await;
    let removed = moderation.removed().await.unwrap();
    assert_eq!((removed.len(), removed[0].user_id.as_str()), (1, bob.id()));
    assert!(removed[0].until_ms.is_some());
    let standing = bob.standing();
    until(standing, |standing| {
        matches!(standing.connection, Connection::SignedOut(_)).then_some(())
    })
    .await;
    moderation.let_back_in(bob.id()).await.unwrap();
    assert!(moderation.removed().await.unwrap().is_empty());

    let (id, code) = moderation.invite().await.unwrap();
    assert!(!code.is_empty());
    let invites = moderation.invites().await.unwrap();
    assert_eq!(
        (invites.len(), invites[0].id.as_str(), invites[0].uses),
        (1, id.as_str(), 0)
    );
    assert!(invites[0].until_ms.is_some() && invites[0].max_uses.is_none());
    moderation.withdraw(&id).await.unwrap();
    assert!(moderation.invites().await.unwrap().is_empty());
}

#[tokio::test(flavor = "multi_thread")]
async fn what_is_unread_goes_when_it_is_read_and_a_mute_quiets_it() {
    let Some((_server, [ana, bob], [of_ana, of_bob], channel)) = two(&[("notifications.enabled", "true")]).await else {
        return;
    };
    let kept = ana.open.notifications().unwrap();
    let is_unread = |expected: bool| {
        let id = channel.clone();
        until(kept.state(), move |state| {
            (state.ready()?.is_unread(&id) == expected).then_some(())
        })
    };
    is_unread(true).await;
    let hi = said(&of_ana, "hi").await;
    kept.mark_read(&channel, &hi.id).await;
    is_unread(false).await;
    // The server has it too.
    let state = kept.state();
    kept.mark_all_read().await;
    assert!(!state.borrow().ready().unwrap().has_unread());

    kept.mute(Some(&channel), None).await.unwrap();
    let mut news = kept.news();
    let says = |text: &str| Draft {
        text: text.into(),
        ..Draft::default()
    };
    of_bob.send(says("psst")).await.unwrap();
    until(kept.state(), |state| state.ready()?.has_news(&channel).then_some(())).await;
    assert!(!kept.ask(|state| state.has_unread()));
    kept.unmute(Some(&channel)).await.unwrap();
    is_unread(true).await;
    kept.mute(None, Some(Duration::from_secs(3600))).await.unwrap();
    assert!(
        kept.ask(|state| state.server_mute())
            .is_some_and(|mute| mute.until_ms.is_some())
    );
    kept.unmute(None).await.unwrap();

    let mut mention = says("@ana!");
    mention.mentions = crate::messages::mentions::find("@ana!", |_| Some(ana.id().to_owned()));
    of_bob.send(mention).await.unwrap();
    let arrived = loop {
        if let crate::notifications::News::Arrived(message) = news.recv().await.unwrap() {
            break message;
        }
    };
    assert_eq!(arrived.author_id, bob.id());
    assert!(ana.open.mentions_me(&arrived).await);
}
