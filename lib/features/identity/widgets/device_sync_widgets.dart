import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../core/platform/platform_info.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/widgets/adaptive.dart';
import '../controllers/device_sync.dart';
import '../controllers/device_sync_session.dart';
import '../controllers/lost_device.dart';
import '../controllers/vault_sync.dart';
import '../models/sync_peers.dart';
import '../models/vault.dart';
import 'lock_gate.dart';

/// Asks whether to pair the device calling itself [deviceName], and whether it
/// gets the messages this one holds. Null for no.
Future<({bool history})?> askToPair(BuildContext context, String deviceName) =>
    showDialog<({bool history})>(
      context: context,
      builder: (_) => _PairDialog(deviceName: deviceName),
    );

class _PairDialog extends StatefulWidget {
  const _PairDialog({required this.deviceName});

  final String deviceName;

  @override
  State<_PairDialog> createState() => _PairDialogState();
}

class _PairDialogState extends State<_PairDialog> {
  bool _history = true;

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: Text('Pair "${widget.deviceName}"?'),
    content: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 420),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'It will be able to sign in to every server you are on, read '
            '${_history ? 'your past and new messages' : 'new messages'} and '
            'pair further devices. Only continue if this is your device and '
            'you are looking at the code on its screen.',
          ),
          const SizedBox(height: Gap.m),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            value: _history,
            onChanged: (value) => setState(() => _history = value ?? false),
            title: const Text('Copy my message history'),
            subtitle: const Text(
              'Straight to it over the network both are on. The two then stay '
              'the same whenever they meet.',
            ),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, (history: _history)),
        child: const Text('Pair'),
      ),
    ],
  );
}

/// On the device that paired another: its history going over. [known] are the
/// devices that were approved before, so the new one is the other.
Future<void> showHistoryGoing(
  BuildContext context, {
  required String deviceName,
  required Set<String> known,
}) => showDialog<void>(
  context: context,
  barrierDismissible: false,
  builder: (_) => _GoingDialog(deviceName: deviceName, known: known),
);

class _GoingDialog extends ConsumerWidget {
  const _GoingDialog({required this.deviceName, required this.known});

  final String deviceName;
  final Set<String> known;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sync = ref.watch(deviceSyncProvider);
    final device = [
      for (final id in sync.approved.keys)
        if (!known.contains(id)) ?sync.connectionOf(id),
    ].firstOrNull;
    return HistoryTransferDialog(
      title: device?.gaveEverything ?? false
          ? 'Your messages are copied'
          : 'Copying your messages',
      deviceName: deviceName,
      connected: device != null,
      done: device?.given ?? 0,
      total: device?.toGive ?? 0,
      finished: device?.gaveEverything ?? false,
      finishedText:
          '"$deviceName" now has everything this device has. The two stay the '
          'same whenever they are on one network.',
      onClose: () => Navigator.pop(context),
    );
  }
}

