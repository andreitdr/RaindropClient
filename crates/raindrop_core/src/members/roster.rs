//! Every member of a server, and who is there.

use std::{sync::Arc, time::Duration};

use raindrop_proto::v1::{self, ListMembersRequest, Presence, server_event::Event};

use crate::{
    net::{Api, EventStream},
    servers::followed::{Applied, Followed},
    tasks::Tasks,
};

/// How often it is read while the event stream is down.
const POLL: Duration = Duration::from_secs(15);

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Member {
    pub id: String,
    pub username: String,
    pub is_online: bool,
    /// When they last changed their profile, in milliseconds. `None` when they have none.
    pub profile_changed_at_ms: Option<i64>,
}

impl From<v1::Member> for Member {
    fn from(member: v1::Member) -> Self {
        Self {
            is_online: member.presence() == Presence::Online,
            profile_changed_at_ms: member
                .profile_updated_at
                .as_ref()
                .map(|at| crate::time::stamp_ms(Some(at))),
            id: member.user_id,
            username: member.username,
        }
    }
}

/// In order: those who are online first, each part by name.
pub type Roster = Vec<Member>;

pub(crate) fn start(api: Api, events: &EventStream, tasks: &Tasks) -> Arc<Followed<Roster>> {
    let roster = Arc::<Followed<Roster>>::default();
    let read = move || -> futures_util::future::BoxFuture<'static, _> {
        let api = api.clone();
        Box::pin(async move {
            let listed = api.list_members(ListMembersRequest {}).await?;
            let mut roster: Roster = listed.members.into_iter().map(Member::from).collect();
            sort(&mut roster);
            Ok(roster)
        })
    };
    tasks.spawn(roster.clone().follow(events.updates(Some(POLL)), read, apply));
    roster
}

fn sort(roster: &mut Roster) {
    roster.sort_by_cached_key(|member| (!member.is_online, member.username.to_lowercase()));
}

fn apply(roster: &mut Roster, event: &Event) -> Applied {
    let place = |roster: &Roster, id: &str| roster.iter().position(|member| member.id == id);
    match event {
        Event::MemberJoined(joined) => {
            let Some(username) = &joined.username else {
                return Applied::Nothing;
            };
            if place(roster, &joined.user_id).is_some() {
                return Applied::Nothing;
            }
            roster.push(Member {
                id: joined.user_id.clone(),
                username: username.clone(),
                // Until their stream is open, which is told apart.
                is_online: false,
                profile_changed_at_ms: None,
            });
        }
        Event::MemberRenamed(renamed) => {
            let Some((at, username)) = place(roster, &renamed.user_id).zip(renamed.username.as_ref()) else {
                return Applied::Nothing;
            };
            roster[at].username.clone_from(username);
        }
        Event::MemberLeft(left) => {
            let Some(at) = place(roster, &left.user_id) else {
                return Applied::Nothing;
            };
            roster.remove(at);
        }
        Event::MemberPresence(changed) => {
            let is_online = changed.presence() == Presence::Online;
            match place(roster, &changed.user_id) {
                Some(at) if roster[at].is_online != is_online => roster[at].is_online = is_online,
                _ => return Applied::Nothing,
            }
        }
        _ => return Applied::Nothing,
    }
    sort(roster);
    Applied::Changed
}

#[cfg(test)]
mod tests {
    use raindrop_proto::v1::{MemberEvent, MemberPresenceEvent};

    use super::*;

    #[test]
    fn members_come_go_and_are_renamed() {
        let mut roster = Roster::new();
        let about = |id: &str, username: Option<&str>| MemberEvent {
            user_id: id.into(),
            username: username.map(str::to_owned),
            ..Default::default()
        };
        let presence = |id: &str, presence: Presence| {
            Event::MemberPresence(MemberPresenceEvent {
                user_id: id.into(),
                presence: presence.into(),
            })
        };
        for (id, name) in [("1", "Zoe"), ("2", "alice"), ("3", "Bob")] {
            let joined = Event::MemberJoined(about(id, Some(name)));
            assert_eq!(apply(&mut roster, &joined), Applied::Changed);
            assert_eq!(apply(&mut roster, &joined), Applied::Nothing);
        }
        apply(&mut roster, &presence("1", Presence::Online));
        let names = |roster: &Roster| -> Vec<_> { roster.iter().map(|member| member.username.clone()).collect() };
        assert_eq!(names(&roster), ["Zoe", "alice", "Bob"]);
        assert_eq!(apply(&mut roster, &presence("1", Presence::Online)), Applied::Nothing);
        apply(&mut roster, &Event::MemberRenamed(about("2", Some("Carol"))));
        apply(&mut roster, &Event::MemberLeft(about("1", None)));
        assert_eq!(names(&roster), ["Bob", "Carol"]);
        assert_eq!(apply(&mut roster, &presence("9", Presence::Online)), Applied::Nothing);
    }
}
