import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/layout/layout_config.dart';
import '../../../core/layout/layout_controller.dart';
import '../../../core/storage/app_prefs.dart';
import '../../../core/theme/theme_controller.dart';
import '../../../core/theme/theme_definition.dart';
import '../../chat/controllers/message_janitor.dart';
import '../../chat/controllers/typing.dart';
import '../../servers/controllers/servers_controller.dart';
import '../../voice/controllers/member_media_controller.dart';
import '../../voice/models/member_media.dart';
import '../models/vault.dart';
import 'identity_controller.dart';
import 'vault_questions.dart';
import 'vault_sync.dart';

/// Makes this device what the person's vault says it is, and the vault what
/// they do here: the settings that are the same on all their devices, and the
/// servers' names. Watched once by the app's root.
///
/// It erases nothing by itself. What would, a server removed on another device
/// or messages kept for less long, waits for the person's answer here
/// ([vaultQuestionsProvider]).
///
/// | Setting | What |
/// |---|---|
/// | `theme.active` | The chosen theme's id |
/// | `theme.custom.<id>` | One of the person's own themes; null once deleted |
/// | `layout` | The main view's layout; null for the default one |
/// | `member.<server>/<user>` | How a member sounds and looks in calls |
/// | `chat.typing` | Whether others see that they are writing |
/// | `chat.keep_days` | How long messages are kept; null for ever |
///
/// `chat.keep_days` erases messages, so only a choice the person makes is ever
/// carried: never a value from before settings were recorded, which nobody
/// chose for all their devices (it is neither recorded nor followed at
/// [VaultSetting.unknownTime]). One that keeps messages for longer, or as long,
/// is followed; a shorter one is asked about ([keepDaysToAnswerProvider]), and
/// until the answer, and after a no, this device keeps its own. A device that
/// holds no messages yet ([holdsMessages]) has nothing to lose and takes it
/// without a question.
///
/// Devices, such as the microphone, and what the app does when it is not in
/// front are each device's own.
final vaultFollowerProvider = Provider<VaultFollower>((ref) {
  final follower = VaultFollower(ref);
  ref.onDispose(follower.dispose);
  return follower;
});

class VaultFollower {
  VaultFollower(this._ref) {
    _ref
      ..listen(activeThemeIdProvider, (_, _) => _changedHere())
      ..listen(themeCatalogProvider, (_, _) => _changedHere())
      ..listen(layoutConfigProvider, (_, _) => _changedHere())
      ..listen(memberAudioProvider, (_, _) => _changedHere())
      ..listen(sendTypingProvider, (_, _) => _changedHere())
      // At once: until it is recorded, a longer time chosen here looks like one
      // the vault would shorten.
      ..listen(keepMessagesProvider, (_, _) => unawaited(_serial(_record)))
      ..listen(vaultProvider, (_, _) => _changedThere())
      ..listen(identityProvider, (_, _) => _changedThere());
    _changedThere();
  }

  /// A slider is dragged through many values; only where it stops is worth
  /// telling the person's other devices.
  static const settled = Duration(seconds: 1);

  /// How long changes are gathered before the servers' copies are written.
  static const pushAfter = Duration(seconds: 5);

  static const _custom = 'theme.custom.';
  static const _member = 'member.';
  static const keepDays = 'chat.keep_days';

  final Ref _ref;
  Timer? _settling;
  Timer? _push;
  Future<void> _tail = Future.value();
  bool _disposed = false;

  /// What this device had when it was last level with the vault, by setting:
  /// whatever differs from it was changed here since.
  Map<String, String>? _level;

  void dispose() {
    _disposed = true;
    _settling?.cancel();
    _push?.cancel();
  }

  VaultController get _vault => _ref.read(vaultProvider.notifier);

  /// Every setting as it is on this device. What nobody chose is left out, so
  /// that a later build's new default still reaches this install.
  Map<String, Object?> _here() {
    final themeId = _ref.read(activeThemeIdProvider);
    final rules = _ref.read(layoutRulesProvider);
    final layout = _ref.read(layoutConfigProvider);
    final keep = _ref.read(keepMessagesProvider);
    return {
      if (themeId != kSystemThemeId) 'theme.active': themeId,
      for (final theme in _ref.read(themeCatalogProvider))
        if (!theme.isBuiltIn) '$_custom${theme.id}': theme.toJson(),
      if (layout != rules.defaults.normalize(rules)) 'layout': layout.toJson(),
      for (final entry in _ref.read(memberAudioProvider).entries)
        '$_member${entry.key}': entry.value.toJson(),
      if (!_ref.read(sendTypingProvider)) 'chat.typing': false,
      keepDays: ?keep,
    };
  }

  static Map<String, String> _written(Map<String, Object?> settings) => {
    for (final entry in settings.entries) entry.key: canonicalJson(entry.value),
  };

  // ── Changed on this device ──

  void _changedHere() {
    _settling?.cancel();
    _settling = Timer(settled, () => unawaited(_serial(_record)));
  }

  Future<void> _record() async {
    final level = _level;
    if (_disposed || level == null) return;
    final here = _here();
    final now = _written(here);
    final changed = {
      for (final name in {...level.keys, ...now.keys})
        if (now[name] != level[name]) name: here[name],
    };
    if (changed.isEmpty) return;
    _level = now;
    _vault.recordSettings(changed);
    pushSoon();
  }

  /// Writes the vault to the servers there is a session with, in a while.
  void pushSoon() {
    _push?.cancel();
    _push = Timer(pushAfter, () => unawaited(_vault.syncOpen()));
  }

