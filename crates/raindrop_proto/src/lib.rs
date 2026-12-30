//! The wire protocol, from `../RaindropProto`. Generated and committed: see `examples/generate.rs`.

/// `raindrop.v1`: what the client and the server say to each other, and what is inside an encrypted message.
#[allow(clippy::all)]
pub mod v1 {
    include!("generated/raindrop.v1.rs");
}
