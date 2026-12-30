//! The TLS check and the translation of failures, against a small server with a certificate of its own.

use std::{collections::HashMap, net::SocketAddr, time::Duration};

use raindrop_core::{
    error::ApiError,
    net::{Fingerprint, ServerChannel, SocketEvent, open_socket},
};
use raindrop_proto::v1::{
    GetServerInfoRequest, GetServerInfoResponse,
    server_service_client::ServerServiceClient,
    server_service_server::{ServerService, ServerServiceServer},
};
use raindrop_testing::TlsServer;
use tokio::{net::TcpListener, sync::mpsc};
use tonic::{Code, Request, Response, Status};
use tonic_types::{ErrorDetails, StatusExt};

struct Server;

#[tonic::async_trait]
impl ServerService for Server {
    async fn get_server_info(
        &self,
        request: Request<GetServerInfoRequest>,
    ) -> Result<Response<GetServerInfoResponse>, Status> {
        let Some(token) = request.metadata().get("authorization") else {
            return Ok(Response::new(GetServerInfoResponse {
                protocol_version: "2".into(),
                ..Default::default()
            }));
        };
        Err(match token.to_str().unwrap() {
            "Bearer hurried" => {
                let mut details = ErrorDetails::new();
                details.set_error_info(
                    "rate_limited",
                    "raindrop",
                    HashMap::from([("until".into(), "later".into())]),
                );
                details.set_retry_info(Some(Duration::from_secs(7)));
                Status::with_error_details(Code::ResourceExhausted, "Slow down.", details)
            }
            "Bearer elsewhere" => Status::with_error_details(
                Code::Internal,
                "no",
                ErrorDetails::with_error_info("x", "example.com", []),
            ),
            _ => Status::unimplemented(""),
        })
    }
}

/// Serves gRPC, or an echoing web socket to a caller that asks for HTTP/1.1.
async fn serve() -> (SocketAddr, Fingerprint) {
    let server = TlsServer::bind(&["h2", "http/1.1"]).await;
    let (address, fingerprint) = (server.address(), Fingerprint::of(&server.certificate().into()));
    let (accepted, streams) = mpsc::unbounded_channel();
    tokio::spawn(async move {
        loop {
            let mut stream = server.accept().await;
            if stream.get_ref().1.alpn_protocol() == Some(b"http/1.1") {
                tokio::spawn(echo(stream));
            } else {
                // tonic only knows how to serve a few kinds of streams, so it gets one end of a pipe.
                let (mut near, far) = tokio::io::duplex(64 * 1024);
                accepted.send(Ok::<_, std::io::Error>(far)).unwrap();
                tokio::spawn(async move { tokio::io::copy_bidirectional(&mut stream, &mut near).await });
            }
        }
    });
    tokio::spawn(
        tonic::transport::Server::builder()
            .add_service(ServerServiceServer::new(Server))
            .serve_with_incoming(tokio_stream(streams)),
    );
    (address, fingerprint)
}

fn tokio_stream<T>(mut from: mpsc::UnboundedReceiver<T>) -> impl futures_util::Stream<Item = T> {
    futures_util::stream::poll_fn(move |context| from.poll_recv(context))
}

async fn echo(stream: tokio_rustls::server::TlsStream<tokio::net::TcpStream>) {
    use futures_util::{SinkExt, StreamExt};
    let mut socket = tokio_tungstenite::accept_async(stream).await.unwrap();
    while let Some(Ok(message)) = socket.next().await {
        if message.is_binary() && socket.send(message).await.is_err() {
            return;
        }
    }
}

async fn ask(channel: &ServerChannel, token: Option<&str>) -> Result<GetServerInfoResponse, ApiError> {
    let mut client = ServerServiceClient::new(channel.transport());
    let request = channel.request(GetServerInfoRequest::default(), token);
    channel.call(client.get_server_info(request)).await
}

#[tokio::test]
async fn the_first_certificate_is_recorded_and_then_required() {
    let (address, fingerprint) = serve().await;

    let first = ServerChannel::new(address.ip().to_string(), address.port(), None);
    assert_eq!(ask(&first, None).await.unwrap().protocol_version, "2");
    assert_eq!(first.pinner().presented(), Some(fingerprint.clone()));

    let written = fingerprint.as_str().to_uppercase();
    let again = ServerChannel::new(
        address.ip().to_string(),
        address.port(),
        Some(Fingerprint::parse(&written)),
    );
    assert!(ask(&again, None).await.is_ok());

    let other = Fingerprint::parse(&"ab".repeat(32));
    let refused = ServerChannel::new(address.ip().to_string(), address.port(), Some(other));
    let error = ask(&refused, None).await.unwrap_err();
    assert!(error.is_certificate_mismatch(), "{error:?}");
    refused.pinner().pin(fingerprint);
    assert!(
        ask(&refused, None).await.is_ok(),
        "the same channel connects once the right one is pinned"
    );
}

#[tokio::test]
async fn failures_have_the_servers_code_or_the_clients_own() {
    let (address, _) = serve().await;
    let channel = ServerChannel::new(address.ip().to_string(), address.port(), None);

    let hurried = ask(&channel, Some("hurried")).await.unwrap_err();
    assert_eq!(
        (hurried.code.as_str(), hurried.message.as_str()),
        ("rate_limited", "Slow down.")
    );
    assert_eq!(hurried.retry_after, Some(Duration::from_secs(7)));
    assert_eq!(hurried.metadata["until"], "later");
    assert_eq!(
        ask(&channel, Some("elsewhere")).await.unwrap_err().code,
        "unknown_error"
    );
    assert_eq!(ask(&channel, Some("nothing")).await.unwrap_err().code, "unimplemented");

    let nobody = TcpListener::bind("127.0.0.1:0").await.unwrap().local_addr().unwrap();
    let unreachable = ServerChannel::new("127.0.0.1", nobody.port(), None);
    let error = ask(&unreachable, None).await.unwrap_err();
    assert!(error.is_network(), "{error:?}");
}

#[tokio::test]
async fn a_calls_socket_gets_the_same_check() {
    let (address, fingerprint) = serve().await;
    let url = format!("wss://{address}/rtc?access_token=x");
    let pinned = ServerChannel::new("127.0.0.1", address.port(), Some(fingerprint));
    let (events, mut received) = mpsc::unbounded_channel();
    let socket = open_socket(
        pinned.pinner(),
        &url,
        vec![("x-test".into(), "1".into())],
        move |event| {
            let _ = events.send(event);
        },
    )
    .await
    .unwrap();
    socket.send(b"hello".to_vec());
    assert!(matches!(received.recv().await, Some(SocketEvent::Received(frame)) if frame == b"hello"));
    drop(socket);
    assert!(matches!(received.recv().await, Some(SocketEvent::Closed(_))));

    let stranger = ServerChannel::new("127.0.0.1", address.port(), Some(Fingerprint::parse("00")));
    assert!(open_socket(stranger.pinner(), &url, vec![], |_| ()).await.is_err());
    let plain = url.replace("wss", "ws");
    assert!(
        open_socket(pinned.pinner(), &plain, vec![], |_| ()).await.is_err(),
        "never without TLS"
    );
}
