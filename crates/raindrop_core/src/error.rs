//! Why something did not work, in the words the server or this app has for it.

use std::{collections::HashMap, time::Duration};

use tonic::{Code, Status};
use tonic_types::StatusExt;

/// The `ErrorInfo.domain` of every refusal by a Raindrop server.
const DOMAIN: &str = "raindrop";

/// A refusal by the server, or a failure to reach it.
///
/// [`code`](Self::code) is the contract: one of those in RaindropProto's `docs/errors.md`, or this client's own
/// `certificate_mismatch` and `network_error`. The message is written for people.
#[derive(Clone, Debug, PartialEq, thiserror::Error)]
#[error("{message}")]
pub struct ApiError {
    pub code: String,
    pub message: String,
    /// How long the server asked to be left alone, with `rate_limited`.
    pub retry_after: Option<Duration>,
    /// Facts beyond the code, such as `until` on a kick.
    pub metadata: HashMap<String, String>,
}

pub type ApiResult<T> = Result<T, ApiError>;

impl ApiError {
    pub fn new(code: impl Into<String>, message: impl Into<String>) -> Self {
        Self {
            code: code.into(),
            message: message.into(),
            retry_after: None,
            metadata: HashMap::new(),
        }
    }

    pub fn certificate_mismatch() -> Self {
        Self::new(
            "certificate_mismatch",
            "This server's TLS certificate does not match the one pinned for it. It may have changed legitimately \
             (ask the owner), or this network connection may not be trustworthy.",
        )
    }

    pub fn network(reason: impl std::fmt::Display) -> Self {
        Self::new("network_error", format!("Could not reach the server: {reason}"))
    }

    /// It is over for whatever was still to be done in it.
    pub fn session_ended() -> Self {
        Self::new("session_ended", "The session with this server is over.")
    }

    pub fn is(&self, code: &str) -> bool {
        self.code == code
    }

    pub fn is_network(&self) -> bool {
        self.is("network_error")
    }

    pub fn is_certificate_mismatch(&self) -> bool {
        self.is("certificate_mismatch")
    }

    /// What a failed call amounts to. A failure without a reason from a Raindrop server is the connection's:
    /// `certificate_refused` says whether that was the pin.
    pub fn from_status(status: &Status, certificate_refused: bool) -> Self {
        let details = status.get_error_details();
        if let Some(info) = details.error_info()
            && info.domain == DOMAIN
            && !info.reason.is_empty()
        {
            return Self {
                code: info.reason.clone(),
                message: if status.message().is_empty() {
                    info.reason.clone()
                } else {
                    status.message().to_owned()
                },
                retry_after: details.retry_info().and_then(|retry| retry.retry_delay),
                metadata: info.metadata.clone(),
            };
        }
        if certificate_refused {
            return Self::certificate_mismatch();
        }
        let never_answered = matches!(
            status.code(),
            Code::Unavailable | Code::DeadlineExceeded | Code::Cancelled
        );
        if never_answered || std::error::Error::source(status).is_some() {
            return Self::network(status.message());
        }
        let code = if status.code() == Code::Unimplemented {
            "unimplemented"
        } else {
            "unknown_error"
        };
        let message = if status.message().is_empty() {
            format!("Unexpected response ({:?}).", status.code())
        } else {
            status.message().to_owned()
        };
        Self::new(code, message)
    }
}
