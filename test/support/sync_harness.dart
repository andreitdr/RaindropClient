// What the device sync tests share: the doubles, and `SyncHarness`, which
// holds one test's device, its stores and the network it is on. A test file
// makes one with `final h = SyncHarness()..register();` in its `main`.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fixnum/fixnum.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raindrop_client/core/crypto/crypto_engine.dart';
import 'package:raindrop_client/core/crypto/device_channel.dart';
import 'package:raindrop_client/core/crypto/identity_crypto.dart';
import 'package:raindrop_client/core/crypto/mls_crypto_engine.dart';
import 'package:raindrop_client/core/layout/layout_controller.dart';
import 'package:raindrop_client/core/layout/layout_store.dart';
import 'package:raindrop_client/core/models/server_profile.dart';
import 'package:raindrop_client/core/network/e2ee_api.dart';
import 'package:raindrop_client/core/network/grpc/protocol.dart' as pb;
import 'package:raindrop_client/core/network/raindrop_channel.dart';
import 'package:raindrop_client/core/network/users_api.dart';
import 'package:raindrop_client/core/storage/app_prefs.dart';
import 'package:raindrop_client/core/storage/cloud_backup_store.dart';
import 'package:raindrop_client/core/sync/peer_discovery.dart';
import 'package:raindrop_client/core/sync/sync_link.dart';
import 'package:raindrop_client/core/theme/theme_controller.dart';
import 'package:raindrop_client/core/theme/theme_definition.dart';
import 'package:raindrop_client/features/home/layout/main_layout.dart';
import 'package:raindrop_client/features/identity/controllers/app_lock.dart';
import 'package:raindrop_client/features/identity/controllers/cloud_backup.dart';
import 'package:raindrop_client/features/identity/controllers/device_sync.dart';
import 'package:raindrop_client/features/identity/controllers/device_sync_session.dart';
import 'package:raindrop_client/features/identity/controllers/vault_follower.dart';
import 'package:raindrop_client/features/identity/controllers/vault_questions.dart';
import 'package:raindrop_client/features/identity/models/vault.dart';
import 'package:raindrop_client/features/security/controllers/device_setup_controller.dart';
import 'package:raindrop_client/features/servers/controllers/session_controller.dart';
import 'package:raindrop_client/features/voice/controllers/voice_call_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'crypto_library.dart';
import 'fake_device.dart';
import 'held_keystore.dart';

const testAccount = 'a11ce000-0000-4000-8000-000000000001';
final _channel = groupIdForChannel('6f1c2d3e-4a5b-4c6d-8e7f-001122334455');

/// Where the person's copy of their identity is kept.
class FakeCloud implements CloudBackupStore {
  Uint8List? bytes;

  @override
  String get name => 'the test cloud';

  @override
  Future<bool> isEncrypted() async => true;

  @override
  Future<Uint8List?> read() async => bytes;

  @override
  Future<void> write(Uint8List value) async => bytes = value;

  @override
  Future<void> delete() async => bytes = null;
}

/// A server that keeps the person's sealed vault, as far as removing it needs.
class VaultApi implements E2eeApi {
  /// What the server holds; null for nothing yet.
  ({String lookupId, Uint8List vault})? held;

  /// When set, the server does not answer until this is completed.
  Completer<void>? silent;

  /// The vaults written to it, and how many servers had been left by then.
  final puts = <Uint8List>[];
  final leftAtPut = <int>[];

  @override
  Future<({String lookupId, Uint8List vault})?> getVault(String token) async {
    await silent?.future;
    return held;
  }

  @override
  Future<void> putVault(
    String token, {
    required String lookupId,
    required Uint8List sealedRoot,
    required Uint8List vault,
  }) async {
    puts.add(vault);
    leftAtPut.add(Sessions.forgotten.length);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnsupportedError('${invocation.memberName}');
}

/// An engine that only knows whose device it is.
class OwnDevice implements MlsCryptoEngine {
  OwnDevice(this.keys);

  final DeviceKeys keys;

  @override
  Future<DeviceKeys?> device() async => keys;

