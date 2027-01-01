//! Members, their roles and pictures, those who look after a server, and what is told of new messages.

use raindrop_proto::v1::GetNotificationStateRequest;

use super::*;
use crate::{Avatar, MemberList, MemberRow, RailServer};

impl Device {
    async fn says(&self, channel: &str, text: &str) {
        let chat = self.chat(channel).await;
        self.sends(&chat, text).await;
    }

    /// The member with this name, once they are in the list.
    async fn member(&self, name: &str) -> MemberRow {
        self.waits(name, || match self.view().members() {
            MemberList::Members { groups } => {
                let mut members = groups.into_iter().flat_map(|group| group.members);
                members.find(|member| member.name == name)
            }
            _ => None,
        })
        .await
    }

    async fn opens_card(&self, name: &str) {
        let member = self.member(name).await;
        self.view().open_member(member.id);
        self.finds("the card", |page| {
            let mut rows = page.sections.iter().flat_map(|section| &section.rows);
            rows.any(|row| matches!(row, Row::Person { name: it, .. } if it == name))
        })
        .await;
    }

    /// Turns the switch with this label on the screen that is open.
    pub(super) async fn turns(&self, label: &str, to: bool) {
        let screen = self
            .finds(label, |page| {
                switches(page).any(|(_, it, _, enabled)| it == label && enabled)
            })
            .await;
        let page = screen.page();
        let (id, ..) = switches(&page).find(|(_, it, ..)| *it == label).unwrap();
        screen.switch(id, to);
        self.finds(label, |page| {
            switches(page).any(|(_, it, on, _)| it == label && on == to)
        })
        .await;
    }

    /// Waits until the server knows too, and so the person's other devices.
    async fn has_told_what_it_read(&self, channel: &str) {
        let (view, id) = (self.view(), self.listed(channel).unwrap().id);
        timeout(SOON, async {
            loop {
                let request = GetNotificationStateRequest {};
                let state = view.open().session.api.get_notification_state(request).await.unwrap();
                let kept = state.channels.iter().find(|kept| kept.channel_id == id).unwrap();
                if kept.read_up_to == kept.latest {
                    return;
                }
                tokio::time::sleep(Duration::from_millis(50)).await;
            }
        })
        .await
        .expect("the server to hear of it");
    }

    fn home_server(&self) -> RailServer {
        self.app.home().rail.remove(0)
    }

    async fn makes_channel(&self, name: &str) {
        self.view().press("text".into());
        self.write("Channel name", name).await;
        self.press("Create").await;
        self.waits(name, || self.listed(name)).await;
    }

    async fn hears(&self, channel: &str, text: &str) -> (String, Option<Avatar>) {
        let chat = self.chat(channel).await;
        self.waits(text, || {
            chat.rows()
                .rows
                .into_iter()
                .find_map(|mark| match chat.clone().row(&mark.id)? {
                    crate::ChatRow::Message { message } if words(&message.text) == text => {
                        Some((mark.id, message.avatar))
                    }
                    _ => None,
                })
        })
        .await
    }
}

/// The id, the label, whether it is on, and whether it can be turned.
fn switches(page: &Page) -> impl Iterator<Item = (&str, &str, bool, bool)> {
    let rows = page.sections.iter().flat_map(|section| &section.rows);
    rows.filter_map(|row| match row {
        Row::Switch {
            id, label, on, enabled, ..
        } => Some((id.as_str(), label.as_str(), *on, *enabled)),
        _ => None,
    })
}

/// Ana, who owns the server, and Bob, who have both written in a channel.
async fn two(settings: &[(&str, &str)]) -> Option<(RaindropServer, Device, Device)> {
    let server = RaindropServer::start(settings)?;
    let ana = Device::of(&server, "ana").await;
    ana.makes_channel("general").await;
    ana.chat("general").await;
    let bob = Device::of(&server, "bob").await;
    bob.is_ready(&*bob.chat("general").await).await;
    ana.says("general", "hello").await;
    bob.hears("general", "hello").await;
    bob.says("general", "hi").await;
    ana.hears("general", "hi").await;
    Some((server, ana, bob))
}