/// Shows [child], and over it, on a device that was just paired, its history
/// arriving.
class HistoryArriving extends ConsumerStatefulWidget {
  const HistoryArriving({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<HistoryArriving> createState() => _HistoryArrivingState();
}

class _HistoryArrivingState extends ConsumerState<HistoryArriving> {
  bool _shown = false;

  @override
  void initState() {
    super.initState();
    ref.listenManual(
      deviceSyncProvider.select((sync) => sync.arriving),
      (_, from) => _show(from),
      fireImmediately: true,
    );
  }

  void _show(String? from) {
    if (from == null || _shown) return;
    _shown = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _ArrivingDialog(from: from),
      );
      _shown = false;
      if (mounted) ref.read(deviceSyncProvider.notifier).stopWatching();
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _ArrivingDialog extends ConsumerWidget {
  const _ArrivingDialog({required this.from});

  final String from;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sync = ref.watch(deviceSyncProvider);
    final device = sync.connectionOf(from);
    final name = sync.approved[from]?.deviceName ?? 'your other device';
    final finished = device?.stage == DeviceSyncStage.upToDate;
    return HistoryTransferDialog(
      title: finished ? 'Your messages are here' : 'Copying your messages',
      deviceName: name,
      connected: device != null && device.stage != DeviceSyncStage.waitingThere,
      done: device?.done ?? 0,
      total: device?.total ?? 0,
      finished: finished,
      finishedText: switch (device?.messages ?? 0) {
        0 => 'This device has everything "$name" has.',
        1 => 'One message came over from "$name".',
        final count =>
          '${NumberFormat.decimalPattern().format(count)} messages came over '
              'from "$name".',
      },
      onClose: () => Navigator.pop(context),
    );
  }
}

/// How far a history transfer has got, on either side of it. Closing it
/// changes nothing: the copying goes on, now or the next time the two devices
/// meet.
class HistoryTransferDialog extends StatefulWidget {
  const HistoryTransferDialog({
    super.key,
    required this.title,
    required this.deviceName,
    required this.connected,
    required this.done,
    required this.total,
    required this.finished,
    required this.finishedText,
    required this.onClose,
  });

  final String title;
  final String deviceName;
  final bool connected;
  final int done;
  final int total;
  final bool finished;
  final String finishedText;
  final VoidCallback onClose;

  /// How long the two may take to meet before the person is told why they
  /// might not.
  static const patience = Duration(seconds: 15);

  @override
  State<HistoryTransferDialog> createState() => _HistoryTransferDialogState();
}

class _HistoryTransferDialogState extends State<HistoryTransferDialog> {
  late final Timer _patience;
  bool _waitedLong = false;

  @override
  void initState() {
    super.initState();
    _patience = Timer(
      HistoryTransferDialog.patience,
      () => setState(() => _waitedLong = true),
    );
  }

  @override
  void dispose() {
    _patience.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final fraction = widget.total > 0
        ? (widget.done / widget.total).clamp(0.0, 1.0)
        : null;
    final text = widget.finished
        ? widget.finishedText
        : widget.connected
        ? 'Keep Raindrop open on both devices. You can use it meanwhile.'
        : _waitedLong
        ? 'Not connected to "${widget.deviceName}" yet. Put both devices on '
              'the same Wi-Fi and keep Raindrop open on each. If they ask to '
              'use the local network, allow it. Guest and office networks may '
              'keep devices apart. Your messages copy by themselves the next '
              'time the two meet.'
        : 'Looking for "${widget.deviceName}". Keep both devices on the same '
              'Wi-Fi, with Raindrop open and unlocked.';
    return AlertDialog(
      scrollable: true,
      title: Text(widget.title),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(text),
            if (!widget.finished) ...[
              const SizedBox(height: Gap.l),
              LinearProgressIndicator(
                value: widget.connected ? fraction : null,
                semanticsLabel: 'Messages copied',
              ),
              if (widget.connected && fraction != null) ...[
                const SizedBox(height: Gap.s),
                Text(
                  '${(fraction * 100).floor()}%',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ],
          ],
        ),
      ),
      actions: [
        widget.finished
            ? FilledButton(onPressed: widget.onClose, child: const Text('Done'))
            : TextButton(onPressed: widget.onClose, child: const Text('Hide')),
      ],
    );
  }
}

/// One of the person's other devices in Identity & devices: whether it holds
/// the same as this one, and the way to let it.
class PairedDeviceTile extends ConsumerWidget {
  const PairedDeviceTile({super.key, required this.device, required this.icon});

  final VaultDevice device;
  final IconData icon;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sync = ref.watch(deviceSyncProvider);
    final approved = sync.approved.containsKey(device.installId);
    // An approved device by the key it was approved with; one that is not by
    // what is asking, which is only what it says.
    final asking = sync.connectedAs(device.installId).firstOrNull;
    final connected = approved ? sync.connectionOf(device.installId) : asking;
    final newKey = approved && connected == null && asking != null;
    final turnsAway = sync.turnsAway(device.installId);
    // Also for an approved one that does not approve this one: it has the number
    // to show, or this device has to start again.
    final settled =
        approved &&
        !newKey &&
        !turnsAway &&
        connected?.stage != DeviceSyncStage.waitingThere;
    return ListTile(
      leading: Icon(icon),
      title: Text(device.name),
      subtitle: Text(
        describeSync(
          approved: approved,
          connected: connected,
          lastSynced: sync.lastSynced[device.installId],
          now: DateTime.now(),
          unavailable: sync.unavailable,
          removedBefore: sync.wasRemoved(device.installId),
          newKey: newKey,
          turnsAway: turnsAway,
        ),
      ),
      trailing: settled
          ? null
          : TextButton(
              onPressed: () => showDialog<void>(
                context: context,
                builder: (_) => ApproveDeviceDialog(device: device),
              ),
              child: const Text('Sync…'),
            ),
    );
  }
}

