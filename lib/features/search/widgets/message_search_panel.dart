import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../core/crypto/crypto_engine.dart';
import '../../../core/widgets/adaptive.dart';
import '../../channels/controllers/channels_controller.dart';
import '../../channels/controllers/selected_channel_controller.dart';
import '../../channels/models/channel.dart';
import '../../channels/widgets/channel_label.dart';
import '../../notifications/controllers/message_notifier.dart';
import '../../security/controllers/device_setup_controller.dart';
import '../../servers/controllers/servers_controller.dart';
import '../../servers/controllers/user_lookup.dart';
import '../controllers/message_search.dart';

/// Whether this device can search [serverId]'s messages: only what it has
/// decrypted is in the index, so it has to be set up for encryption there.
final canSearchProvider = Provider.family<bool, String>(
  (ref, serverId) =>
      ref.watch(deviceSetupProvider(serverId)).valueOrNull is DeviceSetupReady,
);

/// The server whose messages the shell's search button searches: the active
/// one, when this device can search it.
final searchableServerProvider = Provider<String?>((ref) {
  final serverId = ref.watch(activeServerIdProvider);
  return serverId != null && ref.watch(canSearchProvider(serverId))
      ? serverId
      : null;
});

/// Opens search over [serverId]'s messages, in [channelId] to begin with when
/// it is a text channel: a dialog on a wide window, the whole screen on a
/// narrow one. Choosing a result opens its channel at it.
Future<void> showMessageSearch(
  BuildContext context, {
  required String serverId,
  String? channelId,
}) {
  final narrow = MediaQuery.sizeOf(context).width < 680;
  final panel = MessageSearchPanel(serverId: serverId, channelId: channelId);
  return showDialog<void>(
    context: context,
    // On a phone the panel takes the whole screen and keeps clear of the notch
    // and the home indicator itself.
    useSafeArea: !narrow,
    builder: (context) => narrow
        ? Dialog.fullscreen(child: panel)
        : Dialog(
            alignment: Alignment.topCenter,
            insetPadding: const EdgeInsets.fromLTRB(24, 64, 24, 24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 640, maxHeight: 640),
              child: panel,
            ),
          ),
  );
}

class MessageSearchPanel extends ConsumerStatefulWidget {
  const MessageSearchPanel({super.key, required this.serverId, this.channelId});

  final String serverId;

  /// The channel the search starts in; all of them when null.
  final String? channelId;

  @override
  ConsumerState<MessageSearchPanel> createState() => _MessageSearchPanelState();
}

class _MessageSearchPanelState extends ConsumerState<MessageSearchPanel> {
  static const _page = 50;

  final _query = TextEditingController();
  Timer? _debounce;
  late bool _thisChannel = widget.channelId != null;

  /// Which search the results are for, so a slow one cannot overwrite a newer.
  int _generation = 0;
  List<SearchHit>? _hits;
  bool _searching = false;
  bool _more = false;
  Object? _error;

  @override
  void dispose() {
    _debounce?.cancel();
    _query.dispose();
    super.dispose();
  }

  List<Channel> get _textChannels => [
    for (final channel
        in ref.read(channelsProvider(widget.serverId)).valueOrNull ??
            const <Channel>[])
      if (channel.type == ChannelType.text) channel,
  ];

