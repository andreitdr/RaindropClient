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

VaultServer _server(int at, {bool removed = false, String name = 'Home'}) =>
    VaultServer(
      host: 'one.example',
      port: 5001,
      displayName: name,
      fingerprint: 'AA',
      identityKey: Uint8List(65),
      updatedAtMs: at,
      accountId: 'me',
      removed: removed,
    );

VaultDevice _device(int at, {bool removed = false, String name = 'Phone'}) =>
    VaultDevice(
      installId: 'phone',
      name: name,
      platform: 'ios',
      updatedAtMs: at,
      deviceIds: const {'one.example:5001': 'id'},
      removed: removed,
    );

Vault _both(int at, {bool removed = false, String name = 'n'}) => const Vault()
    .withServer(_server(at, removed: removed, name: name))
    .withDevice(_device(at, removed: removed, name: name));

/// As a device with the clock [at] reads it.
Vault _readAt(Vault vault, DateTime at) =>
    Vault.tryFromBytes(vault.toBytes(), now: at)!;

void main() {
  group('a server and a device timed beyond the clock', () {
    (int, int, bool, bool) of(Vault vault) => (
      vault.servers.values.single.updatedAtMs,
      vault.devices.values.single.updatedAtMs,
      vault.servers.values.single.removed,
      vault.devices.values.single.removed,
    );

    for (final time in [
      9223372036854775807,
      _maxExact,
      _nowMs + _day + 1,
      0,
      -1,
    ]) {
      test('at $time stay as the oldest, not removed, and lose to anything '
          'real', () {
        final poisoned = _readAt(_both(time, removed: true), _now);
        expect(of(poisoned), (0, 0, false, false));
        final real = _both(5, removed: true);
        expect(of(poisoned.merge(real)), (5, 5, true, true));
        expect(of(real.merge(poisoned)), (5, 5, true, true));
        // As this device kept it before its times were held to the clock.
        final stored = Vault.fromJson(
          jsonDecode(jsonEncode(_both(time, removed: true).toJson()))
              as Map<String, dynamic>,
          now: _now,
        );
        expect(of(stored), (0, 0, false, false));
      });
    }

    test('with no number for a time are kept as well', () {
      final json = _both(5, removed: true).toJson();
      for (final list in ['servers', 'devices']) {
        ((json[list] as List).single as Map)['updatedAt'] = 'soon';
      }
      expect(of(Vault.fromJson(json, now: _now)), (0, 0, false, false));
    });

    test(
      'at the very edge are taken, and what is written over them is too',
      () {
        const edge = _day;
        final thiefs = _readAt(_both(_nowMs + edge, removed: true), _now);
        expect(of(thiefs), (_nowMs + edge, _nowMs + edge, true, true));
        // The person's word, written at once.
        final at = timeAfter(_nowMs + edge, now: _now);
        expect(at, _nowMs + edge + 1);
        final persons = _both(at);
        final later = _now.add(const Duration(milliseconds: 1));
        expect(of(_readAt(persons, later)), (at, at, false, false));
        expect(of(thiefs.merge(_readAt(persons, later))).$1, at);
        // A clock an hour behind lets in neither, and an hour later both.
        final behind = _now.subtract(const Duration(hours: 1));
        expect(of(_readAt(thiefs, behind)).$1, 0);
        expect(of(_readAt(persons, behind)).$1, 0);
        expect(of(_readAt(thiefs, _now).merge(_readAt(persons, later))).$1, at);
      },
    );

    test('settle on two devices whose clocks differ', () {
      // Timed so that only the one with the clock ahead lets it through.
      final ahead = _now.add(const Duration(hours: 2));
      final odd = _both(_nowMs + _day + 3600000, removed: true);
      var a = _both(5, name: 'a'), b = _both(5, name: 'b');
      a = a.merge(_readAt(odd, _now));
      b = b.merge(_readAt(odd, ahead));
      void meet(Duration after) {
        a = a.merge(_readAt(b, _now.add(after)));
        b = b.merge(_readAt(a, ahead.add(after)));
      }

      meet(Duration.zero);
      final (first, second) = (a, b);
      meet(Duration.zero);
      expect(a.sameAs(first), isTrue, reason: 'nothing goes back and forth');
      expect(b.sameAs(second), isTrue);
      expect(of(a), (5, 5, false, false));
      meet(const Duration(hours: 1));
      expect(a.sameAs(b), isTrue);
      expect(of(a).$3, isTrue);
    });
  });

  test('two entries of one time settle the same on both devices', () {
    for (final removed in [false, true]) {
      for (final time in [0, 7]) {
        final a = _both(time, removed: removed, name: 'a');
        final b = _both(time, removed: removed, name: 'b');
        expect(a.merge(b).sameAs(b.merge(a)), isTrue);
        expect(a.merge(b).merge(a).sameAs(a.merge(b)), isTrue);
      }
    }
    final removed = _both(7, removed: true), kept = _both(7, name: 'longer');
    for (final merged in [removed.merge(kept), kept.merge(removed)]) {
      expect(merged.activeServers, isEmpty);
      expect(merged.activeDevices, isEmpty);
    }
    // What an older build leaves out is not lost for it.
    final full = _both(7);
    final json = full.toJson();
    ((json['servers'] as List).single as Map).remove('accountId');
    ((json['devices'] as List).single as Map).remove('deviceIds');
    final less = Vault.fromJson(json, now: _now);
    for (final merged in [full.merge(less), less.merge(full)]) {
      expect(merged.sameAs(full), isTrue);
    }
  });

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
