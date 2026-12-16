// A vault's times are held to the clock: one far in the future would win
// every merge and could never be beaten.
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:raindrop_client/features/identity/models/vault.dart';

final _now = DateTime.utc(2026, 6, 1, 12);
final _nowMs = _now.millisecondsSinceEpoch;
const _day = 24 * 60 * 60 * 1000;
const _maxExact = 4503599627370495; // 2^52 - 1
final _seed = Uint8List(32)..fillRange(0, 32, 7);

Vault _read(int recoveryTime, int authenticatorTime) {
  final sealed =
      Vault(
            authenticatorId: 'auth',
            authenticatorUpdatedAtMs: authenticatorTime,
          )
          .withRecovery(_seed, recoveryTime)
          .withAuthenticator('auth', authenticatorTime);
  return Vault.tryFromBytes(sealed.toBytes(), now: _now)!;
}

void main() {
  group('times beyond the clock', () {
    for (final time in [_maxExact, _nowMs + 2 * _day, _nowMs + _day + 1000]) {
      test('$time is nobody\'s, for both fields', () {
        final vault = _read(time, time);
        expect(vault.recoveryUpdatedAtMs, 0);
        expect(vault.recoverySeed, isNull);
        expect(vault.recoveryId, isEmpty);
        expect(vault.authenticatorUpdatedAtMs, 0);
      });
    }

    test('an hour ahead is accepted', () {
      final time = _nowMs + 60 * 60 * 1000;
      final vault = _read(time, time);
      expect(vault.recoveryUpdatedAtMs, time);
      expect(vault.recoverySeed, _seed);
      expect(vault.authenticatorUpdatedAtMs, time);
    });

    test('the past is accepted', () {
      final vault = _read(5, 6);
      expect(vault.recoveryUpdatedAtMs, 5);
      expect(vault.authenticatorUpdatedAtMs, 6);
    });

    test('fromJson holds to the clock too', () {
      final json = {
        'v': 1,
        'authenticator': {'id': 'a', 'updatedAt': _maxExact},
        'recovery': {
          'id': recoveryIdOf(_seed),
          'updatedAt': _maxExact,
          'seed': base64.encode(_seed),
        },
      };
      final vault = Vault.fromJson(json, now: _now);
      expect(vault.authenticatorUpdatedAtMs, 0);
      expect(vault.recoveryUpdatedAtMs, 0);
      expect(vault.recoverySeed, isNull);
    });

    test('a later change wins over a rejected time after reload', () {
      final stolen = _read(_maxExact, _maxExact);
      final mine = Vault(
        authenticatorId: 'mine',
        authenticatorUpdatedAtMs: _nowMs,
      ).withRecovery(Uint8List(32)..fillRange(0, 32, 9), _nowMs);
      final merged = stolen.merge(mine);
      expect(merged.recoveryUpdatedAtMs, _nowMs);
      expect(merged.recoverySeed, mine.recoverySeed);
      expect(merged.authenticatorId, 'mine');
      // And the next change after it can be beaten in turn.
      final reloaded = Vault.tryFromBytes(merged.toBytes(), now: _now)!;
      expect(reloaded.recoveryUpdatedAtMs, _nowMs);
    });
  });
}
