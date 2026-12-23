import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/models/server_profile.dart';
import '../../../core/storage/app_prefs.dart';
import '../../../core/theme/theme_controller.dart';
import '../../chat/controllers/message_janitor.dart';
import '../../security/controllers/device_setup_controller.dart';
import '../../servers/controllers/server_removal.dart';
import '../../servers/controllers/servers_controller.dart';
import '../models/vault.dart';
import 'identity_controller.dart';
import 'vault_follower.dart';
import 'vault_sync.dart';

/// Something the person's vault says that would erase messages here. Every
/// device of theirs can write the vault, a stolen one too, so it is only ever
/// a question: nothing goes until the person says so on this device.
@immutable
sealed class VaultQuestion {
  const VaultQuestion(this.at);

  /// When it was said, by the vault. A no holds for that time, and whatever is
  /// said later is asked about again.
  final int at;

  /// Whether [other] asks the person the same, whenever it was said.
  bool isSameAs(VaultQuestion other);
}

/// [server] was removed on another of the person's devices.
class RemoveHereToo extends VaultQuestion {
  const RemoveHereToo(this.server, super.at);

  final ServerProfile server;

  @override
  bool isSameAs(VaultQuestion other) =>
      other is RemoveHereToo && other.server.id == server.id;
}

/// "Keep messages for" was set to [days] on another of the person's devices,
/// which is less than this one keeps.
class KeepLessHereToo extends VaultQuestion {
  const KeepLessHereToo(this.days, super.at);

  final int days;

  @override
  bool isSameAs(VaultQuestion other) =>
      other is KeepLessHereToo && other.days == days;
}

/// What the person said no to on this device, by when it was said.
@immutable
class VaultDeclines {
  const VaultDeclines({this.removals = const {}, this.keepDaysAt});

  /// By account id.
  final Map<String, int> removals;
  final int? keepDaysAt;
}

/// Remembers the person's answers of no, on this device only: the vault stays
/// as it is, so a device they did remove a server from does not get it back.
final vaultAnswersProvider = NotifierProvider<VaultAnswers, VaultDeclines>(
  VaultAnswers.new,
);

class VaultAnswers extends Notifier<VaultDeclines> {
  @override
  VaultDeclines build() {
    final prefs = ref.read(appPrefsProvider);
    return VaultDeclines(
      removals: prefs.declinedRemovals,
      keepDaysAt: prefs.declinedKeepDaysAt,
    );
  }

  void decline(VaultQuestion question) => _save(switch (question) {
    RemoveHereToo(:final server, :final at) => VaultDeclines(
      removals: {...state.removals, server.id: at},
      keepDaysAt: state.keepDaysAt,
    ),
    KeepLessHereToo(:final at) => VaultDeclines(
      removals: state.removals,
      keepDaysAt: at,
    ),
  });

  /// The server was removed here, or added again: there is nothing to have
  /// said no to any more.
  void forgetServer(String serverId) {
    if (!state.removals.containsKey(serverId)) return;
    _save(
      VaultDeclines(
        removals: {...state.removals}..remove(serverId),
        keepDaysAt: state.keepDaysAt,
      ),
    );
  }

  void forgetAll() => _save(const VaultDeclines());

  void _save(VaultDeclines declines) {
    state = declines;
    final prefs = ref.read(appPrefsProvider);
    prefs.setDeclinedRemovals(declines.removals);
    prefs.setDeclinedKeepDaysAt(declines.keepDaysAt);
  }
}

/// The servers listed here whose removal on another device waits for the
/// person's answer. It follows from the vault and the list, so it is still
/// there after a restart, and gone once the person adds the server again
/// elsewhere.
final removalsToAnswerProvider = FutureProvider<List<RemoveHereToo>>((
  ref,
) async {
  final vault = ref.watch(vaultProvider);
  final servers = ref.watch(serversControllerProvider);
  final declined = ref.watch(vaultAnswersProvider).removals;
  // The account of an older build's entry follows from the root.
  if (await ref.watch(identityProvider.future) == null) return const [];
  final vaults = ref.read(vaultProvider.notifier);
  return [
    for (final server in servers)
      if (vault.servers['${server.host}:${server.port}'] case final there?)
        if (there.removed &&
            there.updatedAtMs > (declined[server.id] ?? 0) &&
            // The person is removing it right here.
            !isBeingRemoved(server.id) &&
            // The same address may be another account by now (a reinstalled
            // server): what the vault says of that one is not for this one.
            await vaults.isEntryOf(there, server.id))
          RemoveHereToo(server, there.updatedAtMs),
  ];
});

