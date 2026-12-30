//! A server's roles, what they allow, and who has them.
//!
//! What there is to allow comes from the server, so that each shows what it has, whatever this app was built with.

use std::sync::Arc;

use futures_util::future::BoxFuture;
use raindrop_proto::v1::{
    self, AssignRoleRequest, CreateRoleRequest, DeleteRoleRequest, GetMemberRolesRequest, GetRoleRequest,
    ListPermissionsRequest, ListRolesRequest, PermissionSet, RoleKind, UnassignRoleRequest, UpdateRoleRequest,
};
use tokio::sync::watch;

use crate::{
    error::{ApiError, ApiResult},
    net::{Api, Updates},
    servers::{
        followed::{Applied, Followed, changes_permissions},
        permissions,
    },
    tasks::Tasks,
};

/// The longest name the server takes.
pub const MAX_NAME: usize = 64;

/// In the order they are shown in.
const CATEGORIES: [(&str, &str); 7] = [
    ("general", "General"),
    ("text", "Text"),
    ("voice", "Voice"),
    ("channels", "Channels"),
    ("moderation", "Moderation"),
    ("administration", "Administration"),
    (OTHER, "Other"),
];
const OTHER: &str = "other";

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Role {
    pub id: String,
    pub name: String,
    pub kind: Kind,
    position: i32,
    pub permissions: Vec<String>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Kind {
    Custom,
    /// Every member has it.
    Everyone,
    Owner,
}

impl From<v1::Role> for Role {
    fn from(role: v1::Role) -> Self {
        Self {
            kind: match role.kind() {
                RoleKind::Everyone => Kind::Everyone,
                RoleKind::Owner => Kind::Owner,
                RoleKind::Custom | RoleKind::Unspecified => Kind::Custom,
            },
            id: role.role_id,
            name: role.name,
            position: role.position,
            permissions: role.permissions,
        }
    }
}

/// Something that a role can allow.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Permission {
    pub name: String,
    pub title: String,
    pub summary: String,
    category: String,
}

impl From<v1::PermissionDescription> for Permission {
    fn from(described: v1::PermissionDescription) -> Self {
        let title = described.title.filter(|title| !title.is_empty());
        let is_known = CATEGORIES.iter().any(|(id, _)| *id == described.category);
        Self {
            title: title.unwrap_or_else(|| in_words(&described.name)),
            category: if is_known { described.category } else { OTHER.into() },
            summary: described.summary,
            name: described.name,
        }
    }
}

/// `manage_roles` becomes "Manage roles".
fn in_words(name: &str) -> String {
    let words = name.replace('_', " ");
    let mut letters = words.chars();
    let first = letters.next().map(|first| first.to_uppercase().collect::<String>());
    first.unwrap_or_default() + letters.as_str()
}

/// Under their headings, without those that have none.
pub fn grouped(permissions: &[Permission]) -> Vec<(&'static str, Vec<&Permission>)> {
    let of = |category: &str| permissions.iter().filter(|held| held.category == category).collect();
    let groups = CATEGORIES.iter().map(|(id, title)| (*title, of(id)));
    groups.filter(|(_, group): &(_, Vec<_>)| !group.is_empty()).collect()
}

/// Whether somebody who may do what is in `held` may change or hand out a role that allows `permissions`. Nobody may
/// give what they do not have.
pub fn can_give(held: &[String], permissions: &[String]) -> bool {
    can_manage(held) && permissions.iter().all(|allowed| held.contains(allowed))
}

pub fn can_manage(held: &[String]) -> bool {
    held.iter().any(|held| held == permissions::MANAGE_ROLES)
}

/// Everybody's first, and then from the highest.
fn sort(roles: &mut [Role]) {
    roles.sort_by_cached_key(|role| (role.kind != Kind::Everyone, -role.position, role.name.to_lowercase()));
}

pub struct Roles {
    api: Api,
    all: Arc<Followed<Vec<Role>>>,
    permissions: Arc<Followed<Vec<Permission>>>,
    /// Tells whenever a role or who has it may be another.
    changed: Arc<watch::Sender<()>>,
}

