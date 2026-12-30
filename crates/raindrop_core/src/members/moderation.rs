//! Taking members off a server, letting them back in, and inviting new ones.

use std::time::Duration;

use prost_types::Timestamp;
use raindrop_proto::v1::{
    self, CreateInviteRequest, ListBansRequest, ListInvitesRequest, RemovalKind, RemoveMemberRequest,
    RevokeInviteRequest, UnbanMemberRequest,
};

use crate::{
    error::ApiResult,
    net::Api,
    time::{now_ms, stamp, stamp_ms},
};

/// How long an invite made here works.
const INVITE: Duration = Duration::from_secs(7 * 24 * 60 * 60);

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Removal {
    /// They can come back after this long.
    Kick(Duration),
    /// They cannot until somebody lets them.
    Ban,
}

/// Somebody who is out for now.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Removed {
    pub user_id: String,
    pub name: Option<String>,
    /// `None` for a ban, which somebody has to lift.
    pub until_ms: Option<i64>,
    pub reason: Option<String>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Invite {
    pub id: String,
    pub created_at_ms: i64,
    /// `None` until it is withdrawn.
    pub until_ms: Option<i64>,
    pub uses: i32,
    pub max_uses: Option<i32>,
}

impl From<v1::Ban> for Removed {
    fn from(ban: v1::Ban) -> Self {
        Self {
            user_id: ban.user_id,
            name: ban.username,
            until_ms: ban.until.as_ref().map(|at| stamp_ms(Some(at))),
            reason: ban.reason.filter(|reason| !reason.is_empty()),
        }
    }
}

impl From<v1::Invite> for Invite {
    fn from(invite: v1::Invite) -> Self {
        Self {
            id: invite.invite_id,
            created_at_ms: stamp_ms(invite.created_at.as_ref()),
            until_ms: invite.expires_at.as_ref().map(|at| stamp_ms(Some(at))),
            uses: invite.uses,
            max_uses: invite.max_uses,
        }
    }
}

pub struct Moderation(Api);

impl Moderation {
    pub(crate) fn new(api: Api) -> Self {
        Self(api)
    }

    /// The server decides whether the person may, and says so.
    pub async fn remove(&self, member: &str, removal: Removal) -> ApiResult<()> {
        let (kind, until) = match removal {
            Removal::Kick(length) => (RemovalKind::Kick, Some(after(length))),
            Removal::Ban => (RemovalKind::Ban, None),
        };
        let request = RemoveMemberRequest {
            user_id: member.into(),
            kind: kind.into(),
            until,
            reason: None,
        };
        self.0.remove_member(request).await.map(drop)
    }

    pub async fn removed(&self) -> ApiResult<Vec<Removed>> {
        let listed = self.0.list_bans(ListBansRequest {}).await?;
        Ok(listed.bans.into_iter().map(Removed::from).collect())
    }

    pub async fn let_back_in(&self, member: &str) -> ApiResult<()> {
        let request = UnbanMemberRequest { user_id: member.into() };
        self.0.unban_member(request).await.map(drop)
    }

    /// Those that still work.
    pub async fn invites(&self) -> ApiResult<Vec<Invite>> {
        let listed = self.0.list_invites(ListInvitesRequest {}).await?;
        Ok(listed.invites.into_iter().map(Invite::from).collect())
    }

    /// Makes one for any number of people. Returns its id and its code, which the server does not know again.
    pub async fn invite(&self) -> ApiResult<(String, String)> {
        let request = CreateInviteRequest {
            max_uses: None,
            expires_at: Some(after(INVITE)),
        };
        let created = self.0.create_invite(request).await?;
        Ok((created.invite.unwrap_or_default().invite_id, created.code))
    }

    pub async fn withdraw(&self, invite: &str) -> ApiResult<()> {
        let request = RevokeInviteRequest {
            invite_id: invite.into(),
        };
        self.0.revoke_invite(request).await.map(drop)
    }
}

fn after(length: Duration) -> Timestamp {
    stamp(now_ms().saturating_add(length.as_millis().try_into().unwrap_or(i64::MAX)))
}
