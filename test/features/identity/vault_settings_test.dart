// What the vault carries between the person's devices besides servers: their
// settings, and which servers they removed from all of them.
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:raindrop_client/features/identity/models/vault.dart';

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

Vault _with(Map<String, VaultSetting> settings) => settings.entries.fold(
  const Vault(),
  (vault, entry) => vault.withSetting(entry.key, entry.value),
);

void main() {
  test('the newer of two settings stands, whichever side it is on', () {
    final a = _with({
      'chat.typing': const VaultSetting(false, 5),
      'layout': const VaultSetting({'panes': []}, 1),
    });
    final b = _with({
      'chat.typing': const VaultSetting(true, 4),
      'layout': const VaultSetting(null, 9),
      'of a newer build': const VaultSetting([1, 2], 3),
    });
    for (final merged in [a.merge(b), b.merge(a)]) {
      expect(merged.settings['chat.typing']!.value, false);
      expect(merged.settings['layout']!.value, isNull);
      expect(merged.settings['of a newer build']!.value, [1, 2]);
    }
    expect(a.merge(b).sameAs(b.merge(a)), isTrue);
  });

  test('two changes at one time settle the same on both devices', () {
    final a = _with({'theme.active': const VaultSetting('dark', 5)});
    final b = _with({'theme.active': const VaultSetting('light', 5)});
    expect(a.merge(b).toBytes(), b.merge(a).toBytes());
  });

  test('a setting from before they were carried gives way to any change', () {
    final before = _with({
      'theme.active': const VaultSetting('dark', VaultSetting.unknownTime),
    });
    final changed = _with({'theme.active': const VaultSetting('light', 2)});
    expect(before.merge(changed).settings['theme.active']!.value, 'light');
  });

  test('settings come back from the bytes, whatever order they were in', () {
    final one = _with({
      'member.s/u': const VaultSetting({'muted': true, 'volume': 0.5}, 7),
    });
    final other = _with({
      'member.s/u': const VaultSetting({'volume': 0.5, 'muted': true}, 7),
    });
    expect(one.toBytes(), other.toBytes());
    final back = Vault.tryFromBytes(one.toBytes())!;
    expect(back.settings['member.s/u']!.value, {'muted': true, 'volume': 0.5});
    expect(back.sameAs(one), isTrue);
  });

  test('a time ahead of the clock is nobody\'s', () {
    final now = DateTime(2026, 12, 19);
    final far = now.add(const Duration(days: 30)).millisecondsSinceEpoch;
    final vault = _with({'chat.typing': VaultSetting(false, far)});
    expect(Vault.tryFromBytes(vault.toBytes(), now: now)!.settings, isEmpty);
  });

  test('too many settings leave out the oldest, the same everywhere', () {
    final large = 'x' * 1000;
    Vault some(int from, int to) => _with({
      for (var i = from; i < to; i++)
        'member.s/$i': VaultSetting(large, 100 + i),
    });
    final a = some(0, 50), b = some(40, 100);
    final merged = a.merge(b);
    expect(merged.sameAs(b.merge(a)), isTrue);
    expect(merged.settings.length, inInclusiveRange(55, 64));
    expect(merged.settings, contains('member.s/99'));
    expect(merged.settings, isNot(contains('member.s/0')));
    expect(
      utf8.encode(jsonEncode(merged.toJson()['settings'])).length,
      lessThan(Vault.maxSettingsBytes + 4096),
    );
    expect(merged.merge(a).sameAs(merged), isTrue, reason: 'it stays so');
  });

  test('a removed server is remembered, and adding it again is newer', () {
    final here = const Vault().withServer(_server(5));
    final there = const Vault().withServer(_server(6, removed: true));
    final merged = here.merge(there);
    expect(merged.activeServers, isEmpty);
    expect(merged.servers, hasLength(1));
    expect(Vault.tryFromBytes(merged.toBytes())!.activeServers, isEmpty);

    final again = const Vault().withServer(_server(7));
    expect(merged.merge(again).activeServers, hasLength(1));
    expect(again.merge(merged).activeServers, hasLength(1));
  });

  test('an older build passing a removal on does not undo it', () {
    final removed = const Vault().withServer(_server(6, removed: true));
    // It keeps the time and drops what it does not know.
    final through = const Vault().withServer(_server(6));
    expect(removed.merge(through).activeServers, isEmpty);
    expect(through.merge(removed).activeServers, isEmpty);
  });

  test('a vault of an older build reads as it did', () {
    final json = {
      'v': 1,
      'servers': [_server(5).toJson()],
      'devices': <Object>[],
    };
    final vault = Vault.tryFromBytes(utf8.encode(jsonEncode(json)))!;
    expect(vault.settings, isEmpty);
    expect(vault.activeServers, hasLength(1));
    // And what one without settings writes has not changed.
    expect(vault.toJson().containsKey('settings'), isFalse);
    expect(_server(5).toJson().containsKey('removed'), isFalse);
  });
}
