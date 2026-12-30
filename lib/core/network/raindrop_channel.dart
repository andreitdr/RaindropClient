import 'dart:async';
import 'dart:io';

import 'package:grpc/grpc.dart' hide ClientChannel;
import 'package:grpc/service_api.dart' show ClientChannel;
import 'package:http2/transport.dart' show ClientTransportConnection;

import 'api_exception.dart';
import 'tls_pinning.dart';

/// One gRPC connection to one Raindrop server: HTTP/2 inside TLS, the server's
/// certificate pinned the same way it always was. It knows nothing about
/// users, sessions or channels — the per-domain wrappers beside it
/// (`users_api.dart`, …) build their generated clients on [channel] and send
/// every call through [call], so pinning, the session token, deadlines and the
/// translation of a failure into an [ApiException] are done once, here.
class RaindropChannel {
  RaindropChannel._(this.channel, this.pinner, this.host, this.port);

  /// How long a unary call may take before it is given up as `network_error`.
  /// Streams have no deadline: they live as long as they are wanted.
  static const unaryTimeout = Duration(seconds: 20);

  /// For a server this app knows: it has to present the certificate with
  /// [pinnedFingerprint], or one the system trusts. With nothing pinned (null),
  /// only the latter will do.
  factory RaindropChannel.forServer({
    required String host,
    required int port,
    required String? pinnedFingerprint,
  }) => RaindropChannel._to(
    host,
    port,
    CertificatePinner(pinnedFingerprint: pinnedFingerprint),
  );

  /// For a server this app has never spoken to, or one whose new certificate is
  /// to be looked at: accepts any certificate, and holds this channel to it from
  /// then on. Nothing that is not for just anybody may be sent before what the
  /// server says of itself was checked (`ServerTrust`).
  factory RaindropChannel.firstContact({
    required String host,
    required int port,
  }) => RaindropChannel._to(host, port, CertificatePinner.firstContact());

  factory RaindropChannel._to(
    String host,
    int port,
    CertificatePinner pinner,
  ) => RaindropChannel._(
    ClientTransportConnectorChannel(
      _PinnedConnector(host, port, pinner),
      // Only so that calls say they are made over TLS: the connector opens it.
      options: const ChannelOptions(credentials: ChannelCredentials.secure()),
    ),
    pinner,
    host,
    port,
  );

  /// What the generated clients are built on.
  final ClientChannel channel;

  /// The pin this connection checks, and what the last handshake presented.
  final CertificatePinner pinner;

  final String host;
  final int port;

  /// Call options carrying the session [token] as `authorization` metadata —
  /// never anything else, never in a URL — and [timeout] as the deadline
  /// (none for streams).
  CallOptions options({String? token, Duration? timeout = unaryTimeout}) =>
      CallOptions(
        metadata: {'authorization': ?(token == null ? null : 'Bearer $token')},
        timeout: timeout,
      );

  /// Makes one unary call, turning any failure into an [ApiException].
  Future<T> call<T>(
    Future<T> Function(CallOptions options) send, {
    String? token,
    Duration? timeout = unaryTimeout,
  }) async {
    try {
      return await send(options(token: token, timeout: timeout));
    } on Object catch (error) {
      throw translate(error);
    }
  }

  /// [stream] with its failure, if any, turned into an [ApiException].
  Stream<T> stream<T>(Stream<T> stream) => stream.handleError(
    (Object error) => throw translate(error),
    test: (error) => error is! ApiException,
  );

  /// The [ApiException] a failed call amounts to.
  ///
  /// A refusal from the server carries its code as a `google.rpc.ErrorInfo`
  /// reason. A failure with no reason is the transport's: refused by the pin
  /// (`certificate_mismatch`), or the network or the server not answering
  /// (`network_error`).
  ApiException translate(Object error) {
    if (error is ApiException) return error;
    if (error is! GrpcError) return ApiException.network(error);

    final reason = ApiException.reasonOf(error);
    if (reason != null) {
      return ApiException(
        error.code,
        reason,
        error.message ?? reason,
        retryAfter: ApiException.retryAfterOf(error),
        metadata: ApiException.metadataOf(error),
      );
    }

    // grpc reports a refused handshake as a failure to connect, with the
    // HandshakeException folded into the message; the pinner knows for sure.
    if (pinner.rejected) return ApiException.certificateMismatch();

    return switch (error.code) {
      StatusCode.unavailable ||
      StatusCode.deadlineExceeded ||
      StatusCode.cancelled => ApiException.network(error.message ?? error),
      _ => ApiException(
        error.code,
        error.code == StatusCode.unimplemented
            ? 'unimplemented'
            : 'unknown_error',
        error.message ?? 'Unexpected response (${error.codeName}).',
      ),
    };
  }

  Future<void> close() => channel.shutdown();
}

/// Opens a channel's connections through its [CertificatePinner], which
/// package:grpc's own connector would only ask about certificates the system
/// does not trust.
class _PinnedConnector implements ClientTransportConnector {
  _PinnedConnector(this._host, this._port, this._pinner);

  static const _connectTimeout = Duration(seconds: 10);

  final String _host;
  final int _port;
  final CertificatePinner _pinner;
  SecureSocket? _socket;

  @override
  Future<ClientTransportConnection> connect() async {
    final socket = await _pinner.connect(
      _host,
      _port,
      protocols: const ['h2'],
      timeout: _connectTimeout,
    );
    // Don't wait for more to send before sending a request.
    socket.setOption(SocketOption.tcpNoDelay, true);
    _socket = socket;
    return ClientTransportConnection.viaSocket(socket);
  }

  @override
  String get authority => _port == 443 ? _host : '$_host:$_port';

  @override
  Future<void> get done async => _socket?.done;

  @override
  void shutdown() => _socket?.destroy();
}