impl Roles {
    pub(crate) fn start(api: Api, updates: impl Fn() -> Updates, tasks: &Tasks) -> Self {
        let roles = Self {
            api: api.clone(),
            all: Arc::default(),
            permissions: Arc::default(),
            changed: Arc::default(),
        };
        let (reading, changed) = (api.clone(), roles.changed.clone());
        let read = move || -> BoxFuture<'static, _> {
            let (api, changed) = (reading.clone(), changed.clone());
            Box::pin(async move {
                let listed = api.list_roles(ListRolesRequest {}).await?;
                let mut roles: Vec<_> = listed.roles.into_iter().map(Role::from).collect();
                sort(&mut roles);
                changed.send_replace(());
                Ok(roles)
            })
        };
        // They change seldom, and a button for what cannot be done is worse than reading all of them again.
        let follow = roles
            .all
            .clone()
            .follow(updates(), read, |_, event| match changes_permissions(event) {
                true => Applied::ReadAgain,
                false => Applied::Nothing,
            });
        tasks.spawn(follow);
        let read = move || -> BoxFuture<'static, _> {
            let api = api.clone();
            Box::pin(async move {
                let listed = api.list_permissions(ListPermissionsRequest {}).await?;
                Ok(listed.permissions.into_iter().map(Permission::from).collect())
            })
        };
        let follow = roles
            .permissions
            .clone()
            .follow(updates(), read, |_, _| Applied::Nothing);
        tasks.spawn(follow);
        roles
    }

    /// Every role on the server.
    pub fn all(&self) -> &Followed<Vec<Role>> {
        &self.all
    }

    /// Everything there is to allow, in the order the server has it.
    pub fn permissions(&self) -> &Followed<Vec<Permission>> {
        &self.permissions
    }

    /// Tells when what [`one`](Self::one) and [`of`](Self::of) gave may no longer be so.
    pub fn watch(&self) -> watch::Receiver<()> {
        self.changed.subscribe()
    }

    /// A role, and the ids of those who have it.
    pub async fn one(&self, id: &str) -> ApiResult<(Role, Vec<String>)> {
        let found = self.api.get_role(GetRoleRequest { role_id: id.into() }).await?;
        Ok((required(found.role)?, found.member_ids))
    }

    /// The ids of the roles that a member has.
    pub async fn of(&self, member: &str) -> ApiResult<Vec<String>> {
        let request = GetMemberRolesRequest { user_id: member.into() };
        let held = self.api.get_member_roles(request).await?;
        Ok(held.roles.into_iter().map(|role| role.role_id).collect())
    }

    pub async fn create(&self, name: &str, permissions: Vec<String>) -> ApiResult<()> {
        let request = CreateRoleRequest {
            name: name.into(),
            permissions,
            position: None,
        };
        self.api.create_role(request).await?;
        self.read_again();
        Ok(())
    }

    /// Changes what is given, and leaves the rest.
    pub async fn change(&self, id: &str, name: Option<String>, permissions: Option<Vec<String>>) -> ApiResult<()> {
        let request = UpdateRoleRequest {
            role_id: id.into(),
            name,
            permissions: permissions.map(|permissions| PermissionSet { permissions }),
            position: None,
        };
        self.api.update_role(request).await?;
        self.read_again();
        Ok(())
    }

    pub async fn delete(&self, id: &str) -> ApiResult<()> {
        self.api.delete_role(DeleteRoleRequest { role_id: id.into() }).await?;
        self.read_again();
        Ok(())
    }

    pub async fn give(&self, id: &str, member: &str) -> ApiResult<()> {
        let (user_id, role_id) = (member.into(), id.into());
        self.api.assign_role(AssignRoleRequest { user_id, role_id }).await?;
        self.changed.send_replace(());
        Ok(())
    }

    pub async fn take(&self, id: &str, member: &str) -> ApiResult<()> {
        let (user_id, role_id) = (member.into(), id.into());
        self.api.unassign_role(UnassignRoleRequest { user_id, role_id }).await?;
        self.changed.send_replace(());
        Ok(())
    }

    /// The event that says so may be on its way, or the stream down.
    fn read_again(&self) {
        self.all.read_again();
    }
}

fn required(role: Option<v1::Role>) -> ApiResult<Role> {
    role.map(Role::from)
        .ok_or_else(|| ApiError::network("the server did not say which role"))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn permission(name: &str, title: Option<&str>, category: &str) -> Permission {
        Permission::from(v1::PermissionDescription {
            name: name.into(),
            summary: String::new(),
            title: title.map(str::to_owned),
            category: category.into(),
        })
    }

    #[test]
    fn what_a_server_can_allow_is_grouped_whatever_it_is() {
        let all = [
            permission("ban_members", Some("Ban members"), "moderation"),
            permission("send_messages", None, "text"),
            permission("fly", None, "flight"),
            permission("read_messages", Some(""), "text"),
        ];
        let groups = grouped(&all);
        let titles: Vec<_> = groups
            .iter()
            .map(|(title, group)| (*title, group.iter().map(|held| held.title.as_str()).collect::<Vec<_>>()))
            .collect();
        let expected = [
            ("Text", vec!["Send messages", "Read messages"]),
            ("Moderation", vec!["Ban members"]),
            ("Other", vec!["Fly"]),
        ];
        assert_eq!(titles, expected);
    }

    #[test]
    fn nobody_gives_what_they_do_not_have() {
        let held = |names: &[&str]| names.iter().map(|name| (*name).to_owned()).collect::<Vec<_>>();
        let manager = held(&["manage_roles", "send_messages"]);
        assert!(can_give(&manager, &held(&["send_messages"])));
        assert!(can_give(&manager, &[]));
        assert!(!can_give(&manager, &held(&["send_messages", "ban_members"])));
        assert!(!can_give(&held(&["send_messages"]), &held(&["send_messages"])));
    }

    #[test]
    fn roles_are_listed_from_the_highest_after_everybodys() {
        let role = |name: &str, kind, position| Role {
            id: name.into(),
            name: name.into(),
            kind,
            position,
            permissions: Vec::new(),
        };
        let mut roles = [
            role("zoo", Kind::Custom, 1),
            role("owner", Kind::Owner, 100),
            role("Ant", Kind::Custom, 1),
            role("everyone", Kind::Everyone, 0),
        ];
        sort(&mut roles);
        let names: Vec<_> = roles.iter().map(|role| role.name.as_str()).collect();
        assert_eq!(names, ["everyone", "owner", "Ant", "zoo"]);
    }
}