  void _changed() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 250), () => _run());
  }

  Future<void> _run({bool more = false}) async {
    final query = _query.text.trim();
    final generation = more ? _generation : ++_generation;
    if (query.length < 2) {
      setState(() {
        _hits = null;
        _searching = false;
        _error = null;
      });
      return;
    }
    final channels = _thisChannel && widget.channelId != null
        ? [widget.channelId!]
        : [for (final channel in _textChannels) channel.id];
    setState(() => _searching = true);
    try {
      final search = await ref.read(
        messageSearchProvider(widget.serverId).future,
      );
      final offset = more ? (_hits?.length ?? 0) : 0;
      final hits = await search.search(
        query,
        channelIds: channels,
        limit: _page,
        offset: offset,
      );
      if (!mounted || generation != _generation) return;
      setState(() {
        _hits = [if (more) ...?_hits, ...hits];
        _more = hits.length == _page;
        _searching = false;
        _error = null;
      });
    } on Object catch (error) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _searching = false;
        _error = error;
      });
    }
  }

  void _open(SearchHit hit) {
    ref.read(selectedChannelIdProvider.notifier).select(hit.channelId);
    ref.read(pendingJumpProvider.notifier).state = PendingJump(
      serverId: widget.serverId,
      channelId: hit.channelId,
      messageId: hit.messageId,
    );
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final channels = {
      for (final channel
          in ref.watch(channelsProvider(widget.serverId)).valueOrNull ??
              const <Channel>[])
        channel.id: channel,
    };
    final here = channels[widget.channelId];
    final hits = _hits;

    return Material(
      type: MaterialType.transparency,
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _query,
                      autofocus: true,
                      textInputAction: TextInputAction.search,
                      onChanged: (_) => _changed(),
                      onSubmitted: (_) => _run(),
                      decoration: const InputDecoration(
                        prefixIcon: Icon(Icons.search),
                        hintText: 'Search messages',
                        filled: false,
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close),
                    tooltip: 'Close',
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
            if (here != null)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: SegmentedButton<bool>(
                  segments: [
                    ButtonSegment(
                      value: true,
                      label: Text(
                        channelLabel(ref, widget.serverId, here),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const ButtonSegment(
                      value: false,
                      label: Text('All channels'),
                    ),
                  ],
                  selected: {_thisChannel},
                  showSelectedIcon: false,
                  onSelectionChanged: (selected) {
                    setState(() => _thisChannel = selected.first);
                    _run();
                  },
                ),
              ),
            const Divider(height: 16),
            Expanded(
              child: switch ((hits, _error)) {
                (_, final Object _) => const _Note(
                  'Search did not work. Try again.',
                ),
                (null, _) when _searching => const Center(
                  child: AdaptiveActivityIndicator(),
                ),
                (null, _) => const _Note(
                  'Type at least two characters. Every word has to be in a '
                  'message, or the start of one.',
                ),
                (final List<SearchHit> hits, _) when hits.isEmpty =>
                  const _Note('Nothing found.'),
                (final List<SearchHit> hits, _) => ListView.builder(
                  itemCount: hits.length + (_more ? 1 : 0),
                  itemBuilder: (context, index) => index == hits.length
                      ? Center(
                          child: TextButton(
                            onPressed: _searching
                                ? null
                                : () => _run(more: true),
                            child: const Text('More results'),
                          ),
                        )
                      : _Result(
                          serverId: widget.serverId,
                          hit: hits[index],
                          channel: channels[hits[index].channelId],
                          onTap: () => _open(hits[index]),
                        ),
                ),
              },
            ),
            Padding(
              padding: const EdgeInsets.all(12),
              child: Text(
                'Searches the messages this device has read. Your messages '
                'are end-to-end encrypted, so the server cannot search them.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Note extends StatelessWidget {
  const _Note(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Text(
          text,
          textAlign: TextAlign.center,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}

class _Result extends ConsumerWidget {
  const _Result({
    required this.serverId,
    required this.hit,
    required this.channel,
    required this.onTap,
  });

  final String serverId;
  final SearchHit hit;
  final Channel? channel;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final author = displayNameFor(ref, (
      serverId: serverId,
      userId: hit.authorId,
    ));
    final when = DateFormat.yMMMd().add_Hm().format(hit.sentAt.toLocal());
    return ListTile(
      onTap: onTap,
      title: Text.rich(
        TextSpan(
          children: [
            TextSpan(
              text: author,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            TextSpan(
              text:
                  '  ${channel == null ? '' : '${channelLabel(ref, serverId, channel!)} · '}$when',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
      subtitle: Text.rich(
        TextSpan(children: snippetSpans(hit.snippet)),
        maxLines: 3,
        overflow: TextOverflow.ellipsis,
      ),
    );
  }
}

/// [snippet] with its matching words in bold.
List<TextSpan> snippetSpans(String snippet) {
  final spans = <TextSpan>[];
  var bold = false;
  final buffer = StringBuffer();
  void flush() {
    if (buffer.isEmpty) return;
    spans.add(
      TextSpan(
        text: buffer.toString(),
        style: bold ? const TextStyle(fontWeight: FontWeight.bold) : null,
      ),
    );
    buffer.clear();
  }

  for (final char in snippet.split('')) {
    if (char == SearchHit.matchStart || char == SearchHit.matchEnd) {
      flush();
      bold = char == SearchHit.matchStart;
    } else {
      buffer.write(char);
    }
  }
  flush();
  return spans;
}