#[tokio::test(flavor = "multi_thread")]
async fn a_role_is_made_and_given_and_a_member_sent_away() {
    let Some((_server, ana, bob)) = two(&[]).await else {
        return;
    };
    assert!(ana.member("bob").await.is_online);
    assert!(ana.member("ana").await.is_you);

    ana.view().press("settings".into());
    ana.press("Roles").await;
    ana.press("New role").await;
    ana.write("Role name", "Gardener").await;
    ana.turns("Manage messages", true).await;
    ana.press("Create role").await;
    ana.sees("1 of ").await;
    ana.closes("Members can do everything any of their roles allows").await;
    ana.closes("End-to-end encrypted on Home").await;

    // He sees his roles, and can change none.
    bob.opens_card("bob").await;
    let card = bob.sees("Gardener").await.page();
    assert!(switches(&card).all(|(.., enabled)| !enabled));
    let offered: Vec<_> = pressable(&card).into_iter().map(|(_, label)| label).collect();
    assert_eq!(offered, ["Close"], "nobody writes to themselves");
    ana.opens_card("bob").await;
    ana.turns("Gardener", true).await;
    bob.finds("the role", |page| {
        switches(page).any(|(_, it, on, _)| it == "Gardener" && on)
    })
    .await;
    bob.closes("Gardener").await;

    ana.press("Message").await;
    ana.waits("the two of them", || {
        ana.listed("bob").filter(|channel| channel.selected)
    })
    .await;
    ana.opens_card("bob").await;
    ana.press("Block").await;
    ana.sees("Block bob?").await;
    ana.press("Block").await;
    ana.press("Unblock").await;
    ana.press("Kick…").await;
    ana.press("1 day").await;
    ana.waits("one member", || match ana.view().members() {
        MemberList::Members { groups } => (groups.iter().map(|group| group.count).sum::<u32>() == 1).then_some(()),
        _ => None,
    })
    .await;
    bob.sees("A moderator removed you").await;

    ana.view().press("settings".into());
    ana.press("Removed members and invites").await;
    ana.sees("Kicked until").await;
    ana.press("Let back in").await;
    ana.sees("Let bob back in?").await;
    ana.press("Let back in").await;
    ana.sees("Nobody is kicked or banned.").await;
    ana.press("Make an invite").await;
    ana.sees("It is shown only now.").await;
    ana.press("Withdraw").await;
    ana.finds("no invite", |page| !said(page).iter().any(|text| text == "Withdraw"))
        .await;
    bob.press("Try again").await;
    bob.is_in("Home").await;
}

#[tokio::test(flavor = "multi_thread")]
async fn a_picture_is_seen_by_those_who_read_a_message() {
    let Some((_server, ana, bob)) = two(&[]).await else {
        return;
    };
    assert_eq!(bob.hears("general", "hello").await.1.unwrap().picture, None);
    let folder = tempfile::tempdir().unwrap();
    // The smallest there is: a GIF of one point.
    let gif = b"GIF89a\x01\0\x01\0\x80\0\0\xff\xff\xff\0\0\0,\0\0\0\0\x01\0\x01\0\0\x02\x02D\x01\0;";
    let path = folder.path().join("me.gif");
    std::fs::write(&path, gif).unwrap();
    *ana.machine.picks.lock() = vec![PickedFile {
        name: "me.gif".into(),
        path: path.to_str().unwrap().into(),
    }];
    ana.view().press("profile".into());
    ana.press("Choose picture").await;
    ana.sees("Change").await;
    ana.write("About you", "Likes boats.").await;
    ana.press("Save").await;
    let mine = ana
        .waits("her own picture", || ana.view().sidebar().person.avatar.picture)
        .await;
    let picture = ana.app.picture(&mine).unwrap();
    assert!(picture.starts_with(&[0xff, 0xd8]));

    let seen = bob.waits("her picture", || match bob.view().members() {
        MemberList::Members { groups } => groups
            .iter()
            .flat_map(|group| &group.members)
            .find_map(|member| member.avatar.picture.clone()),
        _ => None,
    });
    let seen = seen.await;
    assert_eq!(bob.app.picture(&seen).unwrap(), picture);
    bob.opens_card("ana").await;
    bob.sees("Likes boats.").await;
}

