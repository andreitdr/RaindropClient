//! One gRPC connection to one server.

use std::{
    future::Future,
    io,
    pin::Pin,
    sync::Arc,
    task::{Context, Poll},
    time::Duration,
};

use hyper_util::rt::TokioIo;
use tonic::{
    Request, Response, Status,
    metadata::MetadataValue,
    transport::{Channel, Endpoint, Uri},
};

use super::{Fingerprint, Pinner, TlsStream};
use crate::error::{ApiError, ApiResult};

/// How long a call may take before it is given up as `network_error`. Streams live as long as they are wanted.
const CALL_TIMEOUT: Duration = Duration::from_secs(20);

/// While a call or a stream is open, a connection that stays silent for this long is asked whether it is still there,
/// and dropped when nothing answers: a phone that slept, or a computer that changed networks, would wait for minutes.
const ASK_AFTER: Duration = Duration::from_secs(20);
const ANSWER_WITHIN: Duration = Duration::from_secs(10);

/// HTTP/2 inside TLS, with the server's certificate checked by [`Pinner`]. It connects when first used, and again
/// after the connection drops. It knows nothing about users or channels: those build their generated clients on
/// [`transport`](Self::transport) and send every call through [`call`](Self::call).
#[derive(Clone, Debug)]
pub struct ServerChannel {
    transport: Channel,
    pinner: Arc<Pinner>,
    host: String,
    port: u16,
}

impl ServerChannel {
    /// Must be called within a Tokio runtime. With nothing `pinned`, the first certificate is accepted and recorded.
    pub fn new(host: impl Into<String>, port: u16, pinned: Option<Fingerprint>) -> Self {
        let host = host.into();
        let pinner = Pinner::new(pinned);
        let connector = Connector {
            host: host.clone(),
            port,
            pinner: pinner.clone(),
        };
        // The connector does the TLS, so gRPC sees a plain connection. Its address is only the `:authority`.
        let authority = if host.contains(':') {
            format!("[{host}]:{port}")
        } else {
            format!("{host}:{port}")
        };
        let uri = Uri::builder()
            .scheme("https")
            .authority(authority)
            .path_and_query("/")
            .build();
        let endpoint = Endpoint::from(uri.unwrap_or_else(|_| Uri::from_static("https://invalid.invalid")))
            .http2_keep_alive_interval(ASK_AFTER)
            .keep_alive_timeout(ANSWER_WITHIN);
        Self {
            transport: endpoint.connect_with_connector_lazy(connector),
            pinner,
            host,
            port,
        }
    }

    pub fn transport(&self) -> Channel {
        self.transport.clone()
    }

    pub fn pinner(&self) -> &Arc<Pinner> {
        &self.pinner
    }

    pub fn host(&self) -> &str {
        &self.host
    }

    pub fn port(&self) -> u16 {
        self.port
    }

    /// `message` with the session `token`, which goes nowhere else and never into an address.
    pub fn request<T>(&self, message: T, token: Option<&str>) -> Request<T> {
        let mut request = Request::new(message);
        if let Some(value) = token.and_then(|token| MetadataValue::try_from(format!("Bearer {token}")).ok()) {
            request.metadata_mut().insert("authorization", value);
        }
        request
    }

    /// Waits for one call made with [`request`](Self::request).
    pub async fn call<T>(&self, call: impl Future<Output = Result<Response<T>, Status>>) -> ApiResult<T> {
        self.call_within(CALL_TIMEOUT, call).await
    }

    pub async fn call_within<T>(
        &self,
        limit: Duration,
        call: impl Future<Output = Result<Response<T>, Status>>,
    ) -> ApiResult<T> {
        match tokio::time::timeout(limit, call).await {
            Ok(Ok(response)) => Ok(response.into_inner()),
            Ok(Err(status)) => Err(self.error(&status)),
            Err(_) => Err(ApiError::network("it did not answer in time")),
        }
    }

    /// What a failed call or stream amounts to.
    pub fn error(&self, status: &Status) -> ApiError {
        ApiError::from_status(status, self.pinner.refused())
    }
}

#[derive(Clone)]
struct Connector {
    host: String,
    port: u16,
    pinner: Arc<Pinner>,
}

impl tower_service::Service<Uri> for Connector {
    type Response = TokioIo<TlsStream>;
    type Error = io::Error;
    type Future = Pin<Box<dyn Future<Output = io::Result<Self::Response>> + Send>>;

    fn poll_ready(&mut self, _: &mut Context<'_>) -> Poll<io::Result<()>> {
        Poll::Ready(Ok(()))
    }

    fn call(&mut self, _: Uri) -> Self::Future {
        let Self { host, port, pinner } = self.clone();
        Box::pin(async move { pinner.connect(&host, port, &["h2"]).await.map(TokioIo::new) })
    }
}
