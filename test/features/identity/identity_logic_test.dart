import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:raindrop_client/core/crypto/totp.dart';
import 'package:raindrop_client/core/storage/identity_store.dart';
import 'package:raindrop_client/features/identity/controllers/pairing.dart';
import 'package:raindrop_client/features/identity/models/vault.dart';

Uint8List _fill(int length, int value) =>
    Uint8List(length)..fillRange(0, length, value);

VaultServer _server(String host, {int at = 1, String name = 'Home'}) =>
    VaultServer(
      host: host,
      port: 5001,
      displayName: name,
      fingerprint: 'AA:BB',
      identityKey: _fill(65, 4),
      updatedAtMs: at,
    );

VaultDevice _device(String id, {int at = 1, String name = 'Phone'}) =>
    VaultDevice(installId: id, name: name, platform: 'ios', updatedAtMs: at);

void main() {
  group('authenticator codes', () {
    final secret = Uint8List.fromList(utf8.encode('12345678901234567890'));
    DateTime at(int seconds) =>
        DateTime.fromMillisecondsSinceEpoch(seconds * 1000, isUtc: true);

    test('match RFC 6238, which is what the server checks against', () {
      // The RFC lists eight digits; an authenticator shows the last six.
      expect(Totp.code(secret, at: at(59)), '287082');
      expect(Totp.code(secret, at: at(1111111109)), '081804');
      expect(Totp.code(secret, at: at(1234567890)), '005924');
    });

    test('a key is base32, as authenticator apps take it', () {
      expect(Totp.base32(secret), 'GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ');
      final uri = Totp.provisioningUri(secret);
      expect(uri.scheme, 'otpauth');
      expect(uri.queryParameters['secret'], Totp.base32(secret));
    });

    test('backup codes are ten, distinct, and long enough for the server', () {
      final codes = Totp.newBackupCodes();
      expect(codes.toSet().length, 10);
      for (final code in codes) {
        expect(code.replaceAll('-', '').length, inInclusiveRange(8, 32));
      }
    });
  });

  group('pairing code', () {
    test('survives being typed back by hand', () {
      final code = PairingCode(
        pairingId: 'ABCDEFGH23',
        commitment: Uint8List.fromList(List.generate(16, (i) => i * 7)),
        codeSecret: Uint8List.fromList(List.generate(16, (i) => 200 - i)),
      );
      final typed =
          ' ${code.toString().toLowerCase().replaceAll('-', ' - ')}\n';
      final parsed = PairingCode.tryParse(typed.replaceAll(' - ', '-'))!;
      expect(parsed.pairingId, code.pairingId);
      expect(parsed.commitment, code.commitment);
      expect(parsed.codeSecret, code.codeSecret);
    });

    test('anything else is not one', () {
      final a = 'A' * 26;
      expect(PairingCode.tryParse('RDL2-ABC-$a-$a'), isNull);
      expect(PairingCode.tryParse('RDP2-ABC-AAAA-$a'), isNull);
      expect(PairingCode.tryParse('RDP2-ABC-$a-AAAA'), isNull);
      // A code without a code secret, as the first version was, is refused.
      expect(PairingCode.tryParse('RDP2-ABC-$a'), isNull);
      expect(PairingCode.tryParse('RDP1-ABC-$a'), isNull);
      expect(PairingCode.tryParse('hello'), isNull);
    });
  });

  group('vault', () {
    test(
      'carries an account kept by a claim code, and reads an older vault',
      () {
        const reclaimed = '0f8fad5b-d9cb-469f-a165-70867728950e';
        final server = _server('a.example');
        final withId = VaultServer(
          host: server.host,
          port: server.port,
          displayName: server.displayName,
          fingerprint: server.fingerprint,
          identityKey: server.identityKey,
          updatedAtMs: server.updatedAtMs,
          accountId: reclaimed,
        );
        final read = Vault.tryFromBytes(
          const Vault().withServer(withId).toBytes(),
        )!;
        expect(read.servers['a.example:5001']!.accountId, reclaimed);

        final json = server.toJson();
        expect(json.containsKey('accountId'), isFalse);
        expect(VaultServer.fromJson(json).accountId, isNull);
      },
    );

    test('merging keeps what either side added, and the newer of each', () {
      final phone = const Vault()
          .withServer(_server('a.example'))
          .withServer(_server('b.example', at: 5, name: 'Renamed'))
          .withDevice(_device('phone'));
      final laptop = const Vault()
          .withServer(_server('b.example', at: 2, name: 'Old name'))
          .withServer(_server('c.example'))
          .withDevice(_device('laptop', name: 'Laptop'));

      final merged = phone.merge(laptop);
      expect(merged.servers.keys, {
        'a.example:5001',
        'b.example:5001',
        'c.example:5001',
      });
      expect(merged.servers['b.example:5001']!.displayName, 'Renamed');
      expect(merged.devices.keys, {'phone', 'laptop'});
      // Whichever way round, the same vault.
      expect(laptop.merge(phone).sameAs(merged), isTrue);
    });

    test('round-trips through the bytes that are sealed', () {
      final vault = const Vault()
          .withServer(_server('a.example'))
          .withDevice(_device('phone'))
          .withAuthenticator('0123456789abcdef', 9);
      final read = Vault.tryFromBytes(vault.toBytes())!;
      expect(read.sameAs(vault), isTrue);
      expect(read.authenticatorId, '0123456789abcdef');
      expect(Vault.tryFromBytes(Uint8List.fromList([1, 2, 3])), isNull);
    });

    test('the newer word on the authenticator wins, removal included', () {
      final enabled = const Vault().withAuthenticator('aaaa', 5);
      final removedLater = const Vault().withAuthenticator('', 9);
      expect(enabled.merge(removedLater).authenticatorId, '');
      expect(removedLater.merge(enabled).authenticatorId, '');
    });

    test('the recovery seed travels sealed, and never in the plain copy', () {
      final seed = _fill(32, 7);
      final vault = const Vault().withRecovery(seed, 5);
      final read = Vault.tryFromBytes(vault.toBytes())!;
      expect(read.recoverySeed, seed);
      expect(read.recoveryId, recoveryIdOf(seed));
      expect(read.recoveryUpdatedAtMs, 5);

      expect(jsonEncode(vault.toJson()), isNot(contains(base64.encode(seed))));
      // A copy that is behind on the words is not the same.
      expect(const Vault().sameAs(vault), isFalse);
      expect(const Vault().withRecovery(seed, 6).sameAs(vault), isFalse);
    });

    test('the newer recovery words win, whichever way round', () {
      final old = const Vault().withRecovery(_fill(32, 1), 5);
      final newer = const Vault().withRecovery(_fill(32, 2), 9);
      for (final merged in [old.merge(newer), newer.merge(old)]) {
        expect(merged.recoverySeed, _fill(32, 2));
        expect(merged.recoveryId, recoveryIdOf(_fill(32, 2)));
      }
      // One that says nothing of them, from an older build, changes nothing.
      expect(old.merge(const Vault()).recoverySeed, _fill(32, 1));
    });

    test('a sealed vault naming a seed it does not bring says nothing', () {
      Vault read(Map<String, Object?> recovery) => Vault.tryFromBytes(
        Uint8List.fromList(
          utf8.encode(jsonEncode({'v': 1, 'recovery': recovery})),
        ),
      )!;
      final id = recoveryIdOf(_fill(32, 1));
      for (final recovery in [
        {'id': id, 'updatedAt': 5},
        {'id': id, 'updatedAt': 5, 'seed': base64.encode(_fill(32, 2))},
      ]) {
        expect(read(recovery).recoveryUpdatedAtMs, 0);
        expect(read(recovery).recoverySeed, isNull);
      }
      // Nor is a time no later change could beat taken for one.
      final never = read({
        'id': id,
        'updatedAt': 9007199254740991,
        'seed': base64.encode(_fill(32, 1)),
      });
      expect(never.recoveryUpdatedAtMs, 0);
    });

    test('an authenticator is named by a fingerprint, never its secret', () {
      final id = authenticatorIdOf(_fill(20, 7));
      expect(id.length, 16);
      expect(id, isNot(authenticatorIdOf(_fill(20, 8))));
      expect(authenticatorIdOf(null), '');
    });
  });

  test('a pairing payload carries the identity and the vault', () {
    final payload = PairingPayload(
      identity: ClientIdentity(
        root: _fill(32, 1),
        recoverySeed: _fill(32, 2),
        authenticatorSecret: _fill(20, 3),
      ),
      vault: const Vault().withServer(_server('a.example')),
    );
    final read = PairingPayload.tryFromBytes(payload.toBytes())!;
    expect(read.identity.root, payload.identity.root);
    expect(read.identity.recoverySeed, payload.identity.recoverySeed);
    expect(read.identity.authenticatorSecret, _fill(20, 3));
    expect(read.vault.servers.keys, {'a.example:5001'});
    expect(PairingPayload.tryFromBytes(Uint8List(4)), isNull);
  });
}
