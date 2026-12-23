// Pairing a device that is already in use: it is asked first, because the
// device that paired it then gets every message here. What the screen does
// around the question needs a network; what decides it is tested here.
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raindrop_client/core/layout/layout_controller.dart';
import 'package:raindrop_client/core/models/server_profile.dart';
import 'package:raindrop_client/core/storage/app_prefs.dart';
import 'package:raindrop_client/core/storage/identity_store.dart';
import 'package:raindrop_client/core/sync/peer_discovery.dart';
import 'package:raindrop_client/core/theme/theme_controller.dart';
import 'package:raindrop_client/features/chat/controllers/message_janitor.dart';
import 'package:raindrop_client/features/home/layout/main_layout.dart';
import 'package:raindrop_client/features/identity/controllers/app_lock.dart';
import 'package:raindrop_client/features/identity/controllers/device_sync.dart';
import 'package:raindrop_client/features/identity/controllers/identity_controller.dart';
import 'package:raindrop_client/features/identity/controllers/pairing.dart';
import 'package:raindrop_client/features/identity/controllers/pairing_adopt.dart';
import 'package:raindrop_client/features/identity/controllers/vault_follower.dart';
import 'package:raindrop_client/features/identity/models/sync_peers.dart';
import 'package:raindrop_client/features/identity/models/vault.dart';
import 'package:raindrop_client/features/servers/controllers/servers_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/crypto_library.dart';

Uint8List _filled(int value) => Uint8List(32)..fillRange(0, 32, value);

ClientIdentity _identity(int root) => ClientIdentity(
  root: _filled(root),
  recoverySeed: _filled(root + 1),
  recoveryRecipient: _filled(root + 2),
);

const _mine = ServerProfile(
  id: '0f8fad5b-d9cb-469f-a165-70867728950e',
  host: 'home.example',
  port: 5001,
  displayName: 'Home',
);

PairingPayload _payload(ClientIdentity identity) => PairingPayload(
  identity: identity,
  vault: Vault(
    servers: {
      'work.example:5001': VaultServer(
        host: 'work.example',
        port: 5001,
        displayName: 'Work',
        fingerprint: 'ab:cd',
        identityKey: _filled(9),
        updatedAtMs: 5,
        accountId: '1a2b3c4d-0000-4000-8000-000000000001',
      ),
    },
    settings: {VaultFollower.keepDays: const VaultSetting(30, 5)},
  ),
  sync: SyncInvitation(
    from: SyncPeer(
      installId: 'phone',
      publicKey: _filled(7),
      deviceName: 'the phone',
      approvedAtMs: 1,
    ),
    ticket: _filled(5),
    addresses: const [],
    port: 0,
    peers: const [],
  ),
);

class _Lock extends AppLock {
  @override
  bool build() => true;
}

class _Quiet implements PeerDiscovery {
  @override
  Stream<List<FoundPeer>> get peers => const Stream.empty();

  @override
  Future<void> start({
    required int port,
    required String tag,
    required Set<String> recognised,
  }) async {}

  @override
  Future<void> stop() async {}

  @override
  void dialled(String name, {required bool reached}) {}
}

/// Everything a pairing changes, written out so that two states compare.
class _Kept {
  const _Kept(
    this.root,
    this.vault,
    this.servers,
    this.keepDays,
    this.syncPeers,
  );

  final List<int>? root;
  final String vault;
  final List<String> servers;
  final int? keepDays;
  final String? syncPeers;

  List<Object?> get all => [root, vault, servers, keepDays, syncPeers];
}

void main() {
  late AppPrefs prefs;
  late ProviderContainer container;

  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadCryptoLibrary);

  Future<void> device({required bool inUse, int root = 1}) async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    prefs = AppPrefs(await SharedPreferences.getInstance());
    if (inUse) {
      await prefs.setServerProfilesJson([_mine.toJson()]);
      await prefs.setKeepMessagesDays(365);
      await const IdentityStore().write(_identity(root));
    }
    container = ProviderContainer(
      overrides: [
        appPrefsProvider.overrideWithValue(prefs),
        appLockProvider.overrideWith(_Lock.new),
        peerDiscoveryProvider.overrideWithValue(_Quiet()),
        layoutRulesProvider.overrideWithValue(mainLayoutRules),
        initialLayoutProvider.overrideWithValue(null),
        builtInThemesProvider.overrideWithValue(const []),
      ],
    );
    addTearDown(container.dispose);
    await container.read(identityProvider.future);
  }

  Future<_Kept> kept() async => _Kept(
    (await const IdentityStore().read())?.root,
    jsonEncode(prefs.identityVaultJson),
    [for (final s in container.read(serversControllerProvider)) s.id],
    container.read(keepMessagesProvider),
    await const IdentityStore().syncPeers(),
  );

  group('a device that has messages', () {
    test('is asked, and Cancel leaves it as it was', () async {
      await device(inUse: true);
      final before = await kept();
      var asked = 0;

      final taken = await takePairingPayload(
        container.read,
        _payload(_identity(40)),
        confirm: ({required sameRoot}) async {
          asked++;
          expect(sameRoot, isFalse);
          // Nothing has been touched while the question is open.
          expect((await kept()).all, before.all);
          return false;
        },
      );

      expect(asked, 1);
      expect(taken, isFalse);
      expect((await kept()).all, before.all);
      expect(before.root, _filled(1));
      expect(before.syncPeers, isNull);
    }, skip: needsCryptoLibrary);

    test('takes everything on once both are said to be theirs', () async {
      await device(inUse: true);

      final taken = await takePairingPayload(
        container.read,
        _payload(_identity(40)),
        confirm: ({required sameRoot}) async => true,
      );

      expect(taken, isTrue);
      final after = await kept();
      expect(after.root, _filled(40));
      expect(after.vault, contains('work.example'));
      expect(after.servers, hasLength(2));
      expect(after.syncPeers, isNotNull);
    }, skip: needsCryptoLibrary);

    test('is asked also with the identity it has, and told so', () async {
      await device(inUse: true);
      bool? same;

      await takePairingPayload(
        container.read,
        _payload(_identity(1)),
        confirm: ({required sameRoot}) async {
          same = sameRoot;
          return false;
        },
      );

      expect(same, isTrue);
      expect(ownDeviceMessage(sameRoot: true), isNot(contains('account')));
      expect(ownDeviceMessage(sameRoot: false), contains('account'));
    }, skip: needsCryptoLibrary);
  });

  test('a device with no server is not asked', () async {
    await device(inUse: false);

    final taken = await takePairingPayload(
      container.read,
      _payload(_identity(40)),
      confirm: ({required sameRoot}) async {
        fail('a device with nothing to give away has no question');
      },
    );

    expect(taken, isTrue);
    final after = await kept();
    expect(after.root, _filled(40));
    expect(after.servers, hasLength(1));
    // The time to keep messages is taken without asking, too.
    expect(after.keepDays, 30);
    expect(after.syncPeers, isNotNull);
  }, skip: needsCryptoLibrary);
}