/// The devices of [approved] that no entry of [vault] shows: the person sees
/// every device that gets their messages. [own] is this device's install id.
List<SyncPeer> unlistedPeers(
  Map<String, SyncPeer> approved,
  Vault vault, {
  required String? own,
}) {
  final listed = {
    for (final device in vault.activeDevices)
      if (device.installId != own) device.installId,
  };
  return [
    for (final peer in approved.values)
      if (!listed.contains(peer.installId)) peer,
  ];
}

/// A device this one syncs with that is not in the person's device list, and
/// the way to stop it.
class UnlistedDeviceTile extends ConsumerWidget {
  const UnlistedDeviceTile({super.key, required this.peer});

  final SyncPeer peer;

  @override
  Widget build(BuildContext context, WidgetRef ref) => ListTile(
    leading: const Icon(Icons.devices),
    title: Text(_nameOf(peer)),
    subtitle: const Text('Not in your device list'),
    trailing: TextButton(
      onPressed: () => _stop(context, ref),
      child: const Text('Stop syncing'),
    ),
  );

  Future<void> _stop(BuildContext context, WidgetRef ref) async {
    final others = describeIntroduced(
      ref.read(deviceSyncProvider).approved,
      ref.read(vaultProvider),
      peer.installId,
    );
    final confirmed = await showAdaptiveConfirm(
      context,
      title: 'Stop syncing with "${_nameOf(peer)}"?',
      message: [
        'Your devices no longer share messages with it. To sync with it '
            'again, pair it again.',
        ?others,
      ].join(' '),
      confirmLabel: 'Stop syncing',
      destructive: true,
    );
    if (!confirmed || !context.mounted) return;
    await ref.read(deviceSyncProvider.notifier).forget(peer.installId);
  }
}

String _nameOf(SyncPeer peer) =>
    peer.deviceName.trim().isEmpty ? 'Unnamed device' : peer.deviceName;

/// Which devices of [approved] this one also stops syncing with when the one
/// with [installId] is removed, by the names [vault] has for them. Null when
/// there are none.
String? describeIntroduced(
  Map<String, SyncPeer> approved,
  Vault vault,
  String installId,
) {
  final names = [
    for (final peer in introducedThrough(approved, installId))
      '"${vault.devices[peer.installId]?.name ?? _nameOf(peer)}"',
  ];
  if (names.isEmpty) return null;
  if (names.length == 1) {
    return '${names.single} was added through it and has to be paired again.';
  }
  final shown = names.length > 4 ? 3 : names.length - 1;
  final last = names.length > 4 ? '${names.length - shown} others' : names.last;
  return '${names.take(shown).join(', ')} and $last were added through it and '
      'have to be paired again.';
}

/// The names of [approved], as [vault] has them, to say whom this device stops
/// syncing with. Null when there are none.
String? describeStops(Map<String, SyncPeer> approved, Vault vault) {
  final names = [
    for (final peer in approved.values)
      '"${vault.devices[peer.installId]?.name ?? _nameOf(peer)}"',
  ];
  if (names.isEmpty) return null;
  final shown = names.length > 4 ? 3 : names.length - 1;
  final last = names.length > 4 ? '${names.length - shown} others' : names.last;
  final list = names.length == 1
      ? names.single
      : '${names.take(shown).join(', ')} and $last';
  return 'It stops syncing with $list until they approve it again.';
}

