// A server that answers the handshake and signs anybody in, with whatever
// certificate a test gives it, and that can change it for another as it runs.
import 'dart:io';

import 'package:grpc/grpc.dart';
import 'package:protobuf/well_known_types/google/protobuf/timestamp.pb.dart';
import 'package:raindrop_client/core/network/grpc/protocol.dart' as pb;

import 'test_certificates.dart';

class FakeServer {
  FakeServer._(this.identity);

  /// Its identity key, which signs the certificate it speaks of.
  final TestKey identity;

  static const username = 'alice';
  static const newToken = 'a new session';

  late TestCertificate _certificate;
  Server? _server;
  int? _port;

  /// The certificate it says it has, when that is not the one presented: as
  /// with a proxy in front of it, which has its own.
  TestCertificate? speaksOf;

  /// The person's root as it is sealed here, for whoever asks with their
  /// recovery words.
  List<int> sealedRoot = const [];

  /// Every call that arrived, by method name, with the session token it had.
  final calls = <({String method, String? token})>[];

  Iterable<String> get tokens => calls.map((call) => call.token).nonNulls;

  int get port => _port!;

  static Future<FakeServer> start(
    TestCertificate certificate, {
    TestKey? identity,
  }) async {
    final server = FakeServer._(identity ?? TestKey());
    await server.present(certificate);
    return server;
  }

  /// Goes on at the same address with [certificate]: open connections end.
  Future<void> present(TestCertificate certificate) async {
    await stop();
    _certificate = certificate;
    final server = _server = Server.create(
      services: [_Handshake(this), _Users(this), _Devices(this)],
    );
    await server.serve(
      address: InternetAddress.loopbackIPv4,
      port: _port ?? 0,
      security: ServerTlsCredentials(
        certificate: certificate.pem,
        privateKey: certificate.privateKeyPem,
      ),
    );
    _port = server.port;
  }

  Future<void> stop() async {
    await _server?.shutdown();
    _server = null;
  }

  void _arrived(ServiceCall call, String method) => calls.add((
    method: method,
    token: call.clientMetadata?['authorization']?.replaceFirst('Bearer ', ''),
  ));

  pb.UserProfile _user(String id) => pb.UserProfile(
    userId: id,
    username: username,
    state: pb.UserState.USER_STATE_ACTIVE,
    createdAt: _now(),
  );

  static Timestamp _now() => Timestamp.fromDateTime(DateTime.now().toUtc());
}

class _Handshake extends pb.ServerServiceBase {
  _Handshake(this._server);

  final FakeServer _server;

  @override
  Future<pb.GetServerInfoResponse> getServerInfo(
    ServiceCall call,
    pb.GetServerInfoRequest request,
  ) async {
    _server._arrived(call, 'GetServerInfo');
    final certificate = _server.speaksOf ?? _server._certificate;
    return pb.GetServerInfoResponse(
      protocolVersion: '2',
      tlsFingerprint: certificate.fingerprint.toUpperCase(),
      identityKey: _server.identity.publicKey,
      tlsBindingSignature: _server.identity.vouchFor(certificate),
    );
  }
}

class _Users extends pb.UserServiceBase {
  _Users(this._server);

  final FakeServer _server;

  @override
  Future<pb.GetMeResponse> getMe(
    ServiceCall call,
    pb.GetMeRequest request,
  ) async {
    _server._arrived(call, 'GetMe');
    return pb.GetMeResponse(user: _server._user('me'));
  }

  @override
  Future<pb.BeginAuthResponse> beginAuth(
    ServiceCall call,
    pb.BeginAuthRequest request,
  ) async {
    _server._arrived(call, 'BeginAuth');
    return pb.BeginAuthResponse(nonce: List.filled(32, 7));
  }

  @override
  Future<pb.CompleteAuthResponse> completeAuth(
    ServiceCall call,
    pb.CompleteAuthRequest request,
  ) async {
    _server._arrived(call, 'CompleteAuth');
    return pb.CompleteAuthResponse(
      session: pb.Session(
        user: _server._user(request.userId),
        token: FakeServer.newToken,
        expiresAt: FakeServer._now(),
      ),
    );
  }

  @override
  Future<pb.LogoutResponse> logout(
    ServiceCall call,
    pb.LogoutRequest request,
  ) async {
    _server._arrived(call, 'Logout');
    return pb.LogoutResponse();
  }

  static Never _not() => throw const GrpcError.unimplemented();

  @override
  Future<pb.GetUserStatusResponse> getUserStatus(_, _) async => _not();
  @override
  Future<pb.CheckUsernameResponse> checkUsername(_, _) async => _not();
  @override
  Future<pb.RequestRecoveryResponse> requestRecovery(_, _) async => _not();
  @override
  Future<pb.LookupUserResponse> lookupUser(_, _) async => _not();
  @override
  Future<pb.ChangeUsernameResponse> changeUsername(_, _) async => _not();
  @override
  Future<pb.LeaveServerResponse> leaveServer(_, _) async => _not();
}

/// Only what recovering with the words asks for.
class _Devices extends Service {
  _Devices(FakeServer server) {
    $addMethod(
      ServiceMethod<pb.GetSealedRootRequest, pb.GetSealedRootResponse>(
        'GetSealedRoot',
        (ServiceCall call, Future<pb.GetSealedRootRequest> request) async {
          await request;
          server._arrived(call, 'GetSealedRoot');
          return pb.GetSealedRootResponse(sealedRoot: server.sealedRoot);
        },
        false,
        false,
        pb.GetSealedRootRequest.fromBuffer,
        (response) => response.writeToBuffer(),
      ),
    );
  }

  @override
  String get $name => 'raindrop.v1.DeviceService';
}
