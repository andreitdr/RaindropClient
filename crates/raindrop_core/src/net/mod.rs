//! Talking to a server: one TLS check for everything, gRPC on top of it, and the sockets of a call.

mod api;
mod channel;
mod socket;
mod tls;

pub use api::Api;
pub use channel::ServerChannel;
pub use socket::{HttpResponse, Socket, SocketEvent, get, open_socket};
pub use tls::{Fingerprint, Pinner, TlsStream};
