import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/models/server_profile.dart';
import '../../../core/storage/secure_store.dart';
import '../../identity/controllers/identity_replacement.dart';
import '../../identity/controllers/vault_questions.dart';
import '../../security/controllers/device_setup_controller.dart';
import '../../../core/theme/theme_controller.dart';

/// The list of servers this install has connected to, persisted locally.
/// Raindrop has no central directory, so this *is* the user's server list —
/// nothing here is fetched from anywhere.
final serversControllerProvider =
    NotifierProvider<ServersController, List<ServerProfile>>(
      ServersController.new,
    );

class ServersController extends Notifier<List<ServerProfile>> {
  /// Erasures under way, by account id. Opening a store waits for its one.
  final _erasing = <String, Future<void>>{};

  /// Accounts whose `remove` has not finished: a store opened meanwhile is
  /// still to be erased.
  final _removing = <String>{};

  @override
  List<ServerProfile> build() {
    final prefs = ref.read(appPrefsProvider);
    final servers = prefs.serverProfilesJson
        .map(ServerProfile.fromJson)
        .toList(growable: false);
    // A removal the last run did not finish. One that is listed again was
    // added back and its store has not been opened since (opening takes it
    // off the list): the old store is erased when it is opened (`finishErasure`),
    // not here, as a store this run made would be lost.
    final listed = {for (final s in servers) s.id};
    for (final id in prefs.serversToErase.difference(listed)) {
      _erasing[id] = Future(() => _erase(id));
    }
    return servers;
  }

  /// Completes once an erasure of [serverId] that is under way is over (at once
  /// when none is). Never throws.
  Future<void> erasureOf(String serverId) =>
      _erasing[serverId] ?? Future<void>.value();

  /// Called before [serverId]'s crypto store is opened: whatever an earlier
  /// removal left of it is erased first, so the old messages never come back
  /// under a server that was added again. Only the store's key and files
  /// are erased here: the pins and token may belong to the server added back.
  /// Throws when the key cannot be deleted, as the old store could then still
  /// be opened; with the key gone, `CryptoStores.open` deletes whatever file
  /// is left and makes a new key itself.
  Future<void> finishErasure(String serverId) async {
    await erasureOf(serverId);
    final prefs = ref.read(appPrefsProvider);
    if (!prefs.serversToErase.contains(serverId)) return;
    final stores = ref.read(cryptoStoresProvider);
    await stores.deleteKey(serverId);
    try {
      await stores.delete(serverId);
    } on Object catch (e) {
      debugPrint('servers: could not erase the store of $serverId: $e');
    }
  }

  /// Called once [serverId]'s store is open: nothing of an earlier removal is
  /// left in it, so it need not be erased again. Not while it is being removed.
  void storeOpened(String serverId) {
    if (_removing.contains(serverId) || _erasing.containsKey(serverId)) return;
    final prefs = ref.read(appPrefsProvider);
    if (prefs.serversToErase.contains(serverId)) {
      prefs.setServersToErase(prefs.serversToErase..remove(serverId));
    }
  }

  void add(ServerProfile server) {
    if (state.any((s) => s.id == server.id)) return;
    // Nothing is erased from here: the store's files and keys are named by the
    // account id, so a store opened before this call (as the connect flow
    // does) is the new server's. What an earlier removal left is erased where
    // a store is opened (`finishErasure`).
    state = [...state, server];
    _persist();
    // Adding a server back undoes having removed it from this device.
    final prefs = ref.read(appPrefsProvider);
    final hidden = prefs.hiddenServers;
    if (hidden.remove('${server.host}:${server.port}')) {
      prefs.setHiddenServers(hidden);
    }
  }

  void rename(String serverId, String displayName) {
    state = [
      for (final s in state)
        if (s.id == serverId) s.copyWith(displayName: displayName) else s,
    ];
    _persist();
  }

