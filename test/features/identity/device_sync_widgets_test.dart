// What the person sees of their devices keeping each other the same: the
// pairing question, how far a transfer is, what a device's row says, and
// where a server is removed from.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raindrop_client/core/models/server_profile.dart';
import 'package:raindrop_client/core/storage/app_prefs.dart';
import 'package:raindrop_client/core/storage/identity_store.dart';
import 'package:raindrop_client/core/theme/theme_controller.dart';
import 'package:raindrop_client/features/identity/controllers/app_lock.dart';
import 'package:raindrop_client/features/identity/controllers/device_sync.dart';
import 'package:raindrop_client/features/identity/controllers/device_sync_session.dart';
import 'package:raindrop_client/features/identity/controllers/identity_controller.dart';
import 'package:raindrop_client/features/identity/controllers/lost_device.dart';
import 'package:raindrop_client/features/identity/controllers/vault_follower.dart';
import 'package:raindrop_client/features/identity/controllers/vault_sync.dart';
import 'package:raindrop_client/features/identity/models/sync_peers.dart';
import 'package:raindrop_client/features/identity/models/vault.dart';
import 'package:raindrop_client/features/identity/widgets/device_sync_widgets.dart';
import 'package:raindrop_client/features/identity/widgets/identity_settings_section.dart';
import 'package:raindrop_client/features/servers/controllers/server_removal.dart';
import 'package:raindrop_client/features/servers/controllers/servers_controller.dart';
import 'package:raindrop_client/features/servers/controllers/session_controller.dart';
import 'package:raindrop_client/features/voice/controllers/voice_call_controller.dart';
import 'package:raindrop_client/features/servers/widgets/remove_server.dart';
import 'package:shared_preferences/shared_preferences.dart';

Uint8List _key(int n) => Uint8List(32)..fillRange(0, 32, n);

/// Connections are shown under the key they proved.
Map<String, ConnectedDevice> _by(List<ConnectedDevice> devices) => {
  for (final device in devices) base64.encode(device.publicKey): device,
};

ConnectedDevice _connected(
  DeviceSyncStage stage, {
  int done = 0,
  int total = 0,
  int messages = 0,
  int key = 2,
  String? number,
  String name = 'Laptop',
}) => ConnectedDevice(
  installId: 'laptop',
  deviceName: name,
  publicKey: _key(key),
  stage: stage,
  checkNumber: number,
  done: done,
  total: total,
  messages: messages,
);

/// A controller that only says what a test gives it.
class _Sync extends DeviceSyncController {
  _Sync(this.initial);

  final DeviceSyncState initial;
  int searches = 0;
  final approvals = <ConnectedDevice>[];
  final forgotten = <String?>[];
  int startedOver = 0;

  /// What [approve] answers.
  bool approves = true;

  @override
  DeviceSyncState build() => initial;

  @override
  void startSearching() => searches++;

  @override
  void stopSearching() => searches--;

  @override
  Future<bool> approve(ConnectedDevice device) async {
    approvals.add(device);
    return approves;
  }

  @override
  Future<void> forget(String? installId) async => forgotten.add(installId);

  @override
  Future<void> startOver() async {
    startedOver++;
    // As the real one: nobody is approved, and what was connected is gone.
    state = state.copyWith(approved: const {}, connected: const {});
  }

  void say(DeviceSyncState next) => state = next;
}

/// The system's question, answered when a test says so.
class _Lock extends AppLock {
  final answer = Completer<bool>();

  @override
  bool build() => true;

  @override
  Future<UnlockMethod> method() async => UnlockMethod.system;

  @override
  Future<bool> unlockWithSystem(String reason) => answer.future;
}

/// No device was reported lost.
class _NotLost extends LostDeviceController {
  @override
  LostDevicePending? build() => null;
}

class _Identity extends IdentityController {
  @override
  Future<ClientIdentity?> build() async =>
      ClientIdentity(root: _key(1), recoverySeed: _key(2));
}

class _Vault extends VaultController {
  _Vault(this.vault);

  final Vault vault;

  @override
  Vault build() => vault;
}

/// Marks anything removed, and has nobody to write to.
class _MarkingVault extends VaultController {
  _MarkingVault(this.vault);

  final Vault vault;

  @override
  Vault build() => vault;

  @override
  Future<bool> markServerRemoved(
    String key, {
    required String accountId,
  }) async => true;
}

