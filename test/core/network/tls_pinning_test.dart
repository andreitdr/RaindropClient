// Which certificates a connection accepts, over real TLS against a server on
// this machine: on first contact, for a server that is pinned, and for one that
// is not, by the gRPC channel and by the sockets the voice library opens.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:grpc/grpc.dart' show ConnectionState;
import 'package:raindrop_client/core/network/api_exception.dart';
import 'package:raindrop_client/core/network/pin_registry.dart';
import 'package:raindrop_client/core/network/raindrop_channel.dart';
import 'package:raindrop_client/core/network/users_api.dart';

import '../../support/fake_server.dart';
import '../../support/test_certificates.dart';

final _refused = throwsA(
  isA<ApiException>().having((e) => e.code, 'code', 'certificate_mismatch'),
);

void main() {
  final authority = TestAuthority();
  setUpAll(authority.trust);

  group('the gRPC channel', () {
    late FakeServer server;
    tearDown(() => server.stop());

    RaindropChannel known({TestCertificate? pinned}) {
      final channel = RaindropChannel.forServer(
        host: 'localhost',
        port: server.port,
        pinnedFingerprint: pinned?.fingerprint,
      );
      addTearDown(channel.close);
      return channel;
    }

    RaindropChannel stranger() {
      final channel = RaindropChannel.firstContact(
        host: 'localhost',
        port: server.port,
      );
      addTearDown(channel.close);
      return channel;
    }

    Future<void> ask(RaindropChannel channel) => UsersApi(channel).serverInfo();

    /// The server goes on with [certificate], and [channel] has noticed that
    /// its connection ended.
    Future<void> changeTo(
      TestCertificate certificate,
      RaindropChannel channel,
    ) async {
      final ended = channel.channel.onConnectionStateChanged.firstWhere(
        (state) => state == ConnectionState.idle,
      );
      await server.present(certificate);
      await ended;
    }

    test(
      'records the first certificate, trusted by the system or not',
      () async {
        final issued = authority.issue();
        server = await FakeServer.start(issued);
        final first = stranger();
        await ask(first);
        expect(first.pinner.observedFingerprint, issued.fingerprint);
        expect(first.pinner.pinnedFingerprint, issued.fingerprint);
        expect(first.pinner.systemTrusts, isTrue);

        final homemade = TestCertificate.selfSigned();
        await server.present(homemade);
        final second = stranger();
        await ask(second);
        expect(second.pinner.observedFingerprint, homemade.fingerprint);
        expect(second.pinner.systemTrusts, isFalse);
      },
    );

    for (final (name, first) in [
      ('one the system trusts', authority.issue),
      ('one the server made', TestCertificate.selfSigned),
    ]) {
      test(
        'is held to its first certificate when it reconnects: $name',
        () async {
          final certificate = first();
          server = await FakeServer.start(certificate);
          final channel = stranger();
          await ask(channel);

          await changeTo(TestCertificate.selfSigned(), channel);
          server.calls.clear();
          await expectLater(ask(channel), _refused);
          expect(server.calls, isEmpty);

          await server.present(certificate);
          await ask(channel);
          expect(channel.pinner.rejected, isFalse);
        },
      );
    }

    test('without a pin, accepts only what the system trusts', () async {
      server = await FakeServer.start(TestCertificate.selfSigned());
      final channel = known();
      await expectLater(ask(channel), _refused);
      expect(server.calls, isEmpty);
      expect(channel.pinner.pinnedFingerprint, isNull);

      final issued = authority.issue();
      await server.present(issued);
      await ask(channel);
      expect(channel.pinner.pinnedFingerprint, issued.fingerprint);
    });

    test('with a pin, accepts that certificate and a renewed one the system '
        'trusts, and no other', () async {
      final issued = authority.issue();
      server = await FakeServer.start(authority.issue());
      final renewed = known(pinned: issued);
      await ask(renewed);
      expect(
        renewed.pinner.pinnedFingerprint,
        issued.fingerprint,
        reason: 'only its identity key can have it replaced',
      );

      await server.present(TestCertificate.selfSigned());
      await expectLater(ask(known(pinned: issued)), _refused);

      final homemade = TestCertificate.selfSigned();
      await server.present(homemade);
      await ask(known(pinned: homemade));
    });

    test(
      'a server that does not answer is no mismatch, even after one',
      () async {
        server = await FakeServer.start(TestCertificate.selfSigned());
        final channel = known();
        await expectLater(ask(channel), _refused);
        await server.stop();
        await expectLater(
          ask(channel),
          throwsA(
            isA<ApiException>().having((e) => e.code, 'code', 'network_error'),
          ),
        );
      },
    );
  });

  group("the voice library's sockets", () {
    Future<HttpServer> serve(TestCertificate certificate) async {
      final server = await HttpServer.bindSecure(
        InternetAddress.loopbackIPv4,
        0,
        SecurityContext()
          ..useCertificateChainBytes(certificate.pem)
          ..usePrivateKeyBytes(certificate.privateKeyPem),
      );
      addTearDown(() async {
        PinRegistry.instance.unpin('localhost', server.port);
        await server.close(force: true);
      });
      server.listen(
        (request) async =>
            (await WebSocketTransformer.upgrade(request)).close(),
        onError: (_) {},
      );
      return server;
    }

    Future<void> connect(HttpServer server) =>
        HttpOverrides.runWithHttpOverrides(() async {
          final client = HttpClient();
          try {
            final socket = await WebSocket.connect(
              'wss://localhost:${server.port}',
              customClient: client,
            );
            await socket.close();
          } finally {
            client.close(force: true);
          }
        }, PinnedHttpOverrides());

    test('without a pin, accept only what the system trusts', () async {
      await connect(await serve(authority.issue()));
      await expectLater(
        connect(await serve(TestCertificate.selfSigned())),
        throwsA(isA<HandshakeException>()),
      );
    });

    test('with a pin, accept that certificate and no other', () async {
      final certificate = TestCertificate.selfSigned();
      final server = await serve(certificate);
      PinRegistry.instance.pin(
        'localhost',
        server.port,
        certificate.fingerprint.toUpperCase(),
      );
      await connect(server);

      PinRegistry.instance.pin(
        'localhost',
        server.port,
        TestCertificate.selfSigned().fingerprint,
      );
      await expectLater(connect(server), throwsA(isA<HandshakeException>()));
    });
  });
}