/// What to say of a paired device's messages. [unavailable] when the system does
/// not let this one look for others. [removedBefore] when this device knows it
/// was removed (see [DeviceSyncState.wasRemoved]). Of an approved device that is
/// not connected: [newKey] when something says it is that device under a key
/// that is not approved, [turnsAway] when it does not let this one in
/// ([DeviceSyncState.turnsAway]).
String describeSync({
  required bool approved,
  required ConnectedDevice? connected,
  required DateTime? lastSynced,
  required DateTime now,
  bool unavailable = false,
  bool removedBefore = false,
  bool newKey = false,
  bool turnsAway = false,
}) {
  if (!approved) {
    // Only while it is not on the network: one that is, and asks, is a device to
    // approve by its number, whatever happened before.
    if (connected == null && removedBefore) {
      return 'Removed before. Choose Sync… to add it again.';
    }
    return connected == null
        ? 'Paired. Does not share its messages with this device'
        : 'On this network, and asking to share messages with this device';
  }
  switch (connected?.stage) {
    case DeviceSyncStage.upToDate:
      return 'Connected. Both hold the same';
    case DeviceSyncStage.copying:
      final total = connected!.total;
      return total == 0
          ? 'Copying messages…'
          : 'Copying messages… ${connected.done * 100 ~/ total}%';
    case DeviceSyncStage.waitingThere:
      return 'Connected. Choose Sync on that device too';
    case DeviceSyncStage.greeting || DeviceSyncStage.waitingHere || null:
      if (newKey) {
        return 'On this network with a new key, and asking to share messages '
            'with this device';
      }
      if (turnsAway) {
        return 'Does not let this device in. Choose Sync… to be added again.';
      }
      if (unavailable) return localNetworkHelp;
      return lastSynced == null
          ? 'Syncs when both are on the same network'
          : 'Last the same as this device ${_ago(lastSynced, now)}';
  }
}

String _ago(DateTime then, DateTime now) {
  final passed = now.difference(then);
  if (passed.inMinutes < 1) return 'just now';
  if (passed.inMinutes < 60) return '${passed.inMinutes} min ago';
  if (passed.inHours < 24) return '${passed.inHours} h ago';
  return 'on ${DateFormat.yMMMd().format(then)}';
}

/// Lets a device that was not paired from here share messages with this one.
/// It may have been paired before devices could, or have joined with the
/// recovery words, which somebody else may have: so the person checks that
/// the device found is theirs by comparing a number on both screens.
///
/// For a device that is approved here already it is the other half of that: the
/// number to compare while that one approves this one, or, when it turns this one
/// away, the way to start again.
class ApproveDeviceDialog extends ConsumerStatefulWidget {
  const ApproveDeviceDialog({super.key, required this.device});

  final VaultDevice device;

  /// How long it looks before it says what to do when nothing is found.
  static const patience = Duration(seconds: 10);

  @override
  ConsumerState<ApproveDeviceDialog> createState() =>
      _ApproveDeviceDialogState();
}

class _ApproveDeviceDialogState extends ConsumerState<ApproveDeviceDialog> {
  late final DeviceSyncController _sync = ref.read(deviceSyncProvider.notifier);

  /// What [ApproveDeviceDialog] says when [DeviceSyncController.approve] says
  /// no: the key was removed before, which is a ban on the key, so only a new
  /// one brings the device back ([DeviceSyncController.startOver]).
  static String removedBefore(String name) =>
      'This device was removed before, so it is not let in again. On "$name", '
      'choose Sync… and then Start again on this device.';

  /// What it says at once on a device that knows the other was removed.
  static String removedHere(String name) =>
      'You removed "$name" before, or another device of yours did. On "$name", '
      'choose Sync… and then Start again on this device.';

  /// What it says once nothing was found for [ApproveDeviceDialog.patience].
  static const notFound =
      'Not found? If one of the two was removed from your devices before, it '
      'has to start again with a new key. Do this on the one that was removed.';

  /// What it says on a device that the other turns away.
  static String turnedAway(String name) =>
      '"$name" does not let this device in: this one was removed there, or on '
      'another device of yours. Start again on this device. Then choose Sync… '
      'on "$name" too, and compare the number.';

  /// The same after [removedHere].
  static const removedItself =
      'If it was this device that was removed, start again here instead.';