class _Follower implements VaultFollower {
  @override
  void pushSoon() {}

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnsupportedError('${invocation.memberName}');
}

const _home = ServerProfile(
  id: 'home',
  host: 'one.example',
  port: 5001,
  displayName: 'Home',
);

class _Servers extends ServersController {
  @override
  List<ServerProfile> build() => const [_home];

  @override
  Future<void> remove(String serverId, {bool hide = true}) async =>
      state = const [];
}

class _SignedOut extends ServerSessionController {
  @override
  Future<ServerSession?> build(String arg) async => null;

  @override
  Future<void> logout({bool forgetDevice = false}) async {}
}

class _NoCall extends VoiceCallController {
  @override
  VoiceCallState build() => const VoiceCallState();
}

SyncPeer _peer(String id, int key, {String? name, List<int> via = const []}) =>
    SyncPeer(
      installId: id,
      publicKey: _key(key),
      deviceName: name ?? 'The $id',
      approvedAtMs: 1,
      introducedBy: [for (final n in via) _key(n)],
    );

Map<String, SyncPeer> _approved(List<SyncPeer> peers) => {
  for (final peer in peers) peer.installId: peer,
};

const _laptop = VaultDevice(
  installId: 'laptop',
  name: 'Laptop',
  platform: 'macos',
  updatedAtMs: 1,
);

Future<void> _pump(
  WidgetTester tester,
  Widget child, {
  _Sync? sync,
  Size size = const Size(360, 640),
  List<Override> overrides = const [],
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        deviceSyncProvider.overrideWith(
          () => sync ?? _Sync(const DeviceSyncState()),
        ),
        ...overrides,
      ],
      child: MaterialApp(home: Scaffold(body: child)),
    ),
  );
}

