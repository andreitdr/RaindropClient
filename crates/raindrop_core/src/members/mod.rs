//! Who is on a server: the members with their presence, what somebody goes by, and what the person may do there.

mod moderation;
mod names;
mod profiles;
pub mod reports;
pub mod roles;
pub(crate) mod roster;
#[cfg(test)]
mod tests;

pub use moderation::{Invite, Moderation, Removal, Removed};
pub use names::{Name, Names};
pub use profiles::{MAX_ABOUT, Picture, Profile, ProfileError, Profiles, picture_from};
pub use reports::Reports;
pub use roles::Roles;
pub use roster::{Member, Roster};

use std::sync::Arc;

use raindrop_proto::v1::{GetMyRolesRequest, GetMyRolesResponse};

use crate::{
    net::{Api, Updates},
    servers::followed::{Applied, Followed, changes_permissions},
    tasks::Tasks,
};

/// The person's own roles on a server, and what they may do on all of it. In a channel it may be more or less.
pub struct MyRoles(Arc<Followed<GetMyRolesResponse>>);

impl MyRoles {
    pub(crate) fn start(api: Api, updates: Updates, tasks: &Tasks) -> Self {
        let roles = Arc::<Followed<GetMyRolesResponse>>::default();
        let read = move || -> futures_util::future::BoxFuture<'static, _> {
            let api = api.clone();
            Box::pin(async move { api.get_my_roles(GetMyRolesRequest {}).await })
        };
        tasks.spawn(
            roles
                .clone()
                .follow(updates, read, |_, event| match changes_permissions(event) {
                    true => Applied::ReadAgain,
                    false => Applied::Nothing,
                }),
        );
        Self(roles)
    }

    pub fn roles(&self) -> &Followed<GetMyRolesResponse> {
        &self.0
    }

    /// Whether the person may do this everywhere on the server: one of [`permissions`](crate::servers::permissions).
    /// Not while that is not known.
    pub fn can(&self, permission: &str) -> bool {
        let roles = self.0.watch();
        let roles = roles.borrow();
        roles
            .ready()
            .is_some_and(|roles| roles.permissions.iter().any(|held| held == permission))
    }
}