#[tokio::test(flavor = "multi_thread")]
async fn a_report_is_judged() {
    let Some((_server, ana, bob)) = two(&[]).await else {
        return;
    };
    assert_eq!(ana.view().sidebar().reports, None);
    let (hello, _) = bob.hears("general", "hello").await;
    bob.chat("general").await.act(hello, "report".into());
    bob.write("Reason (optional)", "Too loud.").await;
    bob.press("Report").await;
    let badge = ana.waits("the badge", || ana.view().sidebar().reports).await;
    assert_eq!(
        (badge.label.as_str(), badge.description.as_str()),
        ("1", "1 open report")
    );

    ana.view().press("settings".into());
    ana.press("Reported messages").await;
    ana.sees("ana in #general").await;
    ana.sees("“hello”").await;
    ana.sees("Reason: Too loud.").await;
    ana.press("Resolve…").await;
    ana.write("Note (optional)", "Spoke softly.").await;
    ana.press("Resolve").await;
    let page = ana.sees("Nothing is waiting for an administrator.").await;
    page.choose("tab", "closed");
    ana.sees("Spoke softly.").await;
    ana.press("Reopen").await;
    ana.sees("No report has been resolved or dismissed yet.").await;
    page.choose("tab", "open");
    ana.press("Jump to message").await;
    ana.waits("the conversation again", || ana.screen().is_none().then_some(()))
        .await;
    // He is no administrator.
    bob.view().press("settings".into());
    bob.sees("Roles").await;
    assert!(
        !said(&bob.screen().unwrap().page())
            .iter()
            .any(|text| text == "Reported messages")
    );
}

#[tokio::test(flavor = "multi_thread")]
async fn the_person_hears_of_what_they_do_not_see() {
    let Some((_server, ana, bob)) = two(&[("notifications.enabled", "true")]).await else {
        return;
    };
    let shown = || ana.machine.shown.lock().clone();
    // Ana looks at the channel, so nothing is told of it, and all of it is read.
    ana.waits("nothing unread", || {
        ana.listed("general").filter(|channel| !channel.unread)
    })
    .await;
    ana.app.set_in_front(false);
    bob.says("general", "still there?").await;
    ana.waits("a notification", || (!shown().is_empty()).then_some(()))
        .await;
    let told = shown().remove(0);
    assert_eq!((told.title.as_str(), told.text.as_str()), ("bob", "#general · Home"));
    assert!(ana.listed("general").unwrap().unread);
    assert!(!ana.home_server().unread, "its channels say so");
    ana.app.set_in_front(true);
    ana.waits("it to be read", || {
        ana.listed("general").filter(|channel| !channel.unread)
    })
    .await;
    ana.waits("the notification to go", || shown().is_empty().then_some(()))
        .await;
    ana.has_told_what_it_read("general").await;

    // Elsewhere on the server.
    ana.makes_channel("quiet").await;
    ana.chat("quiet").await;
    let menu = |name: &str| ana.listed(name).unwrap().menu;
    let general = ana.listed("general").unwrap().id;
    ana.view().pick(general.clone(), "mute".into());
    ana.press("For 1 hour").await;
    ana.waits("a mute", || ana.listed("general").filter(|channel| channel.muted))
        .await;
    assert!(menu("general")[1].label.starts_with("Unmute channel (muted until "));
    bob.says("general", "hello?").await;
    ana.waits("news", || menu("general")[0].enabled.then_some(())).await;
    assert!(shown().is_empty() && !ana.listed("general").unwrap().unread);
    ana.view().pick(general.clone(), "unmute".into());
    ana.waits("the dot", || ana.listed("general").filter(|channel| channel.unread))
        .await;
    ana.app
        .clone()
        .pick_from_server_menu(ana.home_server().id, "read".into());
    ana.waits("nothing unread", || {
        ana.listed("general").filter(|channel| !channel.unread)
    })
    .await;

    bob.says("general", "@ana psst").await;
    ana.waits("a notification", || (!shown().is_empty()).then_some(()))
        .await;
    let told = shown().remove(0);
    ana.app
        .clone()
        .open_notification(told.server, told.channel, Some(told.message));
    ana.chat("general").await;
    ana.hears("general", "@ana psst").await;
    ana.waits("the notification to go", || shown().is_empty().then_some(()))
        .await;
}

#[tokio::test(flavor = "multi_thread")]
async fn what_was_said_is_there_at_every_start() {
    let Some((_server, mut ana, bob)) = two(&[]).await else {
        return;
    };
    for turn in 0..3 {
        let text = format!("number {turn}");
        bob.says("general", &text).await;
        ana.hears("general", &text).await;
        ana.restart();
        ana.is_in("Home").await;
        ana.hears("general", &text).await;
    }
}
