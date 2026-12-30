// Reporting an end-to-end encrypted message against a real RaindropServer:
// the sender's device attests the message inside the encrypted payload, and
// the server verifies a report's text against that attestation — so what the
// Dart client signs and what C# recomputes must match byte for byte. Same
// setup as e2ee_devices_test.dart.
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:raindrop_client/core/crypto/message_payload.dart';
import 'package:raindrop_client/core/crypto/mls_crypto_engine.dart';
import 'package:raindrop_client/core/network/raindrop_channel.dart';
import 'package:raindrop_client/core/network/api_exception.dart';
import 'package:raindrop_client/core/network/channels_api.dart';
import 'package:raindrop_client/core/network/e2ee_api.dart';
import 'package:raindrop_client/core/network/text_messages_api.dart';
import 'package:raindrop_client/core/network/users_api.dart';
import 'package:raindrop_client/features/security/controllers/channel_groups.dart';
import 'package:uuid/uuid.dart';

import 'support/sign_up.dart';

const _uuid = Uuid();

Matcher _apiError(String code) =>
    throwsA(isA<ApiException>().having((e) => e.code, 'code', code));

void main() {
  late Directory dir;
  late UsersApi users;
  late ChannelsApi channels;
  late TextMessagesApi messages;
  late E2eeApi api;

  setUpAll(() async {
    if (integrationSkip != null) return;
    await loadCrypto();
    final parts = testServer!.split(':');
    final client = RaindropChannel.firstContact(
      host: parts[0],
      port: int.parse(parts[1]),
    );
    users = UsersApi(client);
    channels = ChannelsApi(client);
    messages = TextMessagesApi(client);
    api = E2eeApi(client);
  });
  setUp(() => dir = Directory.systemTemp.createTempSync('raindrop_reports'));
  tearDown(() => dir.deleteSync(recursive: true));

  Future<(ChannelGroups, String)> member(String name) async {
    final engine = await MlsCryptoEngine.open(
      path: '${dir.path}/$name.db',
      key: Uint8List(32)..fillRange(0, 32, name.length + 7),
    );
    final account = await signUp(users, engine, username: freshName(name));
    final keys = (await engine.device())!;
    final groups = ChannelGroups(
      engine: engine,
      api: api,
      token: account.token,
      self: DeviceRef(userId: keys.userId, deviceId: keys.deviceId),
    );
    await groups.topUpKeyPackages();
    return (groups, account.token);
  }

  test(
    'a report proves its text with the author\'s attestation',
    () async {
      final (alice, aliceToken) = await member('alice');
      final (bob, bobToken) = await member('bob');
      final channelId = (await channels.create(
        aliceToken,
        name: 'reports${DateTime.now().microsecondsSinceEpoch}',
      )).channelId;

      // Alice sends an attested message — non-ASCII on purpose, so both sides
      // must agree on UTF-8.
      const text = 'you are all fired — ünïcödé ✓';
      final unsigned = MessagePayload.text(text, clientMessageId: _uuid.v4());
      final payload = unsigned.withAttestation(
        await alice.engine.signMessageAttestation(
          unsigned.attestationBytes(channelId),
        ),
      );
      final ciphertext = await alice.encrypt(channelId, payload.encode());
      final stored = await messages.sendEncrypted(
        aliceToken,
        channelId: channelId,
        message: ciphertext,
      );

      // Bob decrypts it; the attestation travelled inside the encryption.
      await bob.onConnected();
      Future<OpenedMessage> read(ChannelMessage m) => bob.decryptOrHeld(
        channelId: channelId,
        messageId: m.messageId,
        sentAt: m.sentAtUtc,
        ciphertext: m.ciphertext!,
        epoch: m.epoch!,
        authorId: m.authorId,
        senderDeviceId: m.senderDeviceId,
      );
      final opened = await read(stored);
      expect(opened.senderCertificate, isNotNull);
      final decrypted = MessagePayload.tryDecode(opened.payload!)!;
      expect(decrypted.body, text);
      expect(decrypted.attestation, isNotNull);

      Future<void> report({String? body}) => messages.report(
        bobToken,
        messageId: stored.messageId,
        body: body ?? decrypted.body,
        clientMessageId: decrypted.clientMessageId,
        clientSentAt: decrypted.sentAt,
        type: decrypted.type,
        attestation: decrypted.attestation!,
        senderCertificate: opened.senderCertificate,
        reason: 'threatening',
      );

      // What a report could not prove, Bob is not shown.
      for (final (attested, why) in [
        (unsigned, 'not signed'),
        (unsigned.withAttestation(Uint8List(64)), 'not really signed'),
      ]) {
        final hidden = await read(
          await messages.sendEncrypted(
            aliceToken,
            channelId: channelId,
            message: await alice.encrypt(channelId, attested.encode()),
          ),
        );
        expect(hidden.payload, isNull, reason: why);
        expect(hidden.unproven, isTrue, reason: why);
      }

      // Putting words in Alice's mouth fails; the real text goes through.
      await expectLater(
        report(body: 'you are all promoted — ünïcödé ✓'),
        _apiError('invalid_attestation'),
      );
      await report();

      // Alice was the first to sign up, so she owns the server and sees the
      // report; Bob is no administrator and does not.
      final listed = (await messages.reports(
        aliceToken,
        channelId: channelId,
      )).reports;
      expect(listed.single.body, text);
      expect(listed.single.reason, 'threatening');
      expect(listed.single.status, ReportStatus.open);
      expect(listed.single.channelId, channelId);
      await expectLater(
        messages.reports(bobToken, channelId: channelId),
        _apiError('missing_permission'),
      );

      // Server-wide, filtered to open ones: the same report.
      final open = await messages.reports(
        aliceToken,
        statuses: {ReportStatus.open},
      );
      expect(open.reports.single.reportId, listed.single.reportId);
      expect(open.nextCursor, isNull);
      await expectLater(
        messages.reports(bobToken),
        _apiError('missing_permission'),
      );

      // Resolving it moves it to the closed list, with who and why.
      final resolved = await messages.resolveReport(
        aliceToken,
        reportId: listed.single.reportId,
        status: ReportStatus.resolved,
        note: 'spoke to them',
      );
      expect(resolved.status, ReportStatus.resolved);
      expect(resolved.resolutionNote, 'spoke to them');
      expect(resolved.resolvedAtUtc, isNotNull);
      expect(
        (await messages.reports(
          aliceToken,
          statuses: {ReportStatus.open},
        )).reports,
        isEmpty,
      );
      expect(
        (await messages.reports(
          aliceToken,
          statuses: {ReportStatus.resolved, ReportStatus.dismissed},
        )).reports.single.reportId,
        listed.single.reportId,
      );
    },
    skip: integrationSkip,
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
