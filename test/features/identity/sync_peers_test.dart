// Who a device syncs with: holding the root is not enough, a ticket works
// once, and a device that was taken off the account never comes back.
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raindrop_client/core/crypto/device_channel.dart';
import 'package:raindrop_client/core/storage/identity_store.dart';
import 'package:raindrop_client/features/identity/controllers/pairing.dart';
import 'package:raindrop_client/features/identity/models/sync_peers.dart';
import 'package:raindrop_client/features/identity/models/vault.dart';

Uint8List _bytes(int n, [int length = 32]) =>
    Uint8List(length)..fillRange(0, length, n);

SyncPeer _peer(
  String id,
  int key, {
  List<int> via = const [],
  List<int> was = const [],
  int at = 1,
}) => SyncPeer(
  installId: id,
  publicKey: _bytes(key),
  deviceName: 'the $id',
  approvedAtMs: at,
  introducedBy: [for (final n in via) _bytes(n)],
  earlierKeys: [for (final n in was) _bytes(n)],
);

/// What [on] makes of all that the device with the list [of] and the key
/// [from] tells it.
SyncPeers _hears(SyncPeers on, SyncPeers of, {required int from}) => on.learn(
  of.told,
  [for (final key in of.removedKeys) base64.decode(key)],
  removedDevices: of.removedDevices,
  from: _bytes(from),
  ownInstallId: 'me',
);

