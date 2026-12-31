//! The person: one root secret, the accounts it stands for, and everything that keeps it theirs.

mod app_lock;
pub mod authenticator;
mod keeper;
pub mod pairing;
pub mod recovery_check;
pub mod replacement;
mod store;
pub mod vault;

pub use app_lock::{AppLock, UnlockMethod, pin_problem};
pub use keeper::{IdentityError, IdentityKeeper};
pub use store::{ClientIdentity, IdentityStore, Secret, authenticator_id, recovery_id, root_id};
