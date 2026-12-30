//! The person: one root secret, the accounts it stands for, and everything that keeps it theirs.

pub mod authenticator;
mod keeper;
pub mod pairing;
pub mod recovery_check;
mod store;
pub mod vault;

pub use keeper::{IdentityError, IdentityKeeper};
pub use store::{ClientIdentity, IdentityStore, Secret, recovery_id};