void main() {
  final now = DateTime(2026, 12, 19);
  final fresh = SyncPeers(
    rootId: 'root',
    key: SyncKey(secret: _bytes(100), publicKey: _bytes(101)),
  );

  test('approves by key and remembers it', () {
    final peers = fresh.approve(_peer('laptop', 1));
    expect(peers.isApproved(_bytes(1)), isTrue);
    expect(peers.isApproved(_bytes(2)), isFalse);
    expect(peers.peerWithKey(_bytes(1))!.deviceName, 'the laptop');
    // Not itself, nor something that is no key.
    expect(fresh.approve(_peer('me', 101)).peers, isEmpty);
    final odd = SyncPeer(
      installId: 'odd',
      publicKey: _bytes(1, 5),
      deviceName: '',
      approvedAtMs: 1,
    );
    expect(fresh.approve(odd).peers, isEmpty);
  });

  test('a removed device is never approved again, by anybody', () {
    final removed = fresh.approve(_peer('lost', 1)).remove(['lost', 'unknown']);
    expect(removed.isApproved(_bytes(1)), isFalse);
    expect(removed.approve(_peer('lost', 1)).peers, isEmpty);
    expect(
      removed
          .approve(_peer('laptop', 3))
          .learn(
            [_peer('lost', 1)],
            const [],
            from: _bytes(3),
            ownInstallId: 'me',
          )
          .peers
          .keys,
      ['laptop'],
    );
    // Paired again it has a new key, and is welcome.
    expect(removed.approve(_peer('lost', 2)).isApproved(_bytes(2)), isTrue);
  });

  test('a device paired again is known by its new key everywhere', () {
    final others = fresh
        .approve(_peer('tablet', 1))
        .approve(_peer('x', 5))
        .approve(_peer('phone', 7));
    // The phone pairs the tablet again, and tells the others.
    final phone = fresh.approve(_peer('tablet', 1)).approve(_peer('tablet', 2));
    expect(phone.isRemoved(_bytes(1)), isTrue);
    final told = _hears(others, phone, from: 7);
    expect(told.isApproved(_bytes(2)), isTrue);
    expect(told.isApproved(_bytes(1)), isFalse);
    expect(told.isApproved(_bytes(5)), isTrue);
    expect(told.isRemoved(_bytes(1)), isTrue);
    expect(told.approve(_peer('tablet', 1)).isApproved(_bytes(1)), isFalse);
  });

  test('learns from an approved device who else is, and who no longer', () {
    final peers = fresh.approve(_peer('laptop', 1)).approve(_peer('old', 2));
    final learned = peers.learn(
      [_peer('tablet', 3), _peer('laptop', 9), _peer('me', 4)],
      [_bytes(2)],
      from: _bytes(1),
      ownInstallId: 'me',
    );
    expect(learned.peers.keys, unorderedEquals(['laptop', 'tablet']));
    expect(
      learned.isApproved(_bytes(1)),
      isTrue,
      reason: 'the key the person approved stays',
    );
    expect(learned.isApproved(_bytes(9)), isFalse);
    expect(learned.isRemoved(_bytes(2)), isTrue);
  });

  group('a device goes with the one that introduced it', () {
    /// What [list] makes of [theirs], said by the device with the key [from].
    SyncPeers says(
      SyncPeers list,
      int from,
      List<SyncPeer> theirs, {
      List<int> removed = const [],
    }) => list.learn(
      theirs,
      [for (final key in removed) _bytes(key)],
      from: _bytes(from),
      ownInstallId: 'me',
    );

    List<int> via(SyncPeers list, String id) => [
      for (final key in list.peers[id]!.introducedBy) key.first,
    ];

    final lost = _peer('lost', 1);
    final friend = _peer('friend', 2);

    test('as told, with the key the connection proved in front', () {
      final both = fresh.approve(lost).approve(friend);
      expect(via(both, 'lost'), isEmpty);
      final list = says(both, 1, [
        _peer('a', 10),
        _peer('b', 11, via: [12, 13]),
        _peer('c', 14, via: [2]),
      ]);
      expect(via(list, 'a'), [1]);
      expect(via(list, 'b'), [1, 12, 13]);
      expect(via(list, 'c'), [1, 2], reason: 'it cannot blame another alone');
    });

    test('also through others, and their keys are never let in again', () {
      var list = fresh.approve(lost).approve(friend);
      list = says(list, 1, [_peer('planted', 10)]);
      // That one names another, and leaves out where it came from itself.
      list = says(list, 10, [_peer('deeper', 11)]);
      list = says(list, 11, [_peer('deepest', 12)]);
      expect(list.peers, hasLength(5));
      expect(introducedThrough(list.peers, 'lost').map((p) => p.installId), [
        'planted',
        'deeper',
        'deepest',
      ]);
      expect(introducedThrough(list.peers, 'friend'), isEmpty);
      expect(introducedThrough(list.peers, 'nobody'), isEmpty);

      final after = list.remove(['lost']);
      expect(after.peers.keys, ['friend']);
      for (final key in [1, 10, 11, 12]) {
        expect(after.isRemoved(_bytes(key)), isTrue);
        final again = says(after, 2, [_peer('again', key)]);
        expect(again.peers.keys, ['friend']);
      }
    });

    test('when it was planted on another device', () {
      final others = says(fresh.approve(lost), 1, [_peer('planted', 10)]);
      var here = fresh.approve(friend);
      here = _hears(here, others, from: 2);
      expect(via(here, 'planted'), [2, 1]);
      expect(here.remove(['lost']).peers.keys, ['friend']);

      // Told only afterwards, by a friend that has not heard of the removal.
      final late = fresh.approve(friend).approve(lost).remove(['lost']);
      final told = _hears(late, others, from: 2);
      expect(told.peers.keys, ['friend']);
      // Not taken, but not banned either: the person may approve it there yet.
      expect(told.isRemoved(_bytes(10)), isFalse);
      final approved = others.approve(_peer('planted', 10));
      expect(via(_hears(told, approved, from: 2), 'planted'), [2]);
    });

    test('on a device that learned it from this one', () {
      final here = says(fresh.approve(lost), 1, [_peer('planted', 10)]);
      final third = _hears(fresh.approve(_peer('here', 5)), here, from: 5);
      expect(third.peers.keys, ['here', 'lost', 'planted']);
      expect(_hears(third, here.remove(['lost']), from: 5).peers.keys, [
        'here',
      ]);
      // Hearing of the lost one alone is enough.
      final after = says(third, 5, const [], removed: [1]);
      expect(after.peers.keys, ['here']);
      expect(after.isRemoved(_bytes(10)), isTrue);
    });

    test('also when the device in between is not known here', () {
      // There, it was planted by one the lost device had planted.
      var there = says(fresh.approve(lost), 1, [_peer('between', 10)]);
      there = says(there, 10, [_peer('planted', 11)]);
      expect(via(there, 'planted'), [10]);
      // Here, the one in between has the id of another device.
      final here = _hears(
        fresh.approve(friend).approve(lost).approve(_peer('between', 20)),
        there,
        from: 2,
      );
      expect(here.isApproved(_bytes(11)), isTrue);
      final after = here.remove(['lost']);
      expect(after.peers.keys, ['friend', 'between']);
    });

    test('nothing is taken from a device that is not approved', () {
      final list = fresh.approve(friend);
      expect(says(list, 9, [_peer('a', 10)], removed: [2]), same(list));
      final gone = list.approve(lost).remove(['lost']);
      expect(says(gone, 1, [_peer('a', 10)], removed: [2]), same(gone));
    });

    test('but not one the person approved here, whoever else named it', () {
      final real = _peer('real', 10);
      final before = says(fresh.approve(lost), 1, [real]).approve(real);
      final after = says(fresh.approve(lost).approve(real), 1, [real]);
      for (final list in [before, after]) {
        expect(via(list, 'real'), isEmpty);
        expect(list.remove(['lost']).peers.keys, ['real']);
      }
      // Nor when the lost one gave it another id: that would ban its key.
      final alias = says(fresh.approve(lost), 1, [_peer('alias', 10)]);
      expect(alias.approve(real).peers.keys, ['lost', 'real']);
      final late = says(fresh.approve(real).approve(lost), 1, [
        _peer('alias', 10),
      ]);
      expect(late.peers.keys, ['real', 'lost']);
      for (final list in [alias.approve(real), late]) {
        expect(list.remove(['lost']).isApproved(_bytes(10)), isTrue);
      }
    });

    test('nor one the person approved on a device that stays', () {
      // Told by the lost one first, and by the friend as its own approval.
      final real = _peer('real', 10);
      final long = says(fresh.approve(lost).approve(friend), 1, [
        _peer('real', 10, via: [2]),
      ]);
      expect(via(says(long, 2, [real]), 'real'), [2]);
      // At the latest together with the removal.
      final named = says(fresh.approve(lost).approve(friend), 1, [real]);
      expect(via(says(named, 2, [real]), 'real'), [1]);
      final after = says(named, 2, [real], removed: [1]);
      expect(after.peers.keys, ['friend', 'real']);
      expect(via(after, 'real'), [2]);
    });

    test('two that name each other do not get rid of who named them', () {
      var list = says(fresh.approve(friend), 2, [
        _peer('lost', 1),
        _peer('a', 10, via: [1]),
        _peer('b', 11, via: [1]),
      ]);
      list = says(list, 10, [_peer('b', 11), _peer('a', 10)]);
      list = says(list, 11, [_peer('a', 10), _peer('b', 11)]);
      expect(via(list, 'a'), [2, 1]);
      expect(via(list, 'b'), [2, 1]);
      expect(list.remove(['lost']).peers.keys, ['friend']);
    });

    group('paired again, it keeps what it introduced', () {
      /// The tablet introduced the laptop here.
      final tablet = says(fresh.approve(_peer('tablet', 3)), 3, [
        _peer('laptop', 10),
      ]);

      test('on the device that paired it', () {
        final again = tablet.approve(_peer('tablet', 4));
        expect(again.peers.keys, unorderedEquals(['laptop', 'tablet']));
        expect(again.isRemoved(_bytes(3)), isTrue);
        expect(again.isApproved(_bytes(4)), isTrue);
        // And again, until it is lost.
        final twice = again.approve(_peer('tablet', 5));
        expect(twice.isApproved(_bytes(10)), isTrue);
        final gone = twice.remove(['tablet']);
        expect(gone.peers, isEmpty);
        for (final key in [3, 4, 5, 10]) {
          expect(gone.isRemoved(_bytes(key)), isTrue);
        }
      });

      test('on a device that hears of it', () {
        final there = tablet.approve(_peer('tablet', 4));
        final here = _hears(tablet.approve(friend), there, from: 2);
        expect(here.isApproved(_bytes(4)), isTrue);
        expect(here.isApproved(_bytes(10)), isTrue);
        expect(here.isRemoved(_bytes(3)), isTrue);
        expect(here.remove(['tablet']).peers.keys, ['friend']);
      });

      test('on the device it introduced, which knows the others by it', () {
        // The laptop was paired by the tablet, and knows the phone from it.
        final laptop = says(fresh.approve(_peer('tablet', 3)), 3, [
          _peer('phone', 6),
        ]);
        final phone = fresh
            .approve(_peer('tablet', 3))
            .approve(_peer('tablet', 4));
        final told = _hears(laptop, phone, from: 6);
        expect(told.isApproved(_bytes(6)), isTrue);
        expect(told.isApproved(_bytes(4)), isTrue);
        expect(told.isApproved(_bytes(3)), isFalse);
      });

      test('but not when it was removed in between', () {
        // Lost, found and paired again. What it had planted here while it was
        // gone is something the others never heard of.
        final there = fresh
            .approve(_peer('tablet', 3))
            .remove(['tablet'])
            .approve(_peer('tablet', 4));
        final here = _hears(tablet.approve(friend), there, from: 2);
        expect(here.isApproved(_bytes(4)), isTrue);
        expect(here.isApproved(_bytes(10)), isFalse);
        expect(here.isRemoved(_bytes(10)), isTrue);
      });

      test('and one it planted cannot save itself by saying so', () {
        final planted = says(fresh.approve(lost).approve(friend), 1, [
          _peer('planted', 10),
        ]);
        // It says that the lost device has another key now, which it names.
        final claimed = says(planted, 10, [
          _peer('lost', 11, was: [1]),
        ]);
        expect(claimed.isApproved(_bytes(11)), isTrue);
        // Whether the person removes it here or on another device.
        for (final list in [planted, claimed]) {
          expect(list.remove(['lost']).peers.keys, ['friend']);
          final heard = says(list, 2, const [], removed: [1]);
          expect(heard.peers.keys, ['friend']);
        }
        // And it cannot say so of itself at all.
        final own = says(planted, 1, [
          _peer('lost', 11, was: [1]),
        ]);
        expect(own.isApproved(_bytes(11)), isFalse);
      });

      test('nor lose the device that had planted the key before', () {
        // Planted as the tablet, before the person ever paired the tablet.
        var list = says(fresh.approve(lost), 1, [_peer('tablet', 10)]);
        list = says(list, 10, [_peer('planted', 11)]);
        list = list.approve(_peer('tablet', 4));
        expect(via(list, 'planted'), [10, 1]);
        expect(
          introducedThrough(list.peers, 'lost').single.publicKey.first,
          11,
        );
        expect(list.remove(['lost']).peers.keys, ['tablet']);
        // The same where it is only heard of.
        var there = says(fresh.approve(lost).approve(friend), 1, [
          _peer('tablet', 10),
        ]);
        there = says(there, 10, [_peer('planted', 11)]);
        there = says(there, 2, [
          _peer('tablet', 4, was: [10]),
        ]);
        expect(
          there.remove(['lost']).peers.keys,
          unorderedEquals(['friend', 'tablet']),
        );
      });

      test('nor lean on a device that is approved anyway', () {
        final list = says(
          fresh.approve(lost).approve(friend).approve(_peer('real', 5)),
          1,
          [_peer('planted', 10)],
        );
        // As if the approved one were what the lost one became.
        final claimed = says(list, 2, [
          _peer('lost', 5, was: [1]),
        ]);
        expect(claimed.peers['lost']!.publicKey, _bytes(1));
        expect(
          claimed.remove(['lost']).peers.keys,
          unorderedEquals(['friend', 'real']),
        );
        // Nor may it call the key of an approved one an earlier one of its own.
        final taking = says(list, 1, [
          _peer('other', 12, was: [5]),
        ]);
        expect(taking.peers.containsKey('other'), isFalse);
        expect(taking.isApproved(_bytes(5)), isTrue);
      });
    });

    test('a list over a limit is taken as far as it goes', () {
      Uint8List key(int n) => _bytes(0)
        ..[0] = n >> 8
        ..[1] = n
        ..[2] = 1;
      SyncPeer odd({
        String id = 'odd',
        Uint8List? publicKey,
        List<Uint8List> via = const [],
        List<Uint8List> was = const [],
      }) => SyncPeer(
        installId: id,
        publicKey: publicKey ?? _bytes(10),
        deviceName: '\u{1F4BB}' * 100,
        approvedAtMs: 1,
        introducedBy: via,
        earlierKeys: was,
      );
      final one = fresh.approve(friend);
      for (final refused in [
        odd(id: 'x' * 65),
        odd(publicKey: _bytes(10, 31)),
        odd(via: [_bytes(3, 33)]),
        odd(was: [_bytes(3, 0)]),
        odd(via: [for (var i = 0; i < 8; i++) key(i)]),
        odd(was: [for (var i = 0; i < 9; i++) key(i)]),
      ]) {
        expect(says(one, 2, [refused]).peers.keys, ['friend']);
      }
      final taken = says(one, 2, [
        odd(id: 'x' * 64, via: [for (var i = 0; i < 7; i++) key(i)]),
      ]);
      expect(taken.peers['x' * 64]!.introducedBy, hasLength(8));
      expect(taken.peers['x' * 64]!.deviceName, '\u{1F4BB}' * 64);

      // Devices: the person's own approvals fit all the same.
      var full = says(one, 2, [
        for (var i = 0; i < 100; i++) odd(id: 'd$i', publicKey: key(i)),
      ]);
      expect(full.peers, hasLength(SyncPeers.maxPeers));
      full = full.approve(_peer('mine', 3));
      expect(full.peers, hasLength(SyncPeers.maxPeers + 1));

      // Removed keys: the person's own fit, and so do those of a device here.
      final junk = one
          .approve(lost)
          .learn(
            const [],
            [_bytes(9, 31), for (var i = 0; i < 2000; i++) key(i)],
            from: _bytes(1),
            ownInstallId: 'me',
          );
      expect(junk.removedKeys, hasLength(SyncPeers.maxRemovedKeys));
      expect(junk.isRemoved(_bytes(9, 31)), isFalse);
      expect(junk.remove(['lost']).isRemoved(_bytes(1)), isTrue);
      expect(says(junk, 2, const [], removed: [1]).peers.keys, ['friend']);
    });

    test('a device paired again many times keeps its last few keys', () {
      var list = fresh.approve(_peer('tablet', 20));
      for (var key = 21; key < 32; key++) {
        list = list.approve(_peer('tablet', key));
      }
      expect(list.peers['tablet']!.earlierKeys, hasLength(SyncPeers.maxChain));
      for (var key = 20; key < 31; key++) {
        expect(list.isRemoved(_bytes(key)), isTrue);
      }
      expect(list.isApproved(_bytes(31)), isTrue);
    });

    test('is stored, and a list from before counts as approved here', () {
      var list = says(fresh.approve(lost).approve(friend), 1, [
        _peer('planted', 10, via: [3]),
      ]);
      list = list.approve(_peer('friend', 4));
      final back = SyncPeers.tryDecode(list.encode(), rootId: 'root')!;
      expect(back.encode(), list.encode());
      expect(via(back, 'planted'), [1, 3]);
      expect(back.isRemoved(_bytes(2)), isTrue);
      expect(back.remove(['lost']).peers.keys, ['friend']);

      final old = jsonDecode(list.encode()) as Map<String, dynamic>;
      for (final peer in old['peers'] as List) {
        (peer as Map)
          ..remove('via')
          ..remove('was');
      }
      final before = SyncPeers.tryDecode(jsonEncode(old), rootId: 'root')!;
      expect(via(before, 'planted'), isEmpty);
      expect(before.remove(['lost']).peers.keys, contains('planted'));
    });
  });

  group('a device that was removed, and when', () {
    const hour = 60 * 60 * 1000;
    final clock = DateTime.now();
    final nowMs = clock.millisecondsSinceEpoch;

    /// Approved yesterday, the lost one naming another it planted.
    final yesterday = nowMs - 24 * hour;
    final lost = _peer('lost', 1, at: yesterday);
    final tablet = _peer('tablet', 2, at: yesterday);
    final phone = _peer('phone', 3, at: yesterday);
    SyncPeers planting(SyncPeers list) => list.learn(
      [_peer('planted', 10, at: nowMs + 23 * hour)],
      const [],
      from: _bytes(1),
      ownInstallId: 'me',
    );

    /// The vault on its own calls [ids] removed.
    SyncPeers vaultSays(SyncPeers list, List<String> ids, {int? at}) => list
        .without({for (final id in ids) id: at ?? nowMs}, ownInstallId: 'me');

    /// The laptop has heard it from the vault alone, the tablet nothing yet.
    final laptopHad = planting(
      fresh.approve(lost).approve(tablet).approve(phone),
    );
    final laptop = vaultSays(laptopHad, ['lost']);
    final tabletHas = planting(fresh.approve(lost).approve(phone));

    test('goes by the vault alone, with what came through it, and nothing is '
        'banned', () {
      expect(laptopHad.peers.keys, contains('planted'));
      expect(laptop.peers.keys, unorderedEquals(['tablet', 'phone']));
      expect(laptop.removedKeys, isEmpty);
      expect(laptop.isRemoved(_bytes(1)), isFalse);
      expect(vaultSays(laptop, ['lost']), same(laptop), reason: 'heard once');
      expect(
        vaultSays(laptopHad, ['lost'], at: yesterday - 1).peers,
        hasLength(4),
        reason: 'approved since',
      );
    });

    test('does not come back by a device that has not heard, which hears of it '
        'instead', () {
      final met = _hears(laptop, tabletHas, from: 2);
      expect(met.peers.keys, unorderedEquals(['tablet', 'phone']));
      final heard = _hears(tabletHas.approve(_peer('laptop', 4)), met, from: 4);
      expect(heard.peers.keys, unorderedEquals(['phone', 'laptop', 'tablet']));
      expect(heard.removedKeys, isEmpty, reason: 'it does not travel as a ban');
    });

    test('is banned, and all it brought, once the device it was removed on '
        'says so', () {
      final phones = fresh.approve(lost).approve(_peer('laptop', 4));
      final removed = phones.remove(['lost']);
      final met = _hears(laptop, removed, from: 3);
      expect(met.peers.keys, unorderedEquals(['tablet', 'phone', 'laptop']));
      for (final key in [1, 10]) {
        expect(met.isRemoved(_bytes(key)), isTrue);
      }
      expect(met.dropped, isEmpty);
      // The same as when the vault had said nothing before.
      final once = _hears(laptopHad, removed, from: 3);
      expect(met.peers.keys, once.peers.keys);
      expect(met.removedKeys, once.removedKeys);
      // Nor is there a difference when the person removes it here.
      expect(laptop.remove(['lost']).removedKeys, once.removedKeys);
    });

    test('is kept out by its id where its key was never seen', () {
      // Removed on the phone, which only ever saw it in the vault.
      final phones = fresh.approve(tablet).remove(['lost']);
      final met = _hears(phones, tabletHas, from: 2);
      expect(met.peers.keys, unorderedEquals(['tablet', 'phone']));
      // From then on its key is no way in, whoever names what it planted.
      final other = fresh.approve(_peer('tablet', 2)).approve(phone);
      final told = other.learn(
        [
          _peer('planted', 10, via: [1], at: nowMs + 23 * hour),
        ],
        const [],
        from: _bytes(3),
        ownInstallId: 'me',
      );
      expect(told.isApproved(_bytes(10)), isTrue);
      expect(
        _hears(met.approve(phone), told, from: 3).isApproved(_bytes(10)),
        isFalse,
      );
    });

    test('is not let in by an old approval that is heard of late', () {
      final here = vaultSays(fresh.approve(tablet), ['lost'], at: nowMs);
      SyncPeers told(int at) => here.learn(
        [_peer('lost', 1, at: at)],
        const [],
        from: _bytes(2),
        ownInstallId: 'me',
        now: clock,
      );
      for (final at in [
        yesterday,
        nowMs,
        0, // No time was said,
        -5,
        nowMs + 25 * hour, // or one that nobody's clock has.
        9223372036854775807,
      ]) {
        expect(told(at).peers.keys, ['tablet'], reason: '$at');
      }
      expect(told(nowMs + 1).peers.keys, ['tablet', 'lost']);
      // Without a removal, any of them is let in, and the next one counts.
      final known = fresh
          .approve(tablet)
          .learn(
            [_peer('lost', 1, at: nowMs + 25 * hour)],
            const [],
            from: _bytes(2),
            ownInstallId: 'me',
            now: clock,
          );
      expect(known.peers['lost']!.approvedAtMs, 0);
      expect(vaultSays(known, ['lost'], at: 1).peers.keys, ['tablet']);
    });

    test('keeps the time it was approved, whatever later one is named', () {
      final at = nowMs - 5 * hour;
      final here = fresh
          .approve(tablet)
          .approve(phone)
          .learn(
            [_peer('watch', 7, at: at)],
            const [],
            from: _bytes(2),
            ownInstallId: 'me',
          );
      expect(here.peers['watch']!.approvedAtMs, at);
      final again = here.learn(
        [
          _peer('watch', 7, at: nowMs + 23 * hour),
          _peer('tablet', 2, at: nowMs + 23 * hour),
        ],
        const [],
        from: _bytes(3),
        ownInstallId: 'me',
      );
      expect(again.peers['watch']!.approvedAtMs, at);
      expect(again.peers['tablet']!.approvedAtMs, yesterday);
      expect(vaultSays(again, ['watch', 'tablet']).peers.keys, ['phone']);
      // The approval that takes the place of a longer way brings its own.
      final planted = planting(fresh.approve(lost).approve(tablet));
      final own = planted.learn(
        [_peer('planted', 10, at: at)],
        const [],
        from: _bytes(2),
        ownInstallId: 'me',
        removedDevices: {'lost': nowMs},
      );
      expect(own.peers.keys, ['tablet', 'planted']);
      expect(own.peers['planted']!.approvedAtMs, at);
    });

    test('when it is every device, each can be approved again, and that '
        'sticks', () {
      final ahead = nowMs + 23 * hour;
      final all = ['lost', 'tablet', 'phone', 'planted', 'me'];
      final none = vaultSays(laptopHad, all, at: ahead);
      expect(none.peers, isEmpty);
      expect(none.removedKeys, isEmpty);
      expect(none.removedDevices.keys, isNot(contains('me')));

      final again = none.approve(_peer('phone', 3, at: nowMs));
      expect(again.isApproved(_bytes(3)), isTrue);
      expect(again.peers['phone']!.approvedAtMs, ahead + 1);
      // The entry is still in the vault, or comes back with an older copy.
      expect(vaultSays(again, all, at: ahead), same(again));
      // And it is let in by the others, which had dropped it as well.
      final tablets = vaultSays(
        fresh.approve(_peer('laptop', 4)).approve(phone),
        ['phone'],
        at: ahead,
      );
      expect(tablets.isApproved(_bytes(3)), isFalse);
      expect(_hears(tablets, again, from: 4).isApproved(_bytes(3)), isTrue);
    });

    test('is let in everywhere once it is paired again', () {
      // On the phone, which had it removed by the vault alone, or for good.
      final had = fresh.approve(lost).approve(_peer('laptop', 4));
      for (final phones in [
        vaultSays(had, ['lost']),
        had.remove(['lost']),
      ]) {
        final paired = phones.approve(_peer('lost', 5, at: nowMs));
        expect(paired.isApproved(_bytes(5)), isTrue);
        // One that heard by the vault, one that heard nothing, and one that
        // hears of the removal only afterwards.
        for (final there in [laptop, laptopHad]) {
          final met = _hears(there, paired, from: 3);
          expect(met.isApproved(_bytes(5)), isTrue);
          expect(met.isApproved(_bytes(1)), isFalse);
          expect(met.isApproved(_bytes(10)), isFalse, reason: 'planted before');
          expect(vaultSays(met, ['lost']).isApproved(_bytes(5)), isTrue);
        }
      }
    });

    test(
      'takes no real device with it that was approved on one that stays',
      () {
        final real = _peer('real', 20, at: yesterday);
        final named = laptopHad.learn(
          [real],
          const [],
          from: _bytes(1),
          ownInstallId: 'me',
        );
        final here = vaultSays(named, ['lost']);
        expect(here.isApproved(_bytes(20)), isFalse);
        final phones = fresh.approve(real).approve(lost);
        expect(_hears(here, phones, from: 3).peers.keys, contains('real'));
        // Also when the phone says in one breath that the lost one is removed.
        final met = _hears(here, phones.remove(['lost']), from: 3);
        expect(met.peers['real']!.introducedBy, [_bytes(3)]);
        expect(met.isRemoved(_bytes(1)), isTrue);
      },
    );

    test('brings back what it had introduced once it is approved again', () {
      final again = laptop.approve(_peer('lost', 1, at: nowMs));
      expect(again.isApproved(_bytes(1)), isTrue);
      expect(planting(again).isApproved(_bytes(10)), isTrue);
      // Also where both are only heard of, whichever is named first, and from
      // a device that is itself only known through another.
      final watch = laptop.learn(
        [_peer('watch', 7, at: yesterday)],
        const [],
        from: _bytes(2),
        ownInstallId: 'me',
      );
      for (final (list, from) in [(laptop, 3), (watch, 7)]) {
        final told = list.learn(
          [
            _peer('planted', 10, via: [1], at: yesterday),
            _peer('lost', 1, at: nowMs + 1),
          ],
          const [],
          from: _bytes(from),
          ownInstallId: 'me',
        );
        expect(told.peers.keys, containsAll(['lost', 'planted']));
        expect(told.dropped, isEmpty);
      }
    });

    test('is let in again under a new key, by numbers on one device, and the '
        'others learn it', () {
      SyncKey own(int n) =>
          SyncKey(secret: _bytes(n + 50), publicKey: _bytes(n));
      // The laptop (key 101) had the device "lost" (key 1) and the tablet
      // (key 3); the tablet knows nothing of the removal.
      final had = fresh.approve(lost).approve(_peer('tablet', 3));
      final tablet = SyncPeers(
        rootId: 'root',
        key: own(3),
      ).approve(_peer('laptop', 101)).approve(_peer('lost', 1));
      // The device itself, which starts over.
      final lostItself = SyncPeers(
        rootId: 'root',
        key: own(1),
      ).approve(_peer('laptop', 101)).startOver(own(5));
      expect(lostItself.peers, isEmpty);

      final banned = had.remove(['lost']);
      expect(banned.approve(_peer('lost', 1, at: nowMs)).peers.keys, [
        'tablet',
      ], reason: 'the old key is out for good');

      for (final laptop in [
        vaultSays(had, ['lost']),
        banned,
      ]) {
        // It shows up with a key nobody knows, and the person compares the
        // numbers on the laptop.
        final again = laptop.approve(_peer('lost', 5, at: nowMs));
        expect(again.isApproved(_bytes(5)), isTrue);
        expect(again.isRemoved(_bytes(5)), isFalse);
        // The tablet is told by the laptop, whether it heard of the removal
        // first or not.
        for (final there in [tablet, _hears(tablet, laptop, from: 101)]) {
          final met = _hears(there, again, from: 101);
          expect(met.isApproved(_bytes(5)), isTrue);
          expect(met.isApproved(_bytes(1)), isFalse);
          expect(met.peers['lost']!.publicKey, _bytes(5));
        }
        // And what the vault says again later does not take it away.
        expect(
          vaultSays(again, ['lost'], at: nowMs).isApproved(_bytes(5)),
          isTrue,
        );
      }
    });

    test('starting over keeps what is known of removed keys and devices, and '
        'nobody else is approved', () {
      final key = SyncKey(secret: _bytes(60), publicKey: _bytes(6));
      final ticket = SyncTicket(
        secret: _bytes(9),
        expiresAtMs: nowMs + hour,
        issuedAtMs: nowMs,
      );
      final before = laptop
          .remove(['tablet'])
          .approve(_peer('watch', 7, at: nowMs))
          .issue(ticket, now: clock)
          .withTicket(_bytes(7), _bytes(8));
      expect(before.issued, isNotEmpty);
      expect(before.tickets, isNotEmpty);
      expect(before.dropped, isNotEmpty);
      expect(before.removedKeys, isNotEmpty);
      final after = before.startOver(key);
      expect(after.key, same(key));
      expect(after.rootId, before.rootId);
      expect(after.peers, isEmpty);
      expect(after.issued, isEmpty);
      expect(after.tickets, isEmpty);
      expect(after.removedKeys, before.removedKeys);
      expect(after.removedDevices, before.removedDevices);
      expect(after.dropped, before.dropped);
      // A lost device and its keys stay out, whatever it says.
      expect(after.isRemoved(_bytes(1)), before.isRemoved(_bytes(1)));
      final lostBanned = before.remove(['lost']).startOver(key);
      expect(lostBanned.isRemoved(_bytes(1)), isTrue);
      expect(
        lostBanned.approve(_peer('lost', 1, at: nowMs + 1)).peers,
        isEmpty,
      );
      // It is stored the same.
      expect(
        SyncPeers.tryDecode(after.encode(), rootId: 'root')!.encode(),
        after.encode(),
      );
    });

    test('is no way to get rid of another device by its key', () {
      // As if the lost one had the keys of the phone, now and before.
      final met = laptop.learn(
        [
          _peer('lost', 3, at: yesterday),
          _peer('lost', 30, was: [3], at: yesterday),
        ],
        const [],
        from: _bytes(2),
        ownInstallId: 'me',
      );
      expect(met.isApproved(_bytes(3)), isTrue);
      expect(met.isRemoved(_bytes(3)), isFalse);
    });

    test('is remembered up to a limit, over which nobody new is learned', () {
      var full = vaultSays(laptop, [
        'x' * 65,
        for (var i = 0; i < 2000; i++) 'made up $i',
      ]);
      expect(full.removedDevices, hasLength(SyncPeers.maxRemovedDevices));
      expect(full.removedDevices.keys, isNot(contains('x' * 65)));
      final watch = _peer('watch', 7, at: nowMs);
      final named = full.learn(
        [watch],
        const [],
        from: _bytes(2),
        ownInstallId: 'me',
      );
      expect(named.isApproved(_bytes(7)), isFalse);
      // What the person does here fits, and so does one that is here.
      full = full.approve(watch).remove(['never met']);
      expect(full.isApproved(_bytes(7)), isTrue);
      expect(full.removedDevices.keys, contains('never met'));
      expect(vaultSays(full, ['watch'], at: nowMs + 1).peers.keys, [
        'tablet',
        'phone',
      ]);
    });

    test('is stored, and a list from before has none and loses nobody', () {
      final back = SyncPeers.tryDecode(laptop.encode(), rootId: 'root')!;
      expect(back.encode(), laptop.encode());
      expect(back.removedDevices, {'lost': nowMs});
      expect(
        _hears(back, tabletHas, from: 2).peers.keys,
        unorderedEquals(['tablet', 'phone']),
      );

      final old = jsonDecode(laptopHad.encode()) as Map<String, dynamic>
        ..remove('removedAt')
        ..remove('dropped');
      final before = SyncPeers.tryDecode(jsonEncode(old), rootId: 'root')!;
      expect(before.peers.keys, laptopHad.peers.keys);
      expect(before.removedDevices, isEmpty);
      expect(before.dropped, isEmpty);
    });
  });

  test('a ticket works once, and not for ever', () {
    SyncTicket ticket(int n, Duration life) => SyncTicket(
      secret: _bytes(n, 16),
      expiresAtMs: now.add(life).millisecondsSinceEpoch,
      issuedAtMs: now.millisecondsSinceEpoch,
    );
    final peers = fresh
        .issue(ticket(1, SyncTicket.lifetime), now: now)
        .issue(ticket(2, const Duration(hours: 1)), now: now);
    expect(peers.redeem(_bytes(3, 16), now: now), isNull);
    expect(peers.redeem(_bytes(1, 15), now: now), isNull);

    final used = peers.redeem(_bytes(1, 16), now: now)!;
    expect(used.redeem(_bytes(1, 16), now: now), isNull);
    final later = now.add(const Duration(hours: 2));
    expect(used.redeem(_bytes(2, 16), now: later), isNull);
    expect(peers.redeem(_bytes(1, 16), now: later), isNotNull);
  });

  SyncTicket ticketAt(int n, int issuedAtMs) => SyncTicket(
    secret: _bytes(n, 16),
    expiresAtMs: now.millisecondsSinceEpoch + 100000,
    issuedAtMs: issuedAtMs,
  );

  test('any removal cancels every ticket, even with no device to match', () {
    final given = fresh
        .issue(ticketAt(1, 10), now: now)
        .issue(ticketAt(2, 20), now: now);
    expect(given.remove(const []).issued, isEmpty);
    expect(given.remove(['not a peer']).issued, isEmpty);
    final withPeer = given.approve(_peer('lost', 1));
    final removed = withPeer.remove(['lost']);
    expect(removed.issued, isEmpty);
    expect(removed.isRemoved(_bytes(1)), isTrue);
    expect(given.redeem(_bytes(1, 16), now: now), isNotNull);
    expect(given.remove(['x']).redeem(_bytes(1, 16), now: now), isNull);
  });

  test('a removal at a time cancels the tickets given out up to then', () {
    final given = fresh
        .issue(ticketAt(1, 10), now: now)
        .issue(ticketAt(2, 20), now: now)
        .issue(ticketAt(3, 30), now: now);
    final left = given.withoutTicketsUpTo(20)!;
    expect(left.issued.map((t) => t.issuedAtMs), [30]);
    expect(given.withoutTicketsUpTo(5), isNull, reason: 'nothing to cancel');
    expect(left.withoutTicketsUpTo(20), isNull);
  });

  test('a ticket can be taken back', () {
    final given = fresh
        .issue(ticketAt(1, 10), now: now)
        .issue(ticketAt(2, 20), now: now);
    final back = given.withdraw(_bytes(1, 16));
    expect(back.redeem(_bytes(1, 16), now: now), isNull);
    expect(back.redeem(_bytes(2, 16), now: now), isNotNull);
  });

  test('tickets stored without a time are the first a removal cancels', () {
    final stored = jsonDecode(
      fresh.issue(ticketAt(1, 10), now: now).encode(),
    ) as Map<String, dynamic>;
    for (final t in stored['issued'] as List) {
      (t as Map<String, dynamic>).remove('from');
    }
    final back = SyncPeers.tryDecode(jsonEncode(stored), rootId: 'root')!;
    expect(back.issued.single.issuedAtMs, 0);
    expect(back.withoutTicketsUpTo(0)!.issued, isEmpty);
  });

  test('comes back as it was stored, for the same root only', () {
    final peers = fresh
        .approve(_peer('laptop', 1))
        .approve(_peer('lost', 2))
        .remove(['lost'])
        .issue(
          SyncTicket(
            secret: _bytes(5, 16),
            expiresAtMs: now.millisecondsSinceEpoch + 1000,
            issuedAtMs: now.millisecondsSinceEpoch - 5,
          ),
          now: now,
        )
        .withTicket(_bytes(1), _bytes(6, 16));
    final back = SyncPeers.tryDecode(peers.encode(), rootId: 'root')!;
    expect(back.encode(), peers.encode());
    expect(back.issued.single.issuedAtMs, now.millisecondsSinceEpoch - 5);
    expect(back.ticketFor(_bytes(1)), _bytes(6, 16));
    expect(back.withTicket(_bytes(1), null).ticketFor(_bytes(1)), isNull);
    expect(SyncPeers.tryDecode(peers.encode(), rootId: 'another'), isNull);
    expect(SyncPeers.tryDecode('{}', rootId: 'root'), isNull);
    expect(SyncPeers.tryDecode(null, rootId: 'root'), isNull);
  });

  group('the number two devices show', () {
    // From the first in the order of the keys to the last, as unsigned bytes.
    Uint8List from(int first) =>
        Uint8List.fromList([for (var i = 0; i < 32; i++) first + i]);
    final low = from(0), high = from(0xe0);
    final lowNonce = from(0x40), highNonce = from(0x60);

    String number(
      Uint8List ownKey,
      Uint8List ownNonce,
      Uint8List peerKey,
      Uint8List peerNonce,
    ) => syncCheckNumber(
      ownKey: ownKey,
      ownNonce: ownNonce,
      peerKey: peerKey,
      peerNonce: peerNonce,
    );

    test('is what two versions of the app have to agree on', () {
      // Worked out with Python, where low, high, lowNonce and highNonce are
      // bytes(range(n, n + 32)) for 0, 0xe0, 0x40 and 0x60:
      //
      //   d = hashlib.sha256(b'raindrop/device-sync/check-number/v1\n'
      //                      + low + high + lowNonce + highNonce).digest()
      //   [int.from_bytes(d[i:i + 5], 'big') % 100000 for i in (0, 5, 10, 15)]
      expect(number(low, lowNonce, high, highNonce), '42161 46860 97397 15464');
      // hashlib.sha256(b'raindrop/device-sync/check-commitment/v1\n'
      //                + sender + receiver + nonce).hexdigest()
      String commitment(Uint8List from, Uint8List to, Uint8List nonce) => [
        for (final byte in syncCheckCommitment(
          from: from,
          to: to,
          nonce: nonce,
        ))
          byte.toRadixString(16).padLeft(2, '0'),
      ].join();
      expect(
        commitment(low, high, lowNonce),
        '8a1489404a931717708aa47e3bc5640b061c857b6a646a8909c4fb4bea5881f9',
      );
      expect(
        commitment(high, low, highNonce),
        'f05c79de08f9419598637e47cab4f01de72b942c542e72b0352d280218d1907e',
      );
    });

    test('is the same on both, and for nothing but those keys and nonces', () {
      final shown = number(low, lowNonce, high, highNonce);
      expect(number(high, highNonce, low, lowNonce), shown);
      final others = {
        number(low, lowNonce, _bytes(1), highNonce),
        number(low, _bytes(1), high, highNonce),
        number(low, lowNonce, high, _bytes(1)),
        // A nonce goes with its key.
        number(low, highNonce, high, lowNonce),
      };
      expect(others, hasLength(4));
      expect(others, isNot(contains(shown)));
    });

    test('cannot be prepared by finding keys beforehand', () {
      // As it was: the same for two keys for ever. Cut to five digits here, or
      // the search would take long.
      String old(Uint8List a, Uint8List b) {
        final digest = sha256.convert([
          ...utf8.encode('raindrop/device-sync/check/v1\n'),
          ...a,
          ...b,
        ]).bytes;
        return (digest.take(5).fold<int>(0, (v, byte) => (v << 8) | byte) %
                100000)
            .toString()
            .padLeft(5, '0');
      }

      Uint8List key(int n) => Uint8List(32)
        ..fillRange(0, 32, 0x80)
        ..[30] = n >> 8
        ..[31] = n & 0xff;
      // The phone and the laptop, and whoever stands between them: one key for
      // each, so that the old number is the same on both.
      final phone = _bytes(1), laptop = _bytes(2);
      final toPhone = {
        for (var n = 0; n < 2000; n++) old(phone, key(n)): key(n),
      };
      final toLaptop = [
        for (var n = 2000; n < 4000; n++)
          if (toPhone.containsKey(old(laptop, key(n)))) key(n),
      ];
      expect(toLaptop, isNotEmpty);

      var same = 0;
      for (final forLaptop in toLaptop) {
        final forPhone = toPhone[old(laptop, forLaptop)]!;
        for (var connection = 0; connection < 20; connection++) {
          final nonces = [
            for (var i = 0; i < 4; i++) _bytes(connection * 4 + i),
          ];
          final phones = number(phone, nonces[0], forPhone, nonces[1]);
          final laptops = number(laptop, nonces[2], forLaptop, nonces[3]);
          if (phones.startsWith(laptops.substring(0, 5))) same++;
        }
      }
      expect(same, 0);
    });

    test('has a nonce nobody can guess, and a new one each time', () {
      final nonces = {for (var i = 0; i < 100; i++) newSyncNonce().join(',')};
      expect(nonces, hasLength(100));
      expect(newSyncNonce(), hasLength(syncCheckLength));
    });
  });

  group('the pairing payload', () {
    final identity = ClientIdentity(root: _bytes(1), recoverySeed: _bytes(2));
    test('carries the way to the history', () {
      final payload = PairingPayload(
        identity: identity,
        vault: const Vault(),
        sync: SyncInvitation(
          from: _peer('phone', 1),
          ticket: _bytes(7, 16),
          addresses: const ['192.168.1.5', 'fd00::5'],
          port: 4321,
          peers: [
            _peer('tablet', 2, via: [8, 9], was: [3], at: 77),
          ],
        ),
      );
      final sync = PairingPayload.tryFromBytes(payload.toBytes())!.sync!;
      expect(sync.from.installId, 'phone');
      expect(sync.from.publicKey, _bytes(1));
      expect(sync.ticket, _bytes(7, 16));
      expect(sync.addresses, ['192.168.1.5', 'fd00::5']);
      expect(sync.port, 4321);
      expect(sync.peers.single.installId, 'tablet');
      expect(sync.peers.single.approvedAtMs, 77);
      expect(sync.peers.single.introducedBy, [_bytes(8), _bytes(9)]);
      expect(sync.peers.single.earlierKeys, [_bytes(3)]);
    });

    test('is worth having without, and with one it cannot read', () {
      final plain = PairingPayload(identity: identity, vault: const Vault());
      expect(PairingPayload.tryFromBytes(plain.toBytes())!.sync, isNull);
      final json = jsonDecode(utf8.decode(plain.toBytes())) as Map;
      json['sync'] = {'from': 5};
      final odd = PairingPayload.tryFromBytes(utf8.encode(jsonEncode(json)))!;
      expect(odd.sync, isNull);
      expect(odd.identity.root, _bytes(1));
    });
  });
}
