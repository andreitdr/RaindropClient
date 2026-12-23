// Two of one person's devices talking over a real connection on this machine,
// with the real Rust core: their stores become the same, and a device that is
// not approved learns nothing.
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raindrop_client/core/crypto/crypto_engine.dart';
import 'package:raindrop_client/core/crypto/device_channel.dart';
import 'package:raindrop_client/core/crypto/identity_crypto.dart';
import 'package:raindrop_client/core/crypto/mls_crypto_engine.dart';
import 'package:raindrop_client/core/crypto/synced_store.dart';
import 'package:raindrop_client/core/network/grpc/protocol.dart' as pb;
import 'package:raindrop_client/core/sync/sync_link.dart';
import 'package:raindrop_client/features/identity/controllers/device_sync_session.dart';
import 'package:raindrop_client/features/identity/models/sync_peers.dart';

import '../../support/crypto_library.dart';
import '../../support/fake_device.dart';
import '../../support/raw_device.dart';
import '../../support/silent_device.dart';

const _user = 'a11ce000-0000-4000-8000-000000000001';
const _channelId = '6f1c2d3e-4a5b-4c6d-8e7f-001122334455';
final _channel = groupIdForChannel(_channelId);

Future<void> _until(FutureOr<bool> Function() done, [String? what]) async {
  // Far longer than it takes, for a machine that is busy with other things.
  final deadline = DateTime.now().add(const Duration(seconds: 20));
  while (!await done()) {
    if (DateTime.now().isAfter(deadline)) fail('waited too long: $what');
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

/// A store the real core is behind, with a hook where the core cannot be made
/// to do something by itself.
class _Spy implements SyncedStore {
  _Spy(this.inner);

  final MlsCryptoEngine inner;
  int applies = 0;

  /// Runs before the [n]th step is applied (1 for the first).
  Future<void> Function(int n)? beforeApply;

  @override
  Future<Uint8List> syncStoreId() => inner.syncStoreId();
  @override
  Future<int> syncHead() => inner.syncHead();
  @override
  Future<int> syncReceived(Uint8List peerKey, Uint8List storeId) =>
      inner.syncReceived(peerKey, storeId);
  @override
  Future<void> syncRestart() => inner.syncRestart();
  @override
  Future<({Uint8List bytes, bool more})> syncOffer(int after, DateTime now) =>
      inner.syncOffer(after, now);
  @override
  Future<Uint8List?> syncWant(Uint8List offer, SyncLimits limits) =>
      inner.syncWant(offer, limits);
  @override
  Future<Uint8List> syncRecords(Uint8List want) => inner.syncRecords(want);
  @override
  Future<SyncOutcome> syncApply(
    Uint8List peerKey,
    Uint8List offer,
    Uint8List? records,
    SyncLimits limits,
  ) async {
    await beforeApply?.call(++applies);
    return inner.syncApply(peerKey, offer, records, limits);
  }
}

/// A store whose position never settles: every step it takes says the
/// position went back by one and there is more.
class _Restless implements SyncedStore {
  int applies = 0;
  int _last = 0;

  @override
  Future<Uint8List> syncStoreId() async => Uint8List(16)..fillRange(0, 16, 7);
  @override
  Future<int> syncHead() async => 0;
  @override
  Future<int> syncReceived(Uint8List peerKey, Uint8List storeId) async => 0;
  @override
  Future<void> syncRestart() async {}
  @override
  Future<({Uint8List bytes, bool more})> syncOffer(int after, DateTime now) =>
      throw UnimplementedError();
  @override
  Future<Uint8List?> syncWant(Uint8List offer, SyncLimits limits) async => null;
  @override
  Future<Uint8List> syncRecords(Uint8List want) => throw UnimplementedError();
  @override
  Future<SyncOutcome> syncApply(
    Uint8List peerKey,
    Uint8List offer,
    Uint8List? records,
    SyncLimits limits,
  ) async {
    _last = ++applies == 1 ? 10 : _last - 1;
    return SyncOutcome(
      messages: 0,
      forgotten: 0,
      people: 0,
      channelIds: const {},
      received: _last,
      more: true,
    );
  }
}

/// A link that takes what is sent, and only hears what the test says. Sending
/// still works after it is closed, as if the close had not been noticed yet.
class _Wire implements SyncLink {
  _Wire(this.peerKey);

  @override
  final Uint8List peerKey;
  @override
  bool get dialed => false;

  final _heard = StreamController<Uint8List>();
  @override
  Stream<Uint8List> get frames => _heard.stream;

  final sent = <Uint8List>[];

  void hear(pb.DeviceSyncFrame frame) => _heard.add(frame.writeToBuffer());

  @override
  Future<void> send(Uint8List frame) async => sent.add(frame);

  // Not waited for: the listener may still be inside a frame.
  @override
  Future<void> close() async => _heard.close().ignore();
}

/// A host whose list of devices is not answered until the test says so.
class _HoldingHost implements DeviceSyncHost {
  final asked = Completer<void>();
  final answer = Completer<pb.SyncPeers>();

  @override
  Uint8List get ownKey => Uint8List(32)..fillRange(0, 32, 1);
  @override
  Future<pb.SyncHello> hello(Uint8List peerKey) async =>
      pb.SyncHello(version: 1, installId: 'this');
  @override
  bool mayReveal(Uint8List peerKey) => true;
  @override
  Future<bool> admit(Uint8List peerKey, pb.SyncHello hello) async => true;
  @override
  Future<pb.SyncPeers> peers() {
    if (!asked.isCompleted) asked.complete();
    return answer.future;
  }

  @override
  Future<void> learnPeers(Uint8List peerKey, pb.SyncPeers peers) async {}
  @override
  Future<Uint8List> vault() async => Uint8List(0);
  @override
  Future<bool> takeVault(Uint8List vault) async => false;
  @override
  Future<Map<String, SyncedStore>> stores() async => {};
  @override
  SyncLimits limits() => SyncLimits(now: DateTime.now());
}

void main() {
  late Directory dir;
  late Uint8List root;
  late FakeDevice phone, laptop;
  final closing = <Future<void> Function()>[];

  setUpAll(loadCryptoLibrary);
  setUp(() async {
    dir = Directory.systemTemp.createTempSync('raindrop_sync');
    if (needsCryptoLibrary != null) return;
    root = await IdentityCrypto.newRoot();
    phone = FakeDevice('phone', await SyncKey.generate());
    laptop = FakeDevice('laptop', await SyncKey.generate());
  });
  tearDown(() async {
    for (final close in closing.reversed) {
      await close();
    }
    closing.clear();
    dir.deleteSync(recursive: true);
  });

  var files = 0;
  Future<MlsCryptoEngine> store({bool inChannel = false, String? path}) async {
    final engine = await MlsCryptoEngine.open(
      path: path ?? '${dir.path}/${files++}.db',
      key: Uint8List(32)..fillRange(0, 32, 1),
    );
    closing.add(() async => engine.dispose());
    if (inChannel) {
      await engine.createIdentity(
        userId: _user,
        deviceId: 'd0000000-0000-4000-8000-0000000000d1',
      );
      await engine.createGroup(_channel);
    }
    return engine;
  }

  Future<void> say(MlsCryptoEngine engine, String id, int at) async {
    final payload = Uint8List.fromList('said $id'.codeUnits);
    await engine.rememberSent(
      groupId: _channel,
      messageId: id,
      sentAt: DateTime.fromMillisecondsSinceEpoch(at, isUtc: true),
      message: await engine.encrypt(_channel, payload),
      payload: payload,
    );
  }

  Future<List<String>> said(MlsCryptoEngine engine) async => [
    for (final m in await engine.cachedMessages(_channel, limit: 5000))
      m.messageId,
  ];

  Future<(DeviceSyncSession, DeviceSyncSession)> connect({
    Uint8List? phonesRoot,
    void Function(DeviceSyncSession session)? onChanged,
  }) async {
    final listener = await SyncListener.start(
      root: root,
      key: laptop.key.secret,
    );
    closing.add(listener.close);
    final accepted = listener.links.first..ignore();
    final dialed = await TcpSyncLink.dial(
      InternetAddress.loopbackIPv4,
      listener.port,
      root: phonesRoot ?? root,
      key: phone.key.secret,
    );
    DeviceSyncSession session(SyncLink link, FakeDevice host) {
      late final DeviceSyncSession session;
      session = DeviceSyncSession(
        link: link,
        host: host,
        onChanged: onChanged == null ? null : () => onChanged(session),
        announceInterval: const Duration(milliseconds: 50),
      );
      unawaited(session.run());
      closing.add(session.close);
      return session;
    }

    return (session(dialed, phone), session(await accepted, laptop));
  }

  test('closing a session while it tells everything starts no timer', () async {
    final wire = _Wire(Uint8List(32)..fillRange(0, 32, 2));
    final host = _HoldingHost();
    final timers = <Timer>[];
    final session = DeviceSyncSession(
      link: wire,
      host: host,
      announceInterval: const Duration(milliseconds: 5),
    );
    // Every timer the session starts, by the zone it runs in.
    final ran = runZoned(
      () => session.run(),
      zoneSpecification: ZoneSpecification(
        createTimer: (self, parent, zone, after, run) {
          final timer = parent.createTimer(zone, after, run);
          timers.add(timer);
          return timer;
        },
        createPeriodicTimer: (self, parent, zone, period, run) {
          final timer = parent.createPeriodicTimer(zone, period, run);
          timers.add(timer);
          return timer;
        },
      ),
    );
    wire.hear(
      pb.DeviceSyncFrame(
        hello: pb.SyncHello(
          version: 1,
          installId: 'other',
          checkCommitment: Uint8List(syncCheckLength),
        ),
      ),
    );
    // Telling everything, and waiting for the list of devices.
    await host.asked.future;
    await session.close();
    host.answer.complete(pb.SyncPeers());
    await ran;
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(timers.where((timer) => timer.isActive), isEmpty);
  });

  test('each learns which device the other is', () async {
    final (a, b) = await connect();
    expect(a.link.peerKey, laptop.key.publicKey);
    expect(b.link.peerKey, phone.key.publicKey);
    expect((a.link.dialed, b.link.dialed), (true, false));
  }, skip: needsCryptoLibrary);

  test('a device with another root gets nowhere', () async {
    await expectLater(
      connect(phonesRoot: await IdentityCrypto.newRoot()),
      throwsA(isA<SyncLinkClosed>()),
    );
  }, skip: needsCryptoLibrary);

  test('a device that stops reading is given up', () async {
    final listener = await SyncListener.start(
      root: root,
      key: laptop.key.secret,
    );
    closing.add(listener.close);
    final accepted = listener.links.first;
    final silent = await SilentDevice.connect(
      listener.port,
      root: root,
      key: phone.key,
    );
    closing.add(() async => silent.close());
    final link = await accepted;
    final first = runZoned(
      () => link.send(Uint8List(8 << 20)),
      zoneSpecification: ZoneSpecification(
        // Without the wait.
        createTimer: (self, parent, zone, after, run) => parent.createTimer(
          zone,
          after == TcpSyncLink.sendTimeout
              ? const Duration(milliseconds: 100)
              : after,
          run,
        ),
      ),
    );
    final second = link.send(Uint8List(1));
    await Future.wait([
      expectLater(first, throwsA(isA<SyncLinkClosed>())),
      expectLater(second, throwsA(isA<SyncLinkClosed>())),
      expectLater(link.frames, emitsDone),
    ]);
  }, skip: needsCryptoLibrary);

  test('a device just paired gets the whole history by its ticket', () async {
    phone.open['server'] = await store(inChannel: true);
    for (var i = 0; i < 300; i++) {
      await say(phone.open['server']!, 'm$i', i);
    }
    phone.vaultItems = {'a server'};
    laptop.open['server'] = await store();
    final ticket = await newSyncTicket();
    phone.tickets['x'] = ticket;
    laptop
      ..ticketToShow = ticket
      ..approves(phone.key);

    final (a, b) = await connect();
    await _until(() => b.stage == DeviceSyncStage.upToDate && b.messages > 0);
    expect(await said(laptop.open['server']!), hasLength(300));
    expect(b.messages, 300);
    // The position is the phone's own, by the key it proved, not by the store
    // id it named.
    final phonesStore = await phone.open['server']!.syncStoreId();
    final head = await phone.open['server']!.syncHead();
    final mine = laptop.open['server']!;
    expect(await mine.syncReceived(phone.key.publicKey, phonesStore), head);
    expect(await mine.syncReceived(laptop.key.publicKey, phonesStore), 0);
    await expectLater(
      mine.syncReceived(Uint8List(31), phonesStore),
      throwsA(isA<CryptoException>()),
    );
    expect(laptop.vaultItems, {'a server'});
    expect(laptop.learned, ['phone knows']);
    // By the key the connection proved, whatever the list says.
    expect(laptop.learnedFrom.single, phone.key.publicKey);
    await _until(() => a.gaveEverything, 'the phone to hear it is done');
    expect(a.given, a.toGive);
  }, skip: needsCryptoLibrary);

  test(
    'an unapproved device is told nothing and listened to by nobody',
    () async {
      phone.open['server'] = await store(inChannel: true);
      laptop.open['server'] = await store();
      await say(phone.open['server']!, 'private', 1);
      phone.vaultItems = {'private'};
      // It approves the phone; the phone does not approve it.
      laptop
        ..approves(phone.key)
        ..vaultItems = {'planted'};

      final (a, b) = await connect();
      await _until(() => b.stage == DeviceSyncStage.waitingThere);
      expect(a.stage, DeviceSyncStage.waitingHere);
      expect((a.installId, a.deviceName), ('laptop', 'the laptop'));
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(await said(laptop.open['server']!), isEmpty);
      expect(laptop.vaultItems, {'planted'});
      expect(phone.vaultItems, {'private'});

      // The person approves it while it is there: nothing has to reconnect.
      phone.approves(laptop.key);
      await a.approve();
      await _until(() => b.messages == 1, 'the message');
      await _until(() => phone.vaultItems.length == 2, 'the vault');
      expect(await said(laptop.open['server']!), ['private']);
    },
    skip: needsCryptoLibrary,
  );

  for (final first in ['phone', 'laptop']) {
    test('approved one after the other, the $first first, each hears '
        'everything', () async {
      phone.open['server'] = await store(inChannel: true);
      laptop.open['server'] = await store(inChannel: true);
      await say(phone.open['server']!, 'from phone', 1);
      await say(laptop.open['server']!, 'from laptop', 2);
      phone.vaultItems = {'p'};
      laptop.vaultItems = {'l'};
      final (a, b) = await connect();
      await _until(() => a.checkNumber != null && b.checkNumber != null);
      final (one, other) = first == 'phone' ? (a, b) : (b, a);
      phone.approves(laptop.key);
      laptop.approves(phone.key);
      await one.approve();
      await _until(() => one.stage == DeviceSyncStage.waitingThere);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect((a.messages, b.messages), (0, 0));

      await other.approve();
      await _until(() => a.messages == 1 && b.messages == 1);
      await _until(
        () => phone.vaultItems.length == 2 && laptop.vaultItems.length == 2,
      );
      await _until(
        () => [a, b].every((s) => s.stage == DeviceSyncStage.upToDate),
      );
    }, skip: needsCryptoLibrary);
  }

  group('the number the person compares', () {
    /// Somebody with the root and the key [key], connected to [device].
    Future<(RawDevice, DeviceSyncSession)> meets(
      FakeDevice device, {
      SyncKey? key,
      Map<Duration, Duration> instead = const {},
    }) async {
      final listener = await SyncListener.start(
        root: root,
        key: device.key.secret,
      );
      closing.add(listener.close);
      final accepted = listener.links.first;
      final raw = await RawDevice.connect(
        'somebody',
        listener.port,
        root: root,
        key: key ?? await SyncKey.generate(),
      );
      closing.add(raw.link.close);
      final session = DeviceSyncSession(link: await accepted, host: device);
      closing.add(session.close);
      runZoned(
        () => unawaited(session.run()),
        zoneSpecification: ZoneSpecification(
          createPeriodicTimer: (self, parent, zone, every, run) =>
              parent.createPeriodicTimer(zone, instead[every] ?? every, run),
        ),
      );
      return (raw, session);
    }

    Future<void> isOver(RawDevice raw, DeviceSyncSession session) async {
      await _until(() => raw.isCut, 'the connection to end');
      expect(session.checkNumber, isNull);
    }

    test('is the same on both, and new for each connection', () async {
      final seen = <String>{};
      for (var i = 0; i < 3; i++) {
        final (a, b) = await connect();
        await _until(() => a.checkNumber != null && b.checkNumber != null);
        expect(a.checkNumber, matches(RegExp(r'^\d{5}( \d{5}){3}$')));
        expect(b.checkNumber, a.checkNumber);
        seen.add(a.checkNumber!);
        await a.close();
      }
      expect(seen, hasLength(3));
    }, skip: needsCryptoLibrary);

    test('is also there between two that are approved', () async {
      phone.approves(laptop.key);
      laptop.approves(phone.key);
      final (a, b) = await connect();
      await _until(() => a.checkNumber != null && b.checkNumber != null);
      expect(b.checkNumber, a.checkNumber);
    }, skip: needsCryptoLibrary);

    test('is not there before both have shown their part', () async {
      final (raw, session) = await meets(laptop);
      // Nothing is shown to one that has not bound itself.
      await _until(() => raw.heard.isNotEmpty);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(raw.kinds, [pb.DeviceSyncFrame_Frame.hello]);
      expect(session.checkNumber, isNull);

      await raw.greets();
      await _until(() => session.stage == DeviceSyncStage.waitingHere);
      await _until(() => raw.theirNonce != null);
      expect(
        raw.heard.first.hello.checkCommitment,
        syncCheckCommitment(
          from: laptop.key.publicKey,
          to: raw.key.publicKey,
          nonce: raw.theirNonce!,
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(session.checkNumber, isNull);

      await raw.reveals();
      await _until(() => session.checkNumber != null);
      expect(session.checkNumber, raw.number);
    }, skip: needsCryptoLibrary);

    test('is not the same past somebody in the middle', () async {
      // One key for each side, which they can choose at leisure.
      final toPhone = await SyncKey.generate();
      final toLaptop = await SyncKey.generate();
      final seen = <String>{};
      for (var i = 0; i < 3; i++) {
        final (one, phones) = await meets(phone, key: toPhone);
        final (other, laptops) = await meets(laptop, key: toLaptop);
        await one.greets();
        await other.greets();
        await _until(() => one.theirNonce != null && other.theirNonce != null);
        await one.reveals();
        await other.reveals();
        await _until(
          () => phones.checkNumber != null && laptops.checkNumber != null,
        );
        seen.addAll([phones.checkNumber!, laptops.checkNumber!]);
        await phones.close();
        await laptops.close();
      }
      expect(seen, hasLength(6), reason: 'the same keys, each time');
    }, skip: needsCryptoLibrary);

    test('ends with a part that is not the one bound to', () async {
      final (raw, session) = await meets(laptop);
      await raw.greets();
      // As somebody in the middle would, who now knows the laptop's.
      await _until(() => raw.theirNonce != null);
      await raw.reveals(newSyncNonce());
      await isOver(raw, session);
    }, skip: needsCryptoLibrary);

    test('ends with a part that comes before the greeting', () async {
      final (raw, session) = await meets(laptop);
      await raw.reveals();
      await isOver(raw, session);
      expect(raw.kinds, [pb.DeviceSyncFrame_Frame.hello]);
    }, skip: needsCryptoLibrary);

    test('is not shown when the host says it may not be, and nothing is '
        'learned of the device', () async {
      laptop.reveals = false;
      final (raw, session) = await meets(laptop);
      await raw.greets();
      await isOver(raw, session);
      expect(laptop.revealAsked, 1);
      expect(raw.kinds, [pb.DeviceSyncFrame_Frame.hello]);
      expect(session.installId, isNull);
    }, skip: needsCryptoLibrary);

    test('ends with a part that comes twice', () async {
      final (raw, session) = await meets(laptop);
      await raw.greets();
      await raw.reveals();
      await _until(() => session.checkNumber != null);
      await raw.reveals();
      await _until(() => raw.isCut, 'the connection to end');
    }, skip: needsCryptoLibrary);

    for (final revealed in [false, true]) {
      test('ends with a second greeting, ${revealed ? 'after' : 'before'} the '
          'part was shown', () async {
        final (raw, session) = await meets(laptop);
        await raw.greets();
        if (revealed) {
          await raw.reveals();
          await _until(() => session.checkNumber != null);
        }
        // With what would fit the laptop's part.
        await _until(() => raw.theirNonce != null);
        await raw.greets(
          commitment: syncCheckCommitment(
            from: raw.key.publicKey,
            to: laptop.key.publicKey,
            nonce: newSyncNonce(),
          ),
        );
        await _until(() => raw.isCut, 'the connection to end');
      }, skip: needsCryptoLibrary);
    }

    test(
      'ends with a greeting that binds to nothing that can be one',
      () async {
        for (final length in [0, 31, 33]) {
          final (raw, session) = await meets(laptop);
          await raw.greets(commitment: Uint8List(length));
          await isOver(raw, session);
          expect(raw.kinds, [pb.DeviceSyncFrame_Frame.hello]);
        }
      },
      skip: needsCryptoLibrary,
    );

    test('ends with what another device bound itself to', () async {
      // The laptop's own words sent back, and then its own part.
      final (raw, session) = await meets(laptop);
      await _until(() => raw.heard.isNotEmpty);
      await raw.greets(commitment: raw.heard.first.hello.checkCommitment);
      await _until(() => raw.theirNonce != null);
      await raw.reveals(raw.theirNonce);
      await isOver(raw, session);
    }, skip: needsCryptoLibrary);

    test('is all an unapproved device gets, whatever it asks', () async {
      laptop.open['server'] = await store(inChannel: true);
      await say(laptop.open['server']!, 'private', 1);
      laptop.vaultItems = {'private'};
      final (raw, session) = await meets(
        laptop,
        // Without the wait.
        instead: {
          DeviceSyncSession.heartbeat: const Duration(milliseconds: 50),
        },
      );
      await raw.greets();
      await raw.reveals();
      await raw.says(
        pb.DeviceSyncFrame(peers: pb.SyncPeers(peers: [pb.SyncPeer()])),
      );
      await raw.says(pb.DeviceSyncFrame(vault: pb.SyncVault(vault: [1])));
      await raw.says(
        pb.DeviceSyncFrame(
          stores: pb.SyncStores(stores: [pb.SyncStore(accountId: 'server')]),
        ),
      );
      await raw.says(
        pb.DeviceSyncFrame(
          pull: pb.SyncPull(requestId: 1, accountId: 'server'),
        ),
      );
      await session.shareVault();
      await session.sharePeers();
      await session.compareAgain();
      // It goes on hearing that it is refused, so that the connection, and the
      // number the person is comparing, lasts.
      await _until(() => raw.heard.length > 5);
      expect(raw.kinds.take(3), [
        pb.DeviceSyncFrame_Frame.hello,
        pb.DeviceSyncFrame_Frame.reveal,
        pb.DeviceSyncFrame_Frame.refused,
      ]);
      expect(raw.kinds.skip(3).toSet(), {pb.DeviceSyncFrame_Frame.refused});
      expect(session.checkNumber, raw.number);
      expect(laptop.learned, isEmpty);
      expect(laptop.vaultItems, {'private'});

      // Once another device vouches for it, it is let in as it is.
      laptop.approves(raw.key);
      await _until(
        () => raw.kinds.contains(pb.DeviceSyncFrame_Frame.stores),
        'it to be let in',
      );
      await Future<void>.delayed(const Duration(milliseconds: 100));
      final refusals = raw.kinds.lastIndexOf(pb.DeviceSyncFrame_Frame.refused);
      expect(
        refusals,
        lessThan(raw.kinds.indexOf(pb.DeviceSyncFrame_Frame.peers)),
      );
    }, skip: needsCryptoLibrary);
  });

  group('approved on both sides', () {
    setUp(() async {
      if (needsCryptoLibrary != null) return;
      phone.approves(laptop.key);
      laptop.approves(phone.key);
      phone.open['server'] = await store(inChannel: true);
      laptop.open['server'] = await store(inChannel: true);
    });

    test('both end up with what either had, and hear of what is new', () async {
      await say(phone.open['server']!, 'from phone', 1);
      await say(laptop.open['server']!, 'from laptop', 2);
      final (a, b) = await connect();
      await _until(() => a.messages == 1 && b.messages == 1);

      await say(phone.open['server']!, 'later', 3);
      await _until(() => b.messages == 2, 'what came later');
      await laptop.open['server']!.forgetMessage(_channel, 'from phone');
      var phones = <String>[];
      await _until(() {
        unawaited(said(phone.open['server']!).then((now) => phones = now));
        return phones.length == 2;
      }, 'the deletion');
      expect(phones, ['later', 'from laptop']);
      expect(await said(laptop.open['server']!), ['later', 'from laptop']);
    }, skip: needsCryptoLibrary);

    test('settles: nothing is said when nothing changes', () async {
      await say(phone.open['server']!, 'm', 1);
      phone.vaultItems = {'x'};
      laptop.vaultItems = {'y'};
      final (a, b) = await connect();
      await _until(() => a.gaveEverything && b.gaveEverything);
      await _until(() => phone.vaultItems.length == 2);
      await Future<void>.delayed(const Duration(milliseconds: 300));

      final heads = [
        await phone.open['server']!.syncHead(),
        await laptop.open['server']!.syncHead(),
      ];
      await a.shareVault();
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect([
        await phone.open['server']!.syncHead(),
        await laptop.open['server']!.syncHead(),
      ], heads);
    }, skip: needsCryptoLibrary);

    test('many changes to the devices at once are told as one', () async {
      final (_, b) = await connect();
      await _until(() => phone.learned.isNotEmpty);
      phone.learned.clear();
      for (var i = 0; i < 20; i++) {
        unawaited(b.sharePeers());
      }
      await Future<void>.delayed(const Duration(milliseconds: 200));
      // The one being sent when the others came, and one for them all.
      expect(phone.learned, hasLength(2));
    }, skip: needsCryptoLibrary);

    test('a server only one of them has is left alone', () async {
      phone.open['another'] = await store(inChannel: true);
      await say(phone.open['another']!, 'm', 1);
      final (a, b) = await connect();
      await _until(() => b.stage == DeviceSyncStage.upToDate);
      await _until(() => a.gaveEverything);
      expect(b.messages, 0);
      // It turns up there: the history follows.
      laptop.open['another'] = await store();
      await b.compareAgain();
      await _until(() => b.messages == 1);
    }, skip: needsCryptoLibrary);

    test('a device that keeps less takes less', () async {
      await say(phone.open['server']!, 'old', 1000);
      await say(phone.open['server']!, 'new', 5000);
      laptop.keepSince = DateTime.fromMillisecondsSinceEpoch(3000);
      final (_, b) = await connect();
      await _until(() => b.messages == 1);
      expect(await said(laptop.open['server']!), ['new']);
    }, skip: needsCryptoLibrary);

    test('a store closed under it does not end the conversation', () async {
      await say(phone.open['server']!, 'm', 1);
      final gone = laptop.open['gone'] = await store(inChannel: true);
      phone.open['gone'] = await store(inChannel: true);
      await say(phone.open['gone']!, 'm', 1);
      gone.dispose();
      final (a, b) = await connect();
      await _until(() => b.messages == 1);
      await _until(() => a.gaveEverything);
      expect(b.isAdmitted, isTrue);
    }, skip: needsCryptoLibrary);

    test('a store restored from an older copy is read from the start, and '
        'only once', () async {
      final path = '${dir.path}/phone.db';
      var phonesStore = phone.open['server'] = await store(
        inChannel: true,
        path: path,
      );
      await say(phonesStore, 'm0', 1);
      await say(phonesStore, 'm1', 2);
      // A backup of the file, as a device backup would take it.
      phonesStore.dispose();
      final backup = File(path).copySync('$path.backup');
      phonesStore = phone.open['server'] = await store(path: path);
      for (var i = 2; i < 10; i++) {
        await say(phonesStore, 'm$i', i + 1);
      }
      final progress = <(int, int)>[];
      void watch(DeviceSyncSession s) => progress.add((s.done, s.total));
      final (a, b) = await connect(onChanged: watch);
      await _until(() => b.messages == 10, 'the first copy');
      await a.close();
      await b.close();
      // What they still had under way in the store, before its file goes.
      await Future<void>.delayed(const Duration(milliseconds: 100));

      // The phone goes back to the backup, then says new things under
      // positions the laptop has already read past.
      phonesStore.dispose();
      for (final extra in ['-wal', '-shm']) {
        final file = File('$path$extra');
        if (file.existsSync()) file.deleteSync();
      }
      backup.copySync(path);
      phonesStore = phone.open['server'] = await store(path: path);
      for (var i = 0; i < 3; i++) {
        await say(phonesStore, 'n$i', 100 + i);
      }
      final id = await phonesStore.syncStoreId();
      final mine = laptop.open['server']!;
      expect(
        await mine.syncReceived(phone.key.publicKey, id),
        greaterThan(await phonesStore.syncHead()),
      );

      progress.clear();
      final (_, again) = await connect(onChanged: watch);
      await _until(() => again.stage == DeviceSyncStage.upToDate);
      await _until(() => again.messages == 3, 'what the phone said since');
      expect(await said(mine), hasLength(13));
      // The position settles at the phone's head, which still moves while the
      // phone takes in what it lost, so it is not read again.
      await _until(
        () async =>
            await mine.syncReceived(phone.key.publicKey, id) ==
            await phonesStore.syncHead(),
        'the position to reach the head',
      );
      expect(progress, isNotEmpty);
      expect(progress.every((p) => p.$1 >= 0 && p.$1 <= p.$2), isTrue);
    }, skip: needsCryptoLibrary);

    test('positions forgotten in the middle of a pull: everything still '
        'comes in, in the same pull', () async {
      final phones = phone.open['server']!;
      // More than one step (2000 entries each).
      for (var i = 0; i < 2100; i++) {
        await say(phones, 'm$i', i);
      }
      final mine = laptop.open['server']!;
      DeviceSyncSession? laptops;
      int? doneBeforeThird;
      final spy = laptop.instead['server'] = _Spy(mine)
        ..beforeApply = (n) async {
          // As accepting a contact's changed key does, under the second step.
          if (n == 2) await mine.syncRestart();
          // Still the same pull, not the next round: its progress went on.
          if (n == 3) doneBeforeThird = laptops?.done;
        };
      final progress = <(int, int)>[];
      final (_, b) = await connect(
        onChanged: (s) {
          if (!s.link.dialed) laptops = s;
          progress.add((s.done, s.total));
        },
      );
      await _until(() => b.stage == DeviceSyncStage.upToDate, 'the pull');
      expect(await said(mine), hasLength(2100));
      expect(spy.applies, greaterThan(2));
      expect(doneBeforeThird, greaterThan(0));
      expect(
        await mine.syncReceived(
          phone.key.publicKey,
          await phones.syncStoreId(),
        ),
        await phones.syncHead(),
      );
      expect(progress.every((p) => p.$1 >= 0 && p.$1 <= p.$2), isTrue);
    }, skip: needsCryptoLibrary);

    test('a peer whose position never moves is given up after a few '
        'restarts', () async {
      for (var i = 0; i < 30; i++) {
        await say(phone.open['server']!, 'm$i', i);
      }
      final restless = laptop.instead['server'] = _Restless();
      final progress = <(int, int)>[];
      final (_, b) = await connect(
        onChanged: (s) => progress.add((s.done, s.total)),
      );
      await _until(() => b.stage == DeviceSyncStage.upToDate, 'the pull');
      await Future<void>.delayed(const Duration(milliseconds: 300));
      // Each round is the first step, then each restart and the one too many
      // (the announcements may start a second round); and it stops.
      final applies = restless.applies;
      expect(applies % (2 + DeviceSyncSession.maxRestarts), 0);
      expect(
        applies,
        lessThanOrEqualTo(3 * (2 + DeviceSyncSession.maxRestarts)),
      );
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(restless.applies, applies);
      expect(progress.every((p) => p.$1 >= 0 && p.$1 <= p.$2), isTrue);
    }, skip: needsCryptoLibrary);

    test('what was passed over comes in when the other devices are compared '
        'with again', () async {
      await say(phone.open['server']!, 'old', 1000);
      await say(phone.open['server']!, 'new', 5000);
      laptop.keepSince = DateTime.fromMillisecondsSinceEpoch(3000);
      final (_, b) = await connect();
      await _until(() => b.messages == 1);
      await _until(() => b.stage == DeviceSyncStage.upToDate);
      expect(await said(laptop.open['server']!), ['new']);

      // As accepting a changed key does: the positions are forgotten, and the
      // connected devices are asked again.
      laptop.keepSince = null;
      await laptop.open['server']!.syncRestart();
      await b.compareAgain();
      await _until(() => b.messages == 2, 'the message passed over');
      expect(await said(laptop.open['server']!), ['new', 'old']);
    }, skip: needsCryptoLibrary);

    test('carries on after the connection is lost', () async {
      for (var i = 0; i < 50; i++) {
        await say(phone.open['server']!, 'm$i', i);
      }
      final (a, b) = await connect();
      await _until(() => b.messages == 50);
      await a.close();
      await say(phone.open['server']!, 'while apart', 100);
      final (_, again) = await connect();
      await _until(() => again.messages == 1);
      expect(await said(laptop.open['server']!), hasLength(51));
    }, skip: needsCryptoLibrary);
  });
}
