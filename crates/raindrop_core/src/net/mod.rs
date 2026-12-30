//! Talking to a server: one TLS check for everything, gRPC on top of it, and the sockets of a call.

mod api;
mod channel;
mod events;
mod socket;
mod tls;

pub use api::Api;
#[cfg(test)]
pub(crate) use api::Lost;
pub use channel::ServerChannel;
pub use events::{EventStream, StreamStatus, Update, Updates};
pub(crate) use socket::post_json;
pub use socket::{HttpResponse, Socket, SocketEvent, get, open_socket};
pub use tls::{Fingerprint, Pinner, TlsStream};