/// Whether [there], the vault's `chat.keep_days`, would have this device keep
/// messages for less long than [here] (null for ever), and so erase some.
bool keepsLess(VaultSetting there, int? here) {
  final days = there.value;
  return there.updatedAtMs > VaultSetting.unknownTime &&
      days is int &&
      isValidKeepDays(days) &&
      (here == null || days < here);
}

/// Whether this device holds any message, on any of its servers: whether a
/// shorter "Keep messages for" could erase anything here. A device with none
/// (just paired, or just set up with the recovery words) takes the vault's
/// shorter time without a question. A store that cannot be opened counts as
/// holding some, so the person is asked.
Future<bool> holdsMessages(
  T Function<T>(ProviderListenable<T> provider) read,
) async {
  for (final server in read(serversControllerProvider)) {
    try {
      final engine = await read(cryptoEngineProvider(server.id).future);
      if (await engine.hasMessages()) return true;
    } on Object catch (e) {
      debugPrint('vault: ${server.host} keeps its own messages: $e');
      return true;
    }
  }
  return false;
}

/// Takes the vault's "Keep messages for" over without a question, for a device
/// just paired that holds no messages of its own to erase ([holdsMessages]). A
/// device that holds some is asked as usual. Not recorded as a choice made
/// here: its newer time would have the devices that said no ask again. Only a
/// valid value the person chose is taken.
Future<void> takeKeepDaysUnasked(
  T Function<T>(ProviderListenable<T> provider) read,
  Vault vault,
) async {
  final there = vault.settings[VaultFollower.keepDays];
  if (there == null || !keepsLess(there, read(keepMessagesProvider))) return;
  if (await holdsMessages(read)) return;
  await read(vaultFollowerProvider).takeKeepDays(there.value! as int);
}

/// The shorter "Keep messages for" of another device that would wait for the
/// person's answer, or null. It is asked ([vaultQuestionsProvider]) only on a
/// device that [holdsMessages]; one with none takes it ([VaultFollower]).
final keepDaysToAnswerProvider = Provider<KeepLessHereToo?>((ref) {
  final there = ref.watch(
    vaultProvider.select((vault) => vault.settings[VaultFollower.keepDays]),
  );
  final here = ref.watch(keepMessagesProvider);
  final declinedAt = ref.watch(vaultAnswersProvider).keepDaysAt ?? 0;
  if (there == null || !keepsLess(there, here)) return null;
  return there.updatedAtMs > declinedAt
      ? KeepLessHereToo(there.value! as int, there.updatedAtMs)
      : null;
});

/// Everything that waits for an answer, in the order it is asked
/// (`VaultQuestions`).
final vaultQuestionsProvider = FutureProvider<List<VaultQuestion>>((ref) async {
  final keepDays = ref.watch(keepDaysToAnswerProvider);
  final removals = await ref.watch(removalsToAnswerProvider.future);
  // Nothing to lose here: the follower takes it instead.
  final asked = keepDays != null && await holdsMessages(ref.read)
      ? keepDays
      : null;
  return [...removals, ?asked];
});

/// Does what the person answered to [question]: [yes] erases, no keeps this
/// device as it is. Nothing happens when it is no longer a question. [read] is
/// a container's, because whatever asked may be gone by now.
Future<void> answerVaultQuestion(
  T Function<T>(ProviderListenable<T> provider) read,
  VaultQuestion question, {
  required bool yes,
}) async {
  final waiting = await read(vaultQuestionsProvider.future);
  final current = waiting.where(question.isSameAs).firstOrNull;
  if (current == null) return;
  if (!yes) {
    read(vaultAnswersProvider.notifier).decline(current);
    return;
  }
  switch (current) {
    case RemoveHereToo(:final server):
      await removeServer(read, server, ServerRemoval.followed);
    case KeepLessHereToo(:final days):
      await read(vaultFollowerProvider).followKeepDays(days);
  }
}