  /// Takes a server off this device. Entirely local, so it works whether or
  /// not the server can be reached: the account stays on the server, where
  /// only this person's paired devices or recovery words can sign in to it,
  /// and adding the server again arrives back at it.
  ///
  /// With [hide], the person's other devices keep it and it stays off this
  /// one; without, it is off all of them (`removeServer`).
  Future<void> remove(String serverId, {bool hide = true}) async {
    final prefs = ref.read(appPrefsProvider);
    for (final s in state) {
      if (hide && s.id == serverId) {
        // The vault still lists it for the person's other devices; this
        // keeps it from being put straight back on this one.
        prefs.setHiddenServers({...prefs.hiddenServers, '${s.host}:${s.port}'});
      }
    }
    // Before the list changes: if the app stops from here on, the next start
    // still knows what is left to erase.
    _removing.add(serverId);
    try {
      await prefs.setServersToErase({...prefs.serversToErase, serverId});
      state = state.where((s) => s.id != serverId).toList(growable: false);
      _persist();
      ref.read(vaultAnswersProvider.notifier).forgetServer(serverId);
      // Before the erasure is registered: an engine still loading waits for
      // `erasureOf`, so waiting for it here after that would wait for ever.
      await _closeEngine(serverId);
      await (_erasing[serverId] ??= _erase(serverId));
    } finally {
      _removing.remove(serverId);
    }
  }

  /// Closes the store if it is open or opening. Never throws.
  Future<void> _closeEngine(String serverId) async {
    final provider = cryptoEngineProvider(serverId);
    if (!ref.exists(provider)) return;
    try {
      (await ref.read(provider.future)).dispose();
    } on Object catch (e) {
      debugPrint('servers: could not close the store of $serverId: $e');
    }
    ref.invalidate(provider);
  }

  /// Erases what this device holds for [serverId]: decrypted messages, private
  /// keys, pins and the entry in an identity replacement. Each step is tried
  /// whatever happens to the others, and the account stays in
  /// `AppPrefs.serversToErase` until all of them worked, so the next start
  /// tries again. Never throws, and never waits for a store to open.
  Future<void> _erase(String serverId) async {
    var done = true;
    Future<void> step(String what, Future<void> Function() run) async {
      try {
        await run();
      } on Object catch (e) {
        done = false;
        debugPrint('servers: could not erase $what of $serverId: $e');
      }
    }

    final stores = ref.read(cryptoStoresProvider);
    // The key first: if the file then cannot be deleted, what is left is
    // unreadable without it.
    await step('store key', () => stores.deleteKey(serverId));
    await step('store', () => stores.delete(serverId));
    // What is left was made for the server if it was added back meanwhile.
    final back = state.any((s) => s.id == serverId);
    if (!back) {
      await step(
        'pins and token',
        () => const SecureStore().forgetServer(serverId),
      );
      await step(
        'identity replacement',
        () => ref.read(identityReplacementProvider.notifier).forget(serverId),
      );
    }
    if (done) {
      final prefs = ref.read(appPrefsProvider);
      await prefs.setServersToErase(prefs.serversToErase..remove(serverId));
    }
    unawaited(_erasing.remove(serverId));
  }

  void _persist() => ref
      .read(appPrefsProvider)
      .setServerProfilesJson(state.map((s) => s.toJson()).toList());
}

/// Which connected server the three-pane shell is currently showing.
final activeServerIdProvider =
    NotifierProvider<ActiveServerIdController, String?>(
      ActiveServerIdController.new,
    );

class ActiveServerIdController extends Notifier<String?> {
  @override
  String? build() {
    final servers = ref.watch(serversControllerProvider);
    final lastId = ref.read(appPrefsProvider).lastServerId;
    if (lastId != null && servers.any((s) => s.id == lastId)) return lastId;
    return servers.isEmpty ? null : servers.first.id;
  }

  void select(String serverId) {
    state = serverId;
    ref.read(appPrefsProvider).setLastServerId(serverId);
  }
}