  // ── Changed in the vault ──

  void _changedThere() => unawaited(_serial(_follow));

  Future<void> _serial(Future<void> Function() work) {
    final done = _tail.then((_) async {
      if (!_disposed) await work();
    });
    return _tail = done.catchError(
      (Object e) => debugPrint('vault: following it: $e'),
    );
  }

  Future<void> _follow() async {
    // Before there is an identity there is no vault to speak of.
    if (await _ref.read(identityProvider.future) == null || _disposed) return;
    final vault = _ref.read(vaultProvider);

    var level = _level;
    if (level == null) {
      // The first time since the app started: whatever the vault has no word
      // of is from before this was recorded.
      final here = _here();
      level = _level = _written(here);
      final unrecorded = {
        for (final entry in here.entries)
          // What a device keeps is deleted data: only a choice travels.
          if (entry.key != keepDays && !vault.settings.containsKey(entry.key))
            entry.key: entry.value,
      };
      if (unrecorded.isNotEmpty) {
        _vault.recordSettings(unrecorded, at: VaultSetting.unknownTime);
      }
    }
    final now = _written(_here());
    for (final entry in vault.settings.entries) {
      final name = entry.key;
      final there = entry.value.value;
      if (name == keepDays &&
          // Written by an older build, or by a device that never chose it.
          (entry.value.updatedAtMs <= VaultSetting.unknownTime ||
              // It would erase messages: the person is asked first, on a
              // device that has any to erase.
              (keepsLess(entry.value, _ref.read(keepMessagesProvider)) &&
                  await holdsMessages(_ref.read)))) {
        continue;
      }
      if (_disposed) return;
      if (now[name] != level[name]) continue; // Changed here meanwhile.
      if (now[name] == (there == null ? null : canonicalJson(there))) continue;
      await _take(name, there);
      if (_disposed) return;
    }

    await _followServers();
  }

  /// Makes the setting [name] here what it is [there].
  Future<void> _take(String name, Object? there) async {
    try {
      await _apply(name, there);
    } on Object catch (e) {
      // From a newer build, most likely.
      debugPrint('vault: setting $name: $e');
    }
    final level = _level;
    if (_disposed || level == null) return;
    // As it is here afterwards, which is not a change of the person's.
    final applied = _written(_here())[name];
    _level = {...level, name: ?applied};
    if (applied == null) _level!.remove(name);
  }

  /// The person said yes to the vault's shorter [days]. Not recorded as a
  /// choice made here: its newer time would have the devices that said no ask
  /// again.
  Future<void> followKeepDays(int days) => _serial(() async {
    if (_ref.read(vaultProvider).settings[keepDays]?.value != days) return;
    await _take(keepDays, days);
  });

  /// Takes the vault's [days] on a device that has no messages to lose (just
  /// paired: [holdsMessages]), without a question. Like [followKeepDays] it
  /// is not recorded as a choice made here, and it does not need the vault to
  /// hold the value yet.
  Future<void> takeKeepDays(int days) => _serial(() => _take(keepDays, days));

  Future<void> _apply(String name, Object? value) async {
    switch (name) {
      case 'theme.active':
        _ref
            .read(activeThemeIdProvider.notifier)
            .select(value as String? ?? kSystemThemeId);
      case 'layout':
        final rules = _ref.read(layoutRulesProvider);
        await _ref
            .read(layoutConfigProvider.notifier)
            .save(
              value == null ? rules.defaults : LayoutConfig.fromJson(value),
            );
      case 'chat.typing':
        _ref.read(sendTypingProvider.notifier).set(value as bool? ?? true);
      case keepDays:
        // A value out of range is not this device's to take: it keeps its own.
        // A value of another type fails the cast, as it always has.
        final days = value as int?;
        if (days == null || isValidKeepDays(days)) {
          await _ref.read(keepMessagesProvider.notifier).set(days);
        }
      case _ when name.startsWith(_custom):
        // Only the person's own themes: a shipped theme's id is never taken
        // from the vault, and a theme saying it is another id is ignored.
        final id = name.substring(_custom.length);
        final catalog = _ref.read(themeCatalogProvider.notifier);
        if (catalog.isBuiltInId(id)) return;
        if (value == null) {
          catalog.remove(id);
        } else {
          final theme = AppThemeDefinition.fromJson(
            (value as Map).cast<String, dynamic>(),
          );
          if (theme.isBuiltIn || theme.id != id) return;
          catalog.addOrUpdate(theme);
        }
      case _ when name.startsWith(_member):
        _ref
            .read(memberAudioProvider.notifier)
            .replace(
              name.substring(_member.length),
              value == null
                  ? const MemberMedia()
                  : MemberMedia.fromJson(
                      (value as Map).cast<String, dynamic>(),
                    ),
            );
    }
  }

  Future<void> _followServers() async {
    final vault = _ref.read(vaultProvider);
    for (final server in _ref.read(serversControllerProvider)) {
      final there = vault.servers['${server.host}:${server.port}'];
      // One removed elsewhere is asked about (`removalsToAnswerProvider`), and
      // what its entry says is not followed while this device keeps it.
      if (there == null || there.removed || _disposed) continue;
      // The same address may be another account by now (a reinstalled
      // server): what the vault says of that one is not for this one.
      if (!await _vault.isEntryOf(there, server.id) || _disposed) continue;
      if (there.displayName != server.displayName &&
          there.displayName.isNotEmpty) {
        _ref
            .read(serversControllerProvider.notifier)
            .rename(server.id, there.displayName);
      }
    }
  }
}
