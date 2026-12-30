//! A web socket to a server, for the signalling of a call, and the odd plain request that goes with it. They are
//! the only connections that are not gRPC, because the protocol is LiveKit's own. They get the same certificate
//! check as everything else.

use std::{sync::Arc, time::Duration};

use futures_util::{SinkExt, StreamExt};
use http_body_util::{BodyExt, Full, Limited};
use hyper::{Method, Request, Uri, body::Bytes};
use hyper_util::rt::TokioIo;
use tokio::sync::mpsc;
use tokio_tungstenite::tungstenite::{Message, client::IntoClientRequest, http::HeaderName};

use super::{Pinner, TlsStream};

/// More than any answer about a call is long.
const MAX_BODY: usize = 1024 * 1024;

/// How long an answer that nobody looks at may take.
const PATIENCE: Duration = Duration::from_secs(20);

pub enum SocketEvent {
    Received(Vec<u8>),
    /// Nothing comes after it.
    Closed(String),
}

/// An open socket. Dropping it closes the connection.
pub struct Socket {
    outgoing: mpsc::UnboundedSender<Vec<u8>>,
}

impl Socket {
    pub fn send(&self, frame: Vec<u8>) {
        let _ = self.outgoing.send(frame);
    }
}

/// Opens `url`, which must be `wss`, and hands what arrives to `on_event`.
pub async fn open_socket(
    pinner: &Arc<Pinner>,
    url: &str,
    headers: Vec<(String, String)>,
    on_event: impl Fn(SocketEvent) + Send + 'static,
) -> Result<Socket, String> {
    let mut request = url.into_client_request().map_err(text)?;
    for (name, value) in headers {
        let name: HeaderName = name.parse().map_err(|_| format!("{name} is not a header"))?;
        let value = value
            .parse()
            .map_err(|_| "a header's value cannot be sent".to_owned())?;
        request.headers_mut().insert(name, value);
    }
    let stream = connect(pinner, request.uri(), "wss").await?;
    let (mut socket, _) = tokio_tungstenite::client_async(request, stream).await.map_err(text)?;

    let (outgoing, mut frames) = mpsc::unbounded_channel::<Vec<u8>>();
    tokio::spawn(async move {
        let reason = loop {
            tokio::select! {
                frame = frames.recv() => match frame {
                    Some(frame) => {
                        if let Err(error) = socket.send(Message::Binary(frame.into())).await {
                            break error.to_string();
                        }
                    }
                    None => {
                        let _ = socket.close(None).await;
                        break "closed here".into();
                    }
                },
                message = socket.next() => match message {
                    Some(Ok(Message::Binary(frame))) => on_event(SocketEvent::Received(frame.into())),
                    Some(Ok(Message::Close(_))) | None => break "closed by the server".into(),
                    Some(Ok(_)) => {}
                    Some(Err(error)) => break error.to_string(),
                },
            }
        };
        on_event(SocketEvent::Closed(reason));
    });
    Ok(Socket { outgoing })
}

pub struct HttpResponse {
    pub status: u16,
    pub headers: Vec<(String, String)>,
    pub body: Vec<u8>,
}

/// Reads `url`, which must be `https`.
pub async fn get(pinner: &Arc<Pinner>, url: &str, headers: Vec<(String, String)>) -> Result<HttpResponse, String> {
    ask(pinner, url, Method::GET, headers, String::new()).await
}

/// Sends `body` to `url`, which must be `https` and have a certificate that the system trusts.
pub async fn post_json(url: &str, body: String) -> Result<HttpResponse, String> {
    let headers = vec![("content-type".into(), "application/json".into())];
    let pinner = Pinner::of_the_system();
    let asked = ask(&pinner, url, Method::POST, headers, body);
    let answered = tokio::time::timeout(PATIENCE, asked).await;
    answered.unwrap_or_else(|_| Err("no answer".into()))
}

async fn ask(
    pinner: &Arc<Pinner>,
    url: &str,
    method: Method,
    headers: Vec<(String, String)>,
    body: String,
) -> Result<HttpResponse, String> {
    let uri: Uri = url.parse().map_err(text)?;
    let stream = connect(pinner, &uri, "https").await?;
    let path = uri.path_and_query().map_or("/", |path| path.as_str());
    let authority = uri.authority().map_or("", |authority| authority.as_str());
    let mut request = Request::builder().method(method).uri(path).header("host", authority);
    for (name, value) in headers {
        request = request.header(name, value);
    }
    let request = request.body(Full::new(Bytes::from(body))).map_err(text)?;
    let (mut sender, connection) = hyper::client::conn::http1::handshake(TokioIo::new(stream))
        .await
        .map_err(text)?;
    tokio::spawn(connection);
    let response = sender.send_request(request).await.map_err(text)?;
    let status = response.status().as_u16();
    let headers = response
        .headers()
        .iter()
        .filter_map(|(name, value)| Some((name.to_string(), value.to_str().ok()?.to_owned())))
        .collect();
    let body = Limited::new(response.into_body(), MAX_BODY)
        .collect()
        .await
        .map_err(text)?;
    Ok(HttpResponse {
        status,
        headers,
        body: body.to_bytes().into(),
    })
}

async fn connect(pinner: &Arc<Pinner>, uri: &Uri, scheme: &str) -> Result<TlsStream, String> {
    if uri.scheme_str() != Some(scheme) {
        return Err("a call is only ever signalled over TLS".into());
    }
    let host = uri.host().ok_or("the address has no host")?;
    let host = host.trim_start_matches('[').trim_end_matches(']');
    let port = uri.port_u16().unwrap_or(443);
    pinner.connect(host, port, &["http/1.1"]).await.map_err(text)
}

fn text(error: impl std::fmt::Display) -> String {
    error.to_string()
}