  @override
  void dispose() {}

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnsupportedError('${invocation.memberName}');
}

class _NoChannel implements RaindropChannel {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnsupportedError('${invocation.memberName}');
}

/// A session open to a server, with [api] as what it answers with.
class OpenSession extends ServerSession {
  OpenSession(ServerProfile profile, this.api)
    : super(
        profile: profile,
        client: _NoChannel(),
        token: 'token',
        currentUser: UserProfile(
          userId: 'user-1',
          username: 'andrei',
          state: 'active',
          createdAtUtc: DateTime.utc(2026),
        ),
      );

  final VaultApi api;

  @override
  E2eeApi get e2eeApi => api;
}

/// Nobody is signed in anywhere; what is asked of a session is kept.
class Sessions extends ServerSessionController {
  static final forgotten = <String>[];

  /// The servers there is an open session with, by id.
  static final open = <String, ServerSession>{};

  /// When set, a server's session is not known until this is completed.
  static Completer<ServerSession?>? hold;

  /// When set, leaving a server takes until this is completed.
  static Completer<void>? leaving;

  @override
  Future<ServerSession?> build(String arg) async =>
      open[arg] ?? await hold?.future;

  @override
  Future<void> logout({bool forgetDevice = false}) async {
    if (forgetDevice) forgotten.add(arg);
    await leaving?.future;
  }
}

class _NoCall extends VoiceCallController {
  @override
  VoiceCallState build() => const VoiceCallState();
}

class TestLock extends AppLock {
  @override
  bool build() => true;

  void unlock() => state = true;
}

/// A device of the person's that somebody else has now: it says what they like,
/// and keeps what it hears.
class StolenDevice extends FakeDevice {
  StolenDevice(super.name, super.key);

  final heard = <Vault>[];
  Vault says = const Vault();
  List<pb.SyncPeer> vouchesFor = const [];
  List<Uint8List> saysRemoved = const [];
  Map<String, int> saysRemovedDevices = const {};

  /// The lists of devices it was told.
  final lists = <pb.SyncPeers>[];

  /// The greetings it was given, each time.
  final greetings = <pb.SyncHello>[];

  @override
  Future<bool> admit(Uint8List peerKey, pb.SyncHello hello) {
    greetings.add(hello);
    return super.admit(peerKey, hello);
  }

  @override
  Future<pb.SyncPeers> peers() async => pb.SyncPeers(
    peers: vouchesFor,
    removedKeys: saysRemoved,
    removedDevices: [
      for (final MapEntry(key: id, value: at) in saysRemovedDevices.entries)
        pb.SyncRemovedDevice(installId: id, removedAtMs: Int64(at)),
    ],
  );

  @override
  Future<void> learnPeers(Uint8List peerKey, pb.SyncPeers peers) async =>
      lists.add(peers);

  @override
  Future<Uint8List> vault() async => says.toBytes();

  @override
  Future<bool> takeVault(Uint8List vault) async {
    heard.add(Vault.tryFromBytes(vault)!);
    return false;
  }
}

/// Whether [key] sorts before [other]: its connection is the one kept of two.
bool sortsFirst(Uint8List key, Uint8List other) {
  for (var i = 0; i < key.length; i++) {
    if (key[i] != other[i]) return key[i] < other[i];
  }
  return false;
}

Uint8List filled(int value, [int length = 32]) =>
    Uint8List(length)..fillRange(0, length, value);

/// Says who is on the network, and keeps what this device announced.
class FakeNetwork implements PeerDiscovery {
  final _peers = StreamController<List<FoundPeer>>.broadcast();
  int? port;
  String? tag;
  Set<String> recognised = const {};
  int starts = 0;

  /// What the controller said dialling each name came to, in order.
  final reports = <(String, bool)>[];

  /// What the system takes its time over, when it does.
  Future<void>? busy;

  void showsAll(List<FoundPeer> peers) => _peers.add(peers);

  @override
  void dialled(String name, {required bool reached}) =>
      reports.add((name, reached));

  void shows(int port) => _peers.add([
    FoundPeer(
      name: 'other',
      addresses: [InternetAddress.loopbackIPv4],
      port: port,
    ),
  ]);

  @override
  Stream<List<FoundPeer>> get peers => _peers.stream;

  @override
  Future<void> start({
    required int port,
    required String tag,
    required Set<String> recognised,
  }) async {
    starts++;
    this.port = port;
    this.tag = tag;
    this.recognised = recognised;
    await busy;
  }