  /// Every key that claimed this device's id while the dialog was open. The
  /// number shown is of the first, and a second stops the dialog for good: the
  /// person cannot tell which of the two is theirs, and a device does not
  /// show up with two keys while somebody looks at it. The same key coming
  /// back is the same entry.
  final _keys = <String>{};
  String? _problem;

  /// Whether nothing was found for [ApproveDeviceDialog.patience] now.
  bool _waitedLong = false;
  Timer? _patience;

  bool get _anotherClaims => _keys.length > 1;

  @override
  void initState() {
    super.initState();
    // Every change, not what is there when a frame is drawn: a key that
    // came and went between two frames still counts.
    ref.listenManual(deviceSyncProvider, (_, state) => _note(state));
    _note(ref.read(deviceSyncProvider));
    _wait();
    // After this frame: starting changes what others are being built from.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _sync.startSearching();
    });
  }

  void _wait() {
    _patience?.cancel();
    _waitedLong = false;
    _patience = Timer(ApproveDeviceDialog.patience, () {
      if (mounted) setState(() => _waitedLong = true);
    });
  }

  @override
  void dispose() {
    _patience?.cancel();
    scheduleMicrotask(_sync.stopSearching);
    super.dispose();
  }

  void _note(DeviceSyncState state) {
    final id = widget.device.installId;
    final claims = state.connectedAs(id);
    for (final device in claims) {
      _keys.add(base64.encode(device.publicKey));
    }
    // The device approved under that id is here as well: that makes two.
    if (claims.isEmpty) return;
    if (state.connectionOf(id) case final own?) {
      _keys.add(base64.encode(own.publicKey));
    }
  }

  Future<void> _approve(ConnectedDevice device) async {
    final unlocked = await confirmUnlock(
      context,
      ref,
      reason: 'Share your messages with ${widget.device.name}',
    );
    if (!unlocked) return;
    final approved = await _sync.approve(device);
    if (!mounted) return;
    if (approved) {
      ref.read(lostDeviceProvider.notifier).found(widget.device.installId);
      Navigator.pop(context);
    } else {
      setState(() => _problem = removedBefore(widget.device.name));
    }
  }

  /// Asks, and then gives this device a new key. It goes on looking, with it.
  Future<void> _startAgain() async {
    final stops = describeStops(
      ref.read(deviceSyncProvider).approved,
      ref.read(vaultProvider),
    );
    final confirmed = await showAdaptiveConfirm(
      context,
      title: 'Start again on this device?',
      message: [
        'Your other devices have to approve this one again, by comparing the '
            'number. Your messages and servers stay.',
        ?stops,
      ].join(' '),
      confirmLabel: 'Start again',
    );
    if (!confirmed || !mounted) return;
    await _sync.startOver();
    if (mounted) _wait();
  }

  Widget _startAgainButton() => Align(
    alignment: Alignment.centerLeft,
    child: TextButton(
      onPressed: _startAgain,
      child: const Text('Start again on this device'),
    ),
  );

  /// For a device that is approved here, by the key it was approved with: it
  /// either has to approve this one, turns it away, or is in step by now. Null
  /// when there is nothing to say of it but that it is being looked for.
  Widget? _ofApproved(DeviceSyncState state) {
    final name = widget.device.name;
    final connected = state.connectionOf(widget.device.installId);
    final number = connected?.checkNumber;
    final List<Widget> children;
    switch (connected?.stage) {
      case DeviceSyncStage.waitingThere when number != null:
        children = [
          Text(
            'This device lets "$name" in already, and "$name" has to do the '
            'same. Choose Sync… there, and check that it shows this number:',
          ),
          const SizedBox(height: Gap.l),
          _Number(number),
          const SizedBox(height: Gap.l),
          const Text(
            'If it shows another number, do not continue there, and make new '
            'recovery words.',
          ),
        ];
      case DeviceSyncStage.copying || DeviceSyncStage.upToDate:
        children = [
          Text('This device and "$name" keep each other the same now.'),
        ];
      case null when state.turnsAway(widget.device.installId):
        children = [
          Text(turnedAway(name)),
          const SizedBox(height: Gap.s),
          _startAgainButton(),
        ];
      default:
        return null;
    }
    return AlertDialog(
      scrollable: true,
      title: Text('Sync with "$name"'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children,
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(deviceSyncProvider);
    final claims = state.connectedAs(widget.device.installId);
    final stopped = _anotherClaims;
    // Of the connection there is now: a new one of the same key brings a new
    // number.
    final found = stopped ? null : claims.firstOrNull;
    final number = found?.checkNumber;
    final name = widget.device.name;
    final theme = Theme.of(context);
    if (stopped) {
      return AlertDialog(
        scrollable: true,
        title: Text('Sync with "$name"'),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Text(
            'Another device also says that it is "$name". Do not go on: make '
            'new recovery words, and find out which device has your old ones.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
        ],
      );
    }
    final known = state.approved.containsKey(widget.device.installId);
    if (known && claims.isEmpty) {
      if (_ofApproved(state) case final dialog?) return dialog;
    }
    return AlertDialog(
      scrollable: true,
      title: Text('Sync with "$name"'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: number == null
              ? [
                  Text(
                    'On "$name", open Raindrop, then Settings → Identity & '
                    'devices, and choose Sync… there too. Both have to be on '
                    'the same network.',
                  ),
                  const SizedBox(height: Gap.l),
                  if (state.unavailable)
                    Text(
                      localNetworkHelp,
                      style: TextStyle(color: theme.colorScheme.error),
                    )
                  else
                    const Row(
                      children: [
                        AdaptiveActivityIndicator(size: 16),
                        SizedBox(width: Gap.m),
                        Expanded(child: Text('Looking for it…')),
                      ],
                    ),
                  // A device that connects is not banned, so this is only for
                  // one nothing is heard from.
                  if (!state.unavailable && claims.isEmpty) ...[
                    if (state.wasRemoved(widget.device.installId)) ...[
                      const SizedBox(height: Gap.l),
                      Text(removedHere(name)),
                    ],
                    // Also then: the other may know the same of this one, and
                    // neither could start again.
                    if (_waitedLong) ...[
                      const SizedBox(height: Gap.l),
                      Text(
                        state.wasRemoved(widget.device.installId)
                            ? removedItself
                            : notFound,
                      ),
                      const SizedBox(height: Gap.s),
                      _startAgainButton(),
                    ],
                  ],
                ]
              : [
                  if (known) ...[
                    Text(
                      'This is a new key for "$name". It has one only if you '
                      'chose Start again on it.',
                    ),
                    const SizedBox(height: Gap.m),
                  ],
                  Text(
                    'Does "$name" show this number as well? It is new each '
                    'time the two connect, so look at both screens together.',
                  ),
                  const SizedBox(height: Gap.l),
                  _Number(number),
                  const SizedBox(height: Gap.l),
                  const Text(
                    'If it does, the two copy each other\'s messages and stay '
                    'the same from now on. If it shows another number, or '
                    'nothing, this is not your device: do not continue, and '
                    'make new recovery words.',
                  ),
                  if (_problem != null) ...[
                    const SizedBox(height: Gap.l),
                    Text(
                      _problem!,
                      style: TextStyle(color: theme.colorScheme.error),
                    ),
                  ],
                ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(_problem == null ? 'Cancel' : 'Close'),
        ),
        if (found != null && number != null && _problem == null)
          FilledButton(
            onPressed: () => _approve(found),
            child: const Text('It shows the same'),
          ),
      ],
    );
  }
}

/// The number both screens show.
class _Number extends StatelessWidget {
  const _Number(this.number);

  final String number;

  @override
  Widget build(BuildContext context) => Text(
    number,
    textAlign: TextAlign.center,
    style: Theme.of(context).textTheme.titleLarge
        ?.copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
  );
}

/// What to do when the system will not let the app look for devices.
String get localNetworkHelp => isApplePlatform
    ? 'Raindrop may not use your local network. Allow it in the system '
          'settings, under Privacy & Security → Local Network.'
    : 'This device cannot look for others on the network. On Linux, the '
          'Avahi service has to be running.';
