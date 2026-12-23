import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../servers/controllers/servers_controller.dart';
import 'device_sync.dart';
import 'identity_controller.dart';
import 'pairing.dart';
import 'vault_questions.dart';
import 'vault_sync.dart';

/// Whether this device must be asked before it takes a pairing payload on: it
/// lists a server, so its store may hold messages, and the device that paired
/// it is let in to ask for every one of them (`DeviceSyncController.accept`).
/// A device with no server has nothing to give away.
///
/// Asked also when the payload's root is the one held now: that device then
/// has the person's identity already, but not necessarily this history.
bool pairingNeedsOwnDeviceCheck(
  T Function<T>(ProviderListenable<T> provider) read,
) => read(serversControllerProvider).isNotEmpty;

/// What [takePairingPayload] says to a device that has messages. [sameRoot]:
/// the payload holds the identity this device has, so no account changes hands.
String ownDeviceMessage({required bool sameRoot}) => sameRoot
    ? 'This device already has messages. The device it is being paired with '
          'gets all of them. Only go on if both are yours.'
    : 'This device already has messages. The device it is being paired with '
          'gets all of them, and takes over your account here. Only go on if '
          'both are yours.';

/// Takes on what the other device sent: its identity, its servers and the
/// right to ask this device for its history. Returns false, with nothing
/// changed, when this device has messages and [confirm] says no, or when it
/// says nothing could be asked any more (the screen was left). [confirm] is
/// told whether the identity is the same one, and is asked before anything
/// is taken on, so that no leaves the device exactly as it was.
Future<bool> takePairingPayload(
  T Function<T>(ProviderListenable<T> provider) read,
  PairingPayload payload, {
  required Future<bool> Function({required bool sameRoot}) confirm,
}) async {
  if (pairingNeedsOwnDeviceCheck(read)) {
    final now = await read(identityProvider.future);
    final sameRoot = now != null && listEquals(now.root, payload.identity.root);
    if (!await confirm(sameRoot: sameRoot)) return false;
  }
  // Before the payload's servers are adopted: a device with none has no
  // messages to erase, so what the person chose for keeping them is taken
  // without asking.
  await takeKeepDaysUnasked(read, payload.vault);
  await read(identityProvider.notifier).adopt(payload.identity);
  await read(vaultProvider.notifier)
      .adoptServers(payload.vault, payload.identity);
  // The history comes straight from the other device, once this one is
  // unlocked (`HistoryArriving`).
  if (payload.sync case final invitation?) {
    await read(deviceSyncProvider.notifier).accept(invitation);
  }
  return true;
}
