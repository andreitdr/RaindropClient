import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/storage/identity_store.dart';
import '../../../core/theme/theme_controller.dart';
import '../../chat/controllers/message_janitor.dart';
import '../../servers/controllers/servers_controller.dart';
import '../../servers/controllers/session_controller.dart';
import '../models/identity_replacement.dart';
import '../models/vault.dart';
import 'cloud_backup.dart';
import 'device_sync.dart';
import 'identity_controller.dart';
import 'lost_device.dart';
import 'vault_follower.dart';
import 'vault_questions.dart';
import 'vault_sync.dart';

/// Replacing the person's identity after a device was stolen while unlocked:
/// what is in progress, or what came of it until the person has seen it, or
/// null.
///
/// [IdentityReplacementController.begin] makes the new identity this
/// device's. Each server is then seen to when its session next opens
/// (`ServerSessionController`, through `replaceIdentityOnServer`), so one
/// that cannot be reached now is done the moment it can.
final identityReplacementProvider =
    AsyncNotifierProvider<IdentityReplacementController, IdentityReplacement?>(
      IdentityReplacementController.new,
    );

/// There is no server on this device to replace the identity on, so nothing
/// was begun: it would have left the old one good everywhere while saying that
/// it was replaced.
class NoServerToReplaceOn implements Exception {
  const NoServerToReplaceOn();

  @override
  String toString() => 'There is no server on this device.';
}

class IdentityReplacementController
    extends AsyncNotifier<IdentityReplacement?> {
  static const _store = IdentityStore();

  /// The code the person typed, for each server to be tried with once. Never
  /// written down: it lapses.
  final _codes = <String, String>{};

  @override
  Future<IdentityReplacement?> build() async {
    final stored = await _store.replacement();
    if (stored == null) return null;
    try {
      return IdentityReplacement.decode(stored);
    } on Object catch (e) {
      debugPrint('identity replacement: could not read what was stored: $e');
      return null;
    }
  }

  /// Makes [next] the person's identity here and on every server in [vault]
  /// and on this device, approved by the old [words]. [code] is for accounts
  /// with an authenticator whose secret this device does not hold.
  ///
  /// Nothing can be taken back after this, so [next]'s words are already
  /// confirmed by now. Throws [NoServerToReplaceOn], with everything as it was,
  /// when there is no server to do it on.
  ///
  /// All of it happens with this device off the network: the stolen one may be
  /// connected to it, as a device of the person's.
  Future<void> begin({
    required String words,
    required ClientIdentity next,
    required List<String> backupCodes,
    Uint8List? oldRoot,
    Uint8List? oldAuthenticator,
    String? code,
    Vault vault = const Vault(),
  }) => ref.read(deviceSyncProvider.notifier).whileOff(() async {
    final vaults = ref.read(vaultProvider.notifier);
    // Before anything is written: a thief may have had every server taken off
    // this device.
    if (!vaults.hasServersWith(vault)) throw const NoServerToReplaceOn();

    // From here on no account id follows from the root any more, so each one
    // has to be written down.
    final known = await vaults.withAccountIds(
      (await vaults.current()).merge(vault),
      oldRoot,
    );
    await vaults.adoptServers(known.withRecovery(null, 0), next);

    final servers = ref.read(serversControllerProvider);
    // The last one may have been on its way off this device.
    if (servers.isEmpty) throw const NoServerToReplaceOn();

    // A copy of the old identity is no use to the person any more. The new
    // one is not put there by itself: the stolen device may be signed in to
    // the same Apple or Google account, and would be handed it.
    if (oldRoot != null) {
      await ref.read(cloudBackupProvider.notifier).deleteCopyOf(oldRoot);
    }

    await _save(
      IdentityReplacement(
        next: next,
        servers: {
          for (final server in servers) server.id: ReplacementStatus.pending,
        },
        words: [words],
        oldRoot: oldRoot,
        oldAuthenticator: oldAuthenticator,
        backupCodes: backupCodes,
      ),
    );
    await ref.read(identityProvider.notifier).replace(next);
    await ref.read(appPrefsProvider).recordIdentityReplaced(DateTime.now());

    // The person's other devices hold the old identity: each is paired again.
    await vaults.markRemoved(null);
    vaults.markAuthenticator(next.authenticatorSecret);
    // What the vault said until now may have been the thief's. The person goes
    // by what is on this device, and so do the devices they pair after this.
    await vaults.addListedAgain();
    ref.read(vaultAnswersProvider.notifier).forgetAll();
    if (ref.read(keepDaysToAnswerProvider) != null) {
      vaults.recordSettings({
        VaultFollower.keepDays: ref.read(keepMessagesProvider),
      });
    }

    for (final server in servers) {
      if (code != null && code.isNotEmpty) _codes[server.id] = code;
      _reopen(server.id);
    }
  });

  /// The replacement, when [serverId] still has to be seen to.
  Future<IdentityReplacement?> pendingOn(String serverId) async {
    final current = await future;
    return current != null && current.isPendingOn(serverId) ? current : null;
  }

  /// The replacement, when the new authenticator is still to be put on
  /// [serverId] with its backup codes.
  Future<IdentityReplacement?> unenrolledOn(String serverId) async {
    final current = await future;
    return current != null && current.isUnenrolledOn(serverId) ? current : null;
  }

  /// The new authenticator is on [serverId], or is no longer to be put there.
  Future<void> enrolled(String serverId) async {
    final current = await future;
    if (current == null || !current.isUnenrolledOn(serverId)) return;
    final left = current.withEnrolled(serverId);
    await _save(left.servers.isEmpty ? null : left);
  }

  /// The code the person gave for [serverId], if it has not been tried.
  String? takeCode(String serverId) => _codes.remove(serverId);

  /// [enrolled]: the new authenticator is on the server (or needs none).
  Future<void> record(
    String serverId,
    ReplacementStatus status, {
    bool enrolled = true,
  }) async {
    final current = await future;
    if (current == null || !current.servers.containsKey(serverId)) return;
    await _save(current.withStatus(serverId, status, enrolled: enrolled));
    if (status == ReplacementStatus.done) {
      ref.read(lostDeviceProvider.notifier).shutOut(serverId);
    }
  }

  /// Tries [serverId] again with [words], for one whose authority belongs to
  /// another set than the one typed before.
  Future<void> tryWords(String serverId, String words) async {
    final current = await future;
    if (current == null) return;
    await _save(current.withWords(serverId, words));
    _reopen(serverId);
  }

  /// Tries every server still pending again now.
  Future<void> retry() async {
    final current = await future;
    if (current == null) return;
    for (final server in ref.read(serversControllerProvider)) {
      if (current.isPendingOn(server.id)) _reopen(server.id);
    }
  }

  /// [serverId] was taken off this device.
  Future<void> forget(String serverId) async {
    final current = await future;
    if (current == null || !current.servers.containsKey(serverId)) return;
    final left = current.without(serverId);
    await _save(left.servers.isEmpty ? null : left);
  }

  /// The person has seen how it ended. Not while a server still lacks the
  /// new authenticator: the backup codes are kept for it.
  Future<void> dismiss() async {
    final current = await future;
    if (current != null && current.isFinished && current.unenrolled.isEmpty) {
      await _save(null);
    }
  }

  Future<void> _save(IdentityReplacement? replacement) async {
    await _store.saveReplacement(replacement?.encode());
    state = AsyncData(replacement);
  }

  void _reopen(String serverId) {
    ref.read(signInFailureProvider(serverId).notifier).state = null;
    ref.invalidate(serverSessionProvider(serverId));
  }
}