  @override
  Future<void> stop() async {
    port = null;
    await busy;
  }
}

/// What the controller shows of the connection that says it is [id]: the keys
/// the connections are shown under are the proven ones.
ConnectedDevice? saying(ProviderContainer container, String id) => container
    .read(deviceSyncProvider)
    .connected
    .values
    .where((device) => device.installId == id)
    .firstOrNull;

Future<void> until(FutureOr<bool> Function() done, [String? what]) async {
  // Far longer than it takes, for a machine that is busy with other things.
  final deadline = DateTime.now().add(const Duration(seconds: 20));
  while (!await done()) {
    if (DateTime.now().isAfter(deadline)) fail('waited too long: $what');
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

/// One device of the person's, with another of theirs ([laptop]) beside it.
class SyncHarness {
  late Directory dir;
  late Uint8List root;
  late HeldKeystore keystore;
  late MlsCryptoEngine store;
  late FakeNetwork network;
  late AppPrefs prefs;
  late ProviderContainer container;
  // The shipped themes a device has; none unless a test says so.
  var shipped = const <AppThemeDefinition>[];
  late FakeCloud cloud;
  late FakeDevice laptop;
  final sessions = <DeviceSyncSession>[];
  var files = 0;
  // What dials, and what time it is for the back-off: tests replace both.
  Future<TcpSyncLink> Function(
    InternetAddress,
    int, {
    required Uint8List root,
    required Uint8List key,
  })
  dialler = TcpSyncLink.dial;
  var clockNow = DateTime.utc(2030);

  /// What every server's crypto engine is, when it is not [store].
  MlsCryptoEngine? rigged;

  Future<MlsCryptoEngine> newStore({bool inChannel = false}) async {
    final engine = await MlsCryptoEngine.open(
      path: '${dir.path}/${files++}.db',
      key: Uint8List(32)..fillRange(0, 32, 1),
    );
    if (inChannel) {
      await engine.createIdentity(
        userId: testAccount,
        deviceId: 'd0000000-0000-4000-8000-0000000000d1',
      );
      await engine.createGroup(_channel);
    }
    return engine;
  }

  Future<void> say(MlsCryptoEngine engine, String id, int at) async {
    final payload = Uint8List.fromList(utf8.encode('said $id'));
    await engine.rememberSent(
      groupId: _channel,
      messageId: id,
      sentAt: DateTime.fromMillisecondsSinceEpoch(at, isUtc: true),
      message: await engine.encrypt(_channel, payload),
      payload: payload,
    );
  }

  /// The device has been in use: its store holds a message, so a shorter
  /// "Keep messages for" from the vault is a question here (`holdsMessages`).
  Future<void> inUse() =>
      say(store, 'in use', DateTime.now().millisecondsSinceEpoch);

  Future<int> count(MlsCryptoEngine engine) async =>
      (await engine.cachedMessages(_channel, limit: 1000)).length;

  DeviceSyncController sync() => container.read(deviceSyncProvider.notifier);

  ProviderContainer newContainer() {
    final made = ProviderContainer(
      overrides: [
        appPrefsProvider.overrideWithValue(prefs),
        appLockProvider.overrideWith(TestLock.new),
        peerDiscoveryProvider.overrideWithValue(network),
        syncDiallerProvider.overrideWithValue(
          (address, port, {required root, required key}) =>
              dialler(address, port, root: root, key: key),
        ),
        syncClockProvider.overrideWithValue(() => clockNow),
        cloudBackupStoreProvider.overrideWithValue(cloud),
        cryptoEngineProvider.overrideWith((ref, id) => rigged ?? store),
        serverSessionProvider.overrideWith(Sessions.new),
        voiceCallProvider.overrideWith(_NoCall.new),
        builtInThemesProvider.overrideWithValue(shipped),
        layoutStoreProvider.overrideWithValue(LayoutStore(dir)),
        initialLayoutProvider.overrideWithValue(null),
        layoutRulesProvider.overrideWithValue(mainLayoutRules),
      ],
    );
    made.listen(deviceSyncProvider, (_, _) {});
    return made;
  }

  /// The app was closed, and is opened again with what it kept.
  Future<void> restarts() async {
    container.dispose();
    container = newContainer();
    container.read(vaultFollowerProvider);
    await Future<void>.delayed(const Duration(milliseconds: 200));
  }

  /// Where the stores' files would be, so that a server's can be deleted.
  void storesAreHere() => TestDefaultBinaryMessengerBinding
      .instance
      .defaultBinaryMessenger
      .setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (_) async => dir.path,
      );

  /// What this device asks the person before it erases it, in order.
  Future<List<String>> asked() async => [
    for (final question in await container.read(vaultQuestionsProvider.future))
      switch (question) {
        RemoveHereToo(:final server) => 'remove ${server.displayName}',
        KeepLessHereToo(:final days) => 'keep $days days',
      },
  ];

  /// The person's answer to the first of them.
  Future<void> answers({required bool yes}) async => answerVaultQuestion(
    container.read,
    (await container.read(vaultQuestionsProvider.future)).first,
    yes: yes,
  );

  /// Opens and closes what every test of a file needs.
  void register() {
    setUpAll(() async {
      TestWidgetsFlutterBinding.ensureInitialized();
      await loadCryptoLibrary();
    });

    setUp(() async {
      if (needsCryptoLibrary != null) return;
      // The app's own platform, rather than the phone `flutter test` claims.
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      dir = Directory.systemTemp.createTempSync('raindrop_sync');
      root = await IdentityCrypto.newRoot();
      keystore = HeldKeystore({
        'client.root': base64.encode(root),
        'client.recovery_seed': base64.encode(Uint8List(32)),
        'server.$testAccount.fingerprint': 'AA',
        'server.$testAccount.identity': base64.encode(Uint8List(65)),
      });
      SharedPreferences.setMockInitialValues({
        'servers.list': jsonEncode([
          const ServerProfile(
            id: testAccount,
            host: 'one.example',
            port: 5001,
            displayName: 'Home',
          ).toJson(),
        ]),
      });
      prefs = AppPrefs(await SharedPreferences.getInstance());
      store = await newStore(inChannel: true);
      network = FakeNetwork();
      dialler = TcpSyncLink.dial;
      clockNow = DateTime.utc(2030);
      laptop = FakeDevice('laptop', await SyncKey.generate());
      laptop.open[testAccount] = await newStore();
      cloud = FakeCloud();
      shipped = const [];
      container = newContainer();
    });

    tearDown(() async {
      Sessions.hold = null;
      Sessions.leaving = null;
      Sessions.open.clear();
      rigged = null;
      debugDefaultTargetPlatformOverride = null;
      if (needsCryptoLibrary != null) return;
      for (final session in sessions) {
        await session.close();
      }
      sessions.clear();
      container.dispose();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      store.dispose();
      for (final engine in laptop.open.values) {
        engine.dispose();
      }
      dir.deleteSync(recursive: true);
    });
  }

  DeviceSyncSession talks(FakeDevice device, TcpSyncLink link) {
    final session = DeviceSyncSession(
      link: link,
      host: device,
      announceInterval: const Duration(milliseconds: 50),
    );
    sessions.add(session);
    unawaited(session.run());
    return session;
  }

  /// [device] connects to where this device listens.
  Future<DeviceSyncSession> connects(FakeDevice device, [int? port]) async =>
      talks(
        device,
        await TcpSyncLink.dial(
          InternetAddress.loopbackIPv4,
          port ?? network.port!,
          root: root,
          key: device.key.secret,
        ),
      );

  Future<DeviceSyncSession> laptopConnects([int? port]) =>
      connects(laptop, port);

  Future<void> isCut(DeviceSyncSession session) => until(() async {
    try {
      await session.link.send(Uint8List(0));
      return false;
    } on SyncLinkClosed {
      return true;
    }
  }, 'the connection to end');

  /// The device called [name] as the person sees it, once it has a number.
  Future<ConnectedDevice> numberOf(String name) async {
    ConnectedDevice? shown() => saying(container, name);
    await until(() => shown()?.checkNumber != null, 'the number of $name');
    return shown()!;
  }

  /// The number shown at the other end of [session], once it has one: either
  /// end may be first.
  Future<String> numberAt(DeviceSyncSession session) async {
    await until(() => session.checkNumber != null, 'the number over there');
    return session.checkNumber!;
  }

  /// Both know each other, as after a pairing.
  Future<void> paired() async {
    final invitation = (await sync().invite())!;
    laptop
      ..approves(SyncKey(secret: Uint8List(0), publicKey: sync().ownKey!))
      ..ticketToShow = invitation.ticket;
  }
}
