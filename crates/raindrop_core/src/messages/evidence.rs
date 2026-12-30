//! What the person has to judge somebody's changed identity key by.

use raindrop_crypto::{identity::safety_number, store::PendingIdentityChange};
use raindrop_proto::v1::{IdentityResetReason, ListDevicesRequest};

use crate::{
    servers::{ServerSession, device::DeviceState},
    time::stamp_ms,
};

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Evidence {
    /// The number with the key that was trusted until now, if there was one.
    pub trusted_number: Option<String>,
    pub presented_number: String,
    pub listed: Listed,
    /// When and how the server says that this key took the other's place.
    pub replaced: Option<(i64, Replaced)>,
}

/// The key the server gives for them. It could give any, so that it is the same proves nothing.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Listed {
    Same,
    Another(Vec<u8>),
    Nothing,
    /// It could not be asked.
    Unknown,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Replaced {
    WithRecoveryWords,
    /// The server's owner gave the account to somebody with another identity.
    ByTheOwner,
}

/// `None` when this device is not set up on the server: then there is nothing to compare with.
pub async fn gather(
    session: &ServerSession,
    device: Option<&DeviceState>,
    change: &PendingIdentityChange,
) -> Option<Evidence> {
    let Some(DeviceState::Ready(me)) = device else {
        return None;
    };
    let number = |key: &[u8]| safety_number(&me.user_id, &me.user_identity_key, &change.user_id, key);
    let request = ListDevicesRequest {
        user_ids: vec![change.user_id.clone()],
    };
    let (mut listed, mut replaced) = (Listed::Nothing, None);
    match session.api.list_devices(request).await {
        Ok(answer) => {
            let theirs = answer.users.into_iter().find(|user| user.user_id == change.user_id);
            if let Some((user, key)) = theirs.and_then(|user| Some((user.clone(), user.identity_key?))) {
                if key == change.presented_key {
                    listed = Listed::Same;
                    let how = match user.identity_reset_reason() {
                        IdentityResetReason::RecoveryWords => Some(Replaced::WithRecoveryWords),
                        IdentityResetReason::Claimed => Some(Replaced::ByTheOwner),
                        IdentityResetReason::Unspecified => None,
                    };
                    let at = user.identity_reset_at.as_ref();
                    replaced = at.map(|at| stamp_ms(Some(at))).zip(how);
                } else {
                    listed = Listed::Another(key);
                }
            }
        }
        Err(error) => {
            log::warn!("{}: could not ask for a member's key: {error}", session.server.host);
            listed = Listed::Unknown;
        }
    }
    Some(Evidence {
        trusted_number: change.pinned_key.as_deref().map(number),
        presented_number: number(&change.presented_key),
        listed,
        replaced,
    })
}
