//! Everybody on the server, those who are there first.

use raindrop_core::{members::Member, servers::followed::Reading};

use super::ServerView;
use crate::{page::Button, paint::Avatar};

#[derive(Clone, Debug, Default, PartialEq, uniffi::Enum)]
pub enum MemberList {
    #[default]
    Waiting,
    Failed {
        text: String,
        button: Button,
    },
    Members {
        groups: Vec<MemberGroup>,
    },
}

#[derive(Clone, Debug, PartialEq, uniffi::Record)]
pub struct MemberGroup {
    pub title: String,
    pub count: u32,
    pub members: Vec<MemberRow>,
}

#[derive(Clone, Debug, PartialEq, uniffi::Record)]
pub struct MemberRow {
    pub id: String,
    pub name: String,
    pub avatar: Avatar,
    /// Those who are not are drawn fainter.
    pub is_online: bool,
    pub is_you: bool,
}

impl ServerView {
    pub(super) fn draw_members(&self) {
        let roster = self.open.roster().watch();
        let list = match &*roster.borrow() {
            Reading::Loading => MemberList::Waiting,
            Reading::Failed(error) => MemberList::Failed {
                text: error.to_string(),
                button: Button::quiet("roster", "Try again"),
            },
            Reading::Ready(roster) => {
                let group = |title: &str, is_online: bool| {
                    let members = roster.iter().filter(|member| member.is_online == is_online);
                    let members: Vec<_> = members.map(|member| self.member(member)).collect();
                    MemberGroup {
                        title: title.into(),
                        count: members.len().try_into().unwrap_or(u32::MAX),
                        members,
                    }
                };
                let groups = [group("Online", true), group("Offline", false)];
                MemberList::Members {
                    groups: groups.into_iter().filter(|group| group.count > 0).collect(),
                }
            }
        };
        self.members.send_if_modified(|shown| {
            let changed = *shown != list;
            *shown = list;
            changed
        });
    }

    fn member(&self, member: &Member) -> MemberRow {
        MemberRow {
            id: member.id.clone(),
            name: member.username.clone(),
            avatar: self.app.avatar(&self.open, &member.id, &member.username),
            is_online: member.is_online,
            is_you: member.id == self.open.session.user.user_id,
        }
    }
}