void main() {
  testWidgets('pairing offers the history, and says what it means', (
    tester,
  ) async {
    ({bool history})? answer;
    await _pump(
      tester,
      Builder(
        builder: (context) => TextButton(
          onPressed: () async => answer = await askToPair(context, 'Laptop'),
          child: const Text('open'),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.textContaining('your past and new messages'), findsOneWidget);
    await tester.ensureVisible(find.byType(CheckboxListTile));
    await tester.tap(find.byType(CheckboxListTile));
    await tester.pump();
    expect(find.textContaining('your past'), findsNothing);
    await tester.tap(find.text('Pair'));
    await tester.pumpAndSettle();
    expect(answer, (history: false));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a history arriving is shown until it is here', (tester) async {
    final sync = _Sync(
      DeviceSyncState(
        arriving: 'laptop',
        approved: {
          'laptop': SyncPeer(
            installId: 'laptop',
            publicKey: _key(2),
            deviceName: 'Laptop',
            approvedAtMs: 1,
          ),
        },
      ),
    );
    await _pump(
      tester,
      const HistoryArriving(child: Text('the chat')),
      sync: sync,
    );
    await tester.pump();
    expect(find.textContaining('Looking for "Laptop"'), findsOneWidget);

    // It takes long: the person hears why that may be.
    await tester.pump(HistoryTransferDialog.patience);
    await tester.pump();
    expect(find.textContaining('Guest and office networks'), findsOneWidget);

    void now(ConnectedDevice device) =>
        sync.say(sync.state.copyWith(connected: _by([device])));
    now(_connected(DeviceSyncStage.copying, done: 30, total: 120));
    await tester.pump();
    await tester.pump();
    expect(find.text('25%'), findsOneWidget);

    now(_connected(DeviceSyncStage.upToDate, messages: 1234));
    await tester.pump();
    await tester.pump();
    expect(find.text('Your messages are here'), findsOneWidget);
    expect(find.textContaining('1,234 messages'), findsOneWidget);
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(sync.state.arriving, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a device is approved by the number both show', (tester) async {
    final sync = _Sync(const DeviceSyncState());
    await _pump(
      tester,
      const PairedDeviceTile(device: _laptop, icon: Icons.computer),
      sync: sync,
    );
    expect(find.textContaining('Does not share its messages'), findsOneWidget);
    await tester.tap(find.text('Sync…'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(sync.searches, 1);
    expect(find.text('Looking for it…'), findsOneWidget);
    expect(find.text('It shows the same'), findsNothing);

    // Found, and not yet a number to rely on: nothing to compare or agree to.
    sync.say(
      DeviceSyncState(
        connected: _by([_connected(DeviceSyncStage.waitingHere)]),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(find.text('Looking for it…'), findsOneWidget);
    expect(find.textContaining(RegExp(r'\d')), findsNothing);
    expect(find.text('It shows the same'), findsNothing);

    const number = '42161 46860 97397 15464';
    sync.say(
      DeviceSyncState(
        connected: _by([
          _connected(DeviceSyncStage.waitingHere, number: number),
        ]),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(find.text(number), findsOneWidget);
    expect(find.text('It shows the same'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(sync.searches, 0, reason: 'it stops looking');
    expect(sync.approvals, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the number follows the connection, and the key it was made with '
      'is what is approved', (tester) async {
    final sync = _Sync(const DeviceSyncState());
    final lock = _Lock();
    await _pump(
      tester,
      const PairedDeviceTile(device: _laptop, icon: Icons.computer),
      sync: sync,
      overrides: [
        appLockProvider.overrideWith(() => lock),
        lostDeviceProvider.overrideWith(_NotLost.new),
      ],
    );
    await tester.tap(find.text('Sync…'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    Future<void> now(ConnectedDevice? device) async {
      sync.say(DeviceSyncState(connected: _by([?device])));
      await tester.pump();
      await tester.pump();
    }

    await now(_connected(DeviceSyncStage.waitingHere, number: '11111', key: 3));
    expect(find.text('11111'), findsOneWidget);
    // The connection is lost, with its number.
    await now(null);
    expect(find.text('11111'), findsNothing);
    expect(find.text('Looking for it…'), findsOneWidget);
    expect(find.text('It shows the same'), findsNothing);

    await now(_connected(DeviceSyncStage.waitingHere, number: '22222', key: 3));
    expect(find.text('11111'), findsNothing);
    expect(find.text('22222'), findsOneWidget);
    await tester.ensureVisible(find.text('It shows the same'));
    await tester.tap(find.text('It shows the same'));
    await tester.pump();
    // Another comes while the person unlocks: it is not the one they compared.
    await now(_connected(DeviceSyncStage.waitingHere, number: '33333', key: 3));
    expect(sync.approvals, isEmpty);
    lock.answer.complete(true);
    await tester.pumpAndSettle();
    expect(sync.approvals.single.publicKey, _key(3));
    expect(sync.approvals.single.checkNumber, '22222');
    expect(find.byType(AlertDialog), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the row of an approved device stays its own, whatever else says '
      'it is that device', (tester) async {
    final sync = _Sync(
      DeviceSyncState(
        approved: _approved([_peer('laptop', 2)]),
        connected: _by([
          _connected(DeviceSyncStage.copying, key: 9, done: 1, total: 4),
        ]),
      ),
    );
    await _pump(
      tester,
      const PairedDeviceTile(device: _laptop, icon: Icons.computer),
      sync: sync,
    );
    // Somebody else with the root, saying it is the laptop, is only somebody
    // asking: the laptop may have started again, or it is not the laptop.
    expect(find.textContaining('Copying'), findsNothing);
    expect(find.textContaining('with a new key, and asking'), findsOneWidget);
    expect(find.text('Sync…'), findsOneWidget);

    sync.say(
      sync.state.copyWith(
        connected: _by([
          _connected(DeviceSyncStage.copying, key: 9, done: 1, total: 4),
          _connected(DeviceSyncStage.upToDate),
        ]),
      ),
    );
    await tester.pump();
    expect(
      find.textContaining('Connected. Both hold the same'),
      findsOneWidget,
    );
    expect(find.text('Sync…'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  group('a device approved here that', () {
    const number = '42161 46860 97397 15464';
    const startAgain = 'Start again on this device';

    Future<_Sync> open(WidgetTester tester, DeviceSyncState state) async {
      final sync = _Sync(
        state.copyWith(approved: _approved([_peer('laptop', 2)])),
      );
      await _pump(
        tester,
        const PairedDeviceTile(device: _laptop, icon: Icons.computer),
        sync: sync,
        overrides: [
          vaultProvider.overrideWith(
            () => _Vault(const Vault().withDevice(_laptop)),
          ),
          lostDeviceProvider.overrideWith(_NotLost.new),
          appLockProvider.overrideWith(() => _Lock()..answer.complete(true)),
        ],
      );
      await tester.tap(find.text('Sync…'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      return sync;
    }

    testWidgets('does not approve this one yet shows the number to compare', (
      tester,
    ) async {
      final sync = await open(
        tester,
        DeviceSyncState(
          connected: _by([
            _connected(DeviceSyncStage.waitingThere, number: number),
          ]),
        ),
      );
      expect(find.text(number), findsOneWidget);
      // It is for the other device to say so.
      expect(find.text('It shows the same'), findsNothing);
      expect(find.text(startAgain), findsNothing);

      sync.say(
        sync.state.copyWith(
          connected: _by([_connected(DeviceSyncStage.upToDate)]),
        ),
      );
      await tester.pump();
      expect(find.text(number), findsNothing);
      expect(find.textContaining('keep each other the same now'), findsOne);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('Sync…'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('turns this one away says so, and how to come back', (
      tester,
    ) async {
      final sync = await open(
        tester,
        DeviceSyncState(turnedAwayBy: {base64.encode(_key(2))}),
      );
      expect(find.textContaining('Does not let this device in.'), findsOne);
      expect(find.textContaining('does not let this device in:'), findsOne);
      // At once: there is nothing to wait for.
      await tester.tap(find.text(startAgain));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(
        find.textContaining('It stops syncing with "Laptop" until'),
        findsOneWidget,
      );
      await tester.tap(find.text('Start again').last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(sync.startedOver, 1);
      expect(find.text('Looking for it…'), findsOneWidget);

      // The laptop sees a new device under the same name, and both a number.
      sync.say(
        sync.state.copyWith(
          connected: _by([
            _connected(DeviceSyncStage.waitingHere, number: number),
          ]),
        ),
      );
      await tester.pump();
      expect(find.text(number), findsOneWidget);
      expect(find.text('It shows the same'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('comes with a new key is approved by its number', (
      tester,
    ) async {
      final sync = await open(
        tester,
        DeviceSyncState(
          connected: _by([
            _connected(DeviceSyncStage.waitingHere, key: 9, number: number),
          ]),
        ),
      );
      expect(find.textContaining('This is a new key for "Laptop"'), findsOne);
      await tester.ensureVisible(find.text('It shows the same'));
      await tester.tap(find.text('It shows the same'));
      await tester.pumpAndSettle();
      expect(sync.approvals.single.publicKey, _key(9));
      expect(tester.takeException(), isNull);
    });

    testWidgets('is here while another key says it is that one stops it', (
      tester,
    ) async {
      final sync = await open(
        tester,
        DeviceSyncState(
          connected: _by([
            _connected(DeviceSyncStage.waitingHere, key: 9, number: number),
          ]),
        ),
      );
      sync.say(
        sync.state.copyWith(
          connected: _by([
            _connected(DeviceSyncStage.waitingHere, key: 9, number: number),
            _connected(DeviceSyncStage.upToDate),
          ]),
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(find.textContaining('Another device also says'), findsOneWidget);
      expect(find.text('It shows the same'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    test('has a row that says how things stand', () {
      String say({bool newKey = false, bool turnsAway = false}) => describeSync(
        approved: true,
        connected: null,
        lastSynced: DateTime(2026, 12, 19),
        now: DateTime(2026, 12, 19, 1),
        newKey: newKey,
        turnsAway: turnsAway,
      );
      expect(say(), startsWith('Last the same'));
      expect(say(turnsAway: true), startsWith('Does not let this device in'));
      expect(say(newKey: true, turnsAway: true), contains('a new key'));
    });
  });

  testWidgets('a device that is let in again is not lost any more', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = AppPrefs(await SharedPreferences.getInstance());
    await prefs.setLostDevicePendingJson(
      const LostDevicePending(
        installId: 'laptop',
        previousAuthenticatorId: '',
        servers: {'home'},
      ).toJson(),
    );
    await _pump(
      tester,
      const PairedDeviceTile(device: _laptop, icon: Icons.computer),
      sync: _Sync(
        DeviceSyncState(
          removed: const {'laptop'},
          connected: _by([
            _connected(DeviceSyncStage.waitingHere, number: '11111'),
          ]),
        ),
      ),
      overrides: [
        appPrefsProvider.overrideWithValue(prefs),
        appLockProvider.overrideWith(() => _Lock()..answer.complete(true)),
      ],
    );
    expect(prefs.lostDevicePendingJson, isNotNull);
    await tester.tap(find.text('Sync…'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.ensureVisible(find.text('It shows the same'));
    await tester.tap(find.text('It shows the same'));
    await tester.pumpAndSettle();
    expect(prefs.lostDevicePendingJson, isNull);
    expect(tester.takeException(), isNull);
  });

  group('approving a device', () {
    const number = '42161 46860 97397 15464';

    Future<_Sync> open(
      WidgetTester tester, {
      List<ConnectedDevice> connected = const [],
    }) async {
      final sync = _Sync(DeviceSyncState(connected: _by(connected)));
      await _pump(
        tester,
        const PairedDeviceTile(device: _laptop, icon: Icons.computer),
        sync: sync,
        overrides: [
          appLockProvider.overrideWith(() => _Lock()..answer.complete(true)),
        ],
      );
      await tester.tap(find.text('Sync…'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      return sync;
    }

    Future<void> now(
      WidgetTester tester,
      _Sync sync,
      List<ConnectedDevice> devices,
    ) async {
      sync.say(sync.state.copyWith(connected: _by(devices)));
      await tester.pump();
      await tester.pump();
    }

    const another =
        'Another device also says that it is "Laptop". Do not go on: make new '
        'recovery words, and find out which device has your old ones.';

    ConnectedDevice shows(int key, String? shown) =>
        _connected(DeviceSyncStage.waitingHere, key: key, number: shown);

    void expectStopped(WidgetTester tester) {
      expect(find.text(another), findsOneWidget);
      expect(find.textContaining(RegExp(r'\d')), findsNothing);
      expect(find.text('It shows the same'), findsNothing);
      expect(find.text('Close'), findsOneWidget);
      expect(find.text('Cancel'), findsNothing);
    }

    testWidgets('keeps to the first key and follows its reconnections', (
      tester,
    ) async {
      final sync = await open(tester);
      await now(tester, sync, [shows(3, '11111')]);
      expect(find.text('11111'), findsOneWidget);
      // The same key again, over a new connection: a new number.
      await now(tester, sync, []);
      await now(tester, sync, [shows(3, '22222')]);
      expect(find.text('22222'), findsOneWidget);
      expect(find.text('It shows the same'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('stops when a second key says the same, and stays stopped', (
      tester,
    ) async {
      final sync = await open(tester);
      await now(tester, sync, [shows(3, '11111')]);
      await now(tester, sync, [shows(3, '11111'), shows(4, null)]);
      expectStopped(tester);
      // Not even once the second has gone, or the first shows another number.
      await now(tester, sync, [shows(3, '33333')]);
      expectStopped(tester);
      await now(tester, sync, []);
      expectStopped(tester);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(sync.approvals, isEmpty);

      // Opening it again starts anew.
      await now(tester, sync, [shows(4, '44444')]);
      await tester.tap(find.text('Sync…'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('44444'), findsOneWidget);
      expect(find.text(another), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('stops when the second key came first, with no number', (
      tester,
    ) async {
      final sync = await open(tester, connected: [shows(4, null)]);
      await now(tester, sync, [shows(4, null), shows(3, number)]);
      expectStopped(tester);
      expect(tester.takeException(), isNull);
    });

    testWidgets('says why when the device cannot be approved', (tester) async {
      final sync = await open(tester);
      sync.approves = false;
      await now(tester, sync, [shows(3, number)]);
      await tester.ensureVisible(find.text('It shows the same'));
      await tester.tap(find.text('It shows the same'));
      await tester.pumpAndSettle();
      expect(sync.approvals, hasLength(1));
      expect(
        find.text(
          'This device was removed before, so it is not let in again. On '
          '"Laptop", choose Sync… and then Start again on this device.',
        ),
        findsOneWidget,
      );
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.text('It shows the same'), findsNothing);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  group('a device that cannot be found', () {
    const notFound =
        'Not found? If one of the two was removed from your devices before, '
        'it has to start again with a new key. Do this on the one that was '
        'removed.';
    const startAgain = 'Start again on this device';
    const removedHere =
        'You removed "Laptop" before, or another device of yours did. On '
        '"Laptop", choose Sync… and then Start again on this device.';

    Future<_Sync> open(
      WidgetTester tester,
      DeviceSyncState state, {
      Vault? vault,
    }) async {
      final sync = _Sync(state);
      await _pump(
        tester,
        const PairedDeviceTile(device: _laptop, icon: Icons.computer),
        sync: sync,
        overrides: [
          vaultProvider.overrideWith(
            () => _Vault(vault ?? const Vault().withDevice(_laptop)),
          ),
        ],
      );
      await tester.tap(find.text('Sync…'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      return sync;
    }

    // The spinner never settles.
    Future<void> settle(WidgetTester tester) async {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }

    testWidgets('offers a new start after ten seconds, and not before', (
      tester,
    ) async {
      await open(tester, const DeviceSyncState());
      expect(find.text('Looking for it…'), findsOneWidget);
      await tester.pump(const Duration(seconds: 9));
      expect(find.text(notFound), findsNothing);
      expect(find.text(startAgain), findsNothing);
      await tester.pump(const Duration(seconds: 1));
      expect(find.text(notFound), findsOneWidget);
      expect(find.text(startAgain), findsOneWidget);
      expect(find.text('Looking for it…'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('says nothing of it when a number is there, or the device is '
        'found', (tester) async {
      final sync = await open(tester, const DeviceSyncState());
      await tester.pump(const Duration(seconds: 10));
      expect(find.text(startAgain), findsOneWidget);
      // Found, with its number: no more.
      sync.say(
        sync.state.copyWith(
          connected: _by([
            _connected(DeviceSyncStage.waitingHere, number: '11111'),
          ]),
        ),
      );
      await tester.pump();
      expect(find.text('11111'), findsOneWidget);
      expect(find.text(startAgain), findsNothing);
      expect(find.text(notFound), findsNothing);
      // Found, number still to come: also not.
      sync.say(
        sync.state.copyWith(
          connected: _by([_connected(DeviceSyncStage.greeting)]),
        ),
      );
      await tester.pump();
      expect(find.text(startAgain), findsNothing);
      expect(find.text(notFound), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('is not said when the system will not let it look', (
      tester,
    ) async {
      await open(tester, const DeviceSyncState(unavailable: true));
      await tester.pump(const Duration(seconds: 10));
      expect(find.text(startAgain), findsNothing);
      expect(find.text(notFound), findsNothing);
    });

    testWidgets('asks first, then starts again and goes on looking', (
      tester,
    ) async {
      final sync = await open(tester, const DeviceSyncState());
      await tester.pump(const Duration(seconds: 10));
      await tester.ensureVisible(find.text(startAgain));
      await tester.tap(find.text(startAgain));
      await settle(tester);
      expect(find.text('Start again on this device?'), findsOneWidget);
      expect(
        find.text(
          'Your other devices have to approve this one again, by comparing '
          'the number. Your messages and servers stay.',
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('Cancel').last);
      await settle(tester);
      expect(sync.startedOver, 0);
      expect(find.text(startAgain), findsOneWidget);

      await tester.tap(find.text(startAgain));
      await settle(tester);
      await tester.tap(find.text('Start again').last);
      await tester.pump();
      await tester.pump();
      expect(sync.startedOver, 1);
      // Looking again, with the new key: the wait starts over.
      expect(find.text('Looking for it…'), findsOneWidget);
      expect(find.text(startAgain), findsNothing);
      await tester.pump(const Duration(seconds: 10));
      expect(find.text(startAgain), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('says whom it stops syncing with', (tester) async {
      final vault = const Vault()
          .withDevice(_laptop)
          .withDevice(
            const VaultDevice(
              installId: 'tablet',
              name: 'Tablet',
              platform: 'ios',
              updatedAtMs: 1,
            ),
          );
      await open(
        tester,
        DeviceSyncState(
          approved: _approved([_peer('tablet', 5), _peer('phone', 6)]),
        ),
        vault: vault,
      );
      await tester.pump(const Duration(seconds: 10));
      await tester.ensureVisible(find.text(startAgain));
      await tester.tap(find.text(startAgain));
      await settle(tester);
      expect(
        find.textContaining(
          'It stops syncing with "Tablet" and "The phone" until they approve '
          'it again.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('says at once, where it was removed, what to do there', (
      tester,
    ) async {
      final sync = await open(
        tester,
        const DeviceSyncState(removed: {'laptop'}),
      );
      expect(find.text(removedHere), findsOneWidget);
      expect(find.text(notFound), findsNothing);
      // The one to start again is the removed device, not this one.
      expect(find.text(startAgain), findsNothing);
      // Unless each knows that of the other: one of them has to be able to.
      await tester.pump(const Duration(seconds: 10));
      expect(find.text(removedHere), findsOneWidget);
      expect(find.text(notFound), findsNothing);
      expect(
        find.text(
          'If it was this device that was removed, start again here instead.',
        ),
        findsOneWidget,
      );
      expect(find.text(startAgain), findsOneWidget);

      // One that connects is not banned, whatever the list says: it shows a
      // number, and is approved by it.
      sync.say(
        sync.state.copyWith(
          connected: _by([
            _connected(DeviceSyncStage.waitingHere, number: '22222'),
          ]),
        ),
      );
      await tester.pump();
      expect(find.text(removedHere), findsNothing);
      expect(find.text('22222'), findsOneWidget);
      expect(find.text('It shows the same'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('is not said of a device that was not removed', (tester) async {
      await open(tester, const DeviceSyncState(removed: {'somebody else'}));
      expect(find.textContaining('You removed'), findsNothing);
    });

    test(
      'a row says that the device was removed, until it is on the network',
      () {
        String say({
          bool approved = false,
          ConnectedDevice? connected,
          bool removed = true,
        }) => describeSync(
          approved: approved,
          connected: connected,
          lastSynced: null,
          now: DateTime(2026, 12, 19),
          removedBefore: removed,
        );
        expect(say(), 'Removed before. Choose Sync… to add it again.');
        expect(
          say(connected: _connected(DeviceSyncStage.waitingHere)),
          contains('asking to share'),
        );
        expect(
          say(removed: false),
          'Paired. Does not share its messages with this device',
        );
        expect(say(approved: true), 'Syncs when both are on the same network');
      },
    );

    testWidgets('the row of a removed device says so', (tester) async {
      await _pump(
        tester,
        const PairedDeviceTile(device: _laptop, icon: Icons.computer),
        sync: _Sync(const DeviceSyncState(removed: {'laptop'})),
      );
      expect(
        find.text('Removed before. Choose Sync… to add it again.'),
        findsOneWidget,
      );
      expect(find.text('Sync…'), findsOneWidget);
    });
  });

  group('a device that is approved and in no device list', () {
    /// Settings → Identity & devices, on the device with the id "me".
    Future<_Sync> show(WidgetTester tester, List<SyncPeer> peers) async {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      final prefs = AppPrefs(await SharedPreferences.getInstance());
      final sync = _Sync(DeviceSyncState(approved: _approved(peers)));
      await _pump(
        tester,
        const SingleChildScrollView(child: IdentitySettingsSection()),
        sync: sync,
        overrides: [
          appPrefsProvider.overrideWithValue(prefs),
          identityProvider.overrideWith(_Identity.new),
          installIdProvider.overrideWith((ref) => 'me'),
          vaultProvider.overrideWith(
            () => _Vault(
              const Vault()
                  .withDevice(_laptop)
                  .withDevice(
                    const VaultDevice(
                      installId: 'old',
                      name: 'Old phone',
                      platform: 'ios',
                      updatedAtMs: 1,
                      removed: true,
                    ),
                  ),
            ),
          ),
        ],
      );
      await tester.pump();
      return sync;
    }

    testWidgets('is shown, and only that', (tester) async {
      await show(tester, [
        _peer('laptop', 2),
        _peer('stranger', 3),
        _peer('old', 4),
        _peer('nameless', 5, name: ' '),
      ]);
      expect(find.byType(PairedDeviceTile), findsOneWidget);
      expect(find.byType(UnlistedDeviceTile), findsNWidgets(3));
      expect(find.text('The stranger'), findsOneWidget);
      expect(find.text('The old'), findsOneWidget);
      expect(find.text('Unnamed device'), findsOneWidget);
      expect(find.text('Not in your device list'), findsNWidgets(3));
      expect(tester.takeException(), isNull);
    });

    testWidgets('can be stopped, once the person is sure', (tester) async {
      final sync = await show(tester, [
        _peer('stranger', 3),
        _peer('laptop', 2, via: [3]),
        _peer('friend', 4),
      ]);
      final stop = find.descendant(
        of: find.widgetWithText(UnlistedDeviceTile, 'The stranger'),
        matching: find.text('Stop syncing'),
      );
      await tester.ensureVisible(stop);
      await tester.tap(stop);
      await tester.pumpAndSettle();
      expect(find.text('Stop syncing with "The stranger"?'), findsOneWidget);
      expect(
        find.textContaining(
          '"Laptop" was added through it and has to be paired again.',
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(sync.forgotten, isEmpty);

      await tester.tap(stop);
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('Stop syncing'),
        ),
      );
      await tester.pumpAndSettle();
      expect(sync.forgotten, ['stranger']);
      expect(tester.takeException(), isNull);
    });
  });

  test('what goes with a device is named in one sentence', () {
    final vault = const Vault().withDevice(_laptop);
    String? say(int others) => describeIntroduced(
      _approved([
        _peer('lost', 1),
        _peer('friend', 90),
        if (others > 0) _peer('laptop', 2, via: [1]),
        for (var i = 2; i <= others; i++) _peer('n$i', i + 1, via: [i]),
      ]),
      vault,
      'lost',
    );
    expect(say(0), isNull);
    expect(say(1), '"Laptop" was added through it and has to be paired again.');
    expect(
      say(2),
      '"Laptop" and "The n2" were added through it and have to be paired '
      'again.',
    );
    expect(say(4), contains('"Laptop", "The n2", "The n3" and "The n4" were'));
    expect(say(5), contains('"Laptop", "The n2", "The n3" and 2 others were'));
  });

  test('a device\'s row says how things stand', () {
    final now = DateTime(2026, 12, 19, 12);
    String say({
      bool approved = true,
      ConnectedDevice? connected,
      DateTime? lastSynced,
      bool unavailable = false,
    }) => describeSync(
      approved: approved,
      connected: connected,
      lastSynced: lastSynced,
      now: now,
      unavailable: unavailable,
    );
    expect(say(unavailable: true), localNetworkHelp);
    expect(say(), 'Syncs when both are on the same network');
    expect(
      say(lastSynced: now.subtract(const Duration(minutes: 5))),
      'Last the same as this device 5 min ago',
    );
    expect(
      say(lastSynced: DateTime(2026, 12, 1)),
      'Last the same as this device on Dec 1, 2026',
    );
    expect(
      say(connected: _connected(DeviceSyncStage.copying, done: 1, total: 4)),
      'Copying messages… 25%',
    );
    expect(
      say(connected: _connected(DeviceSyncStage.upToDate)),
      'Connected. Both hold the same',
    );
    expect(
      say(approved: false, connected: _connected(DeviceSyncStage.waitingHere)),
      contains('asking to share'),
    );
  });

  for (final (others, label, removal) in [
    (true, 'All my devices', ServerRemoval.everywhere),
    (true, 'Only this device', ServerRemoval.here),
    (false, 'Remove', ServerRemoval.here),
  ]) {
    testWidgets('removing a server: "$label"', (tester) async {
      ServerRemoval? answer;
      await _pump(
        tester,
        Builder(
          builder: (context) => TextButton(
            onPressed: () async => answer = await showDialog<ServerRemoval>(
              context: context,
              builder: (_) => RemoveServerDialog(
                serverName: 'Home',
                hasOtherDevices: others,
              ),
            ),
            child: const Text('open'),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('erases its messages on each'),
        others ? findsOneWidget : findsNothing,
      );
      expect(
        find.text('All my devices'),
        others ? findsOneWidget : findsNothing,
      );
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      expect(answer, removal);
      expect(tester.takeException(), isNull);
    });
  }

  for (final (label, told) in [
    ('All my devices', true),
    ('Only this device', false),
  ]) {
    testWidgets(
      'removing the only server: "$label" ${told ? 'says' : 'does '
                'not say'} that the other devices wait',
      (tester) async {
        await _pump(
          tester,
          Consumer(
            builder: (context, ref, _) => TextButton(
              onPressed: () => confirmRemoveServer(context, ref, _home),
              child: const Text('open'),
            ),
          ),
          overrides: [
            installIdProvider.overrideWith((ref) async => 'me'),
            vaultProvider.overrideWith(
              () => _MarkingVault(const Vault().withDevice(_laptop)),
            ),
            vaultFollowerProvider.overrideWithValue(_Follower()),
            serversControllerProvider.overrideWith(_Servers.new),
            serverSessionProvider.overrideWith(_SignedOut.new),
            voiceCallProvider.overrideWith(_NoCall.new),
          ],
        );
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
        expect(
          find.text(
            'Your other devices hear of this when they are next on the same '
            'network.',
          ),
          told ? findsOneWidget : findsNothing,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }
}
