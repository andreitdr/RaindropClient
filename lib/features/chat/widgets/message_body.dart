import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/platform/platform_info.dart';
import '../../security/controllers/identity_changes.dart';
import '../../security/widgets/identity_change_dialog.dart';
import '../../servers/controllers/session_controller.dart';
import '../../servers/controllers/user_lookup.dart';
import '../controllers/chat_controller.dart';
import '../models/message.dart';

/// A deleted message keeps its place with no text — the server sends the
/// tombstone deliberately, so dropping it here would misrepresent history.
class MessageBody extends ConsumerWidget {
  const MessageBody({super.key, required this.scope, required this.message});

  final ChatScope scope;
  final ChatMessage message;

  /// [text], with each mention as the name the member goes by now: what the
  /// sender wrote there is not taken at its word.
  TextSpan _spans(BuildContext context, WidgetRef ref, String text) {
    final scheme = Theme.of(context).colorScheme;
    final me = ref
        .watch(serverSessionProvider(scope.serverId))
        .valueOrNull
        ?.currentUser
        .userId;
    final spans = <InlineSpan>[];
    var at = 0;
    for (final mention in message.textMentions) {
      final name = displayNameFor(ref, (
        serverId: scope.serverId,
        userId: mention.userId,
      ));
      spans
        ..add(TextSpan(text: text.substring(at, mention.start)))
        ..add(
          TextSpan(
            text: '@$name',
            style: TextStyle(
              color: mention.userId == me ? scheme.tertiary : scheme.primary,
              fontWeight: FontWeight.w700,
            ),
          ),
        );
      at = mention.start + mention.length;
    }
    spans.add(TextSpan(text: text.substring(at)));
    return TextSpan(children: spans);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final muted = Theme.of(context).textTheme.bodyMedium
        ?.copyWith(color: scheme.onSurfaceVariant, fontStyle: FontStyle.italic);

    // What an edit says shows even where the message itself cannot be read.
    final text = message.text;

    // End-to-end encrypted, but not for this device: history is forward-only,
    // so a device that joined the channel's group later cannot read what came
    // before, and nothing (not even the server) can give it the keys.
    if (!message.deleted &&
        text == null &&
        message.security == MessageSecurity.undecryptable) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.lock_outline, size: 14, color: scheme.onSurfaceVariant),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              'Encrypted before this device joined — it cannot be read here',
              style: muted,
            ),
          ),
        ],
      );
    }

    // Decrypted, but its sender's identity key changed: it is kept aside until
    // the person decides about the new key, and shows the moment they accept.
    if (!message.deleted &&
        message.security == MessageSecurity.awaitingIdentity) {
      return _AwaitingIdentityBody(scope: scope, message: message);
    }

    // The server says one member wrote it, the encryption proves another did.
    if (!message.deleted && message.security == MessageSecurity.wrongAuthor) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.gpp_bad_outlined, size: 14, color: scheme.error),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              'Hidden: the server gave the wrong author for this message',
              style: muted,
            ),
          ),
        ],
      );
    }

    // Nobody could be shown who wrote it, so a report of it would be refused.
    if (!message.deleted && message.security == MessageSecurity.unproven) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.gpp_bad_outlined, size: 14, color: scheme.error),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              'Hidden: this message is not properly signed, so it could not '
              'be reported',
              style: muted,
            ),
          ),
        ],
      );
    }

    // Decrypted, but a kind of message this build does not show.
    if (!message.deleted && message.unsupported) {
      return Text(
        'This message needs a newer version of Raindrop.',
        style: muted,
      );
    }

    if (message.deleted || text == null) {
      return Text(
        'Message deleted',
        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
          color: scheme.onSurfaceVariant,
          fontStyle: FontStyle.italic,
        ),
      );
    }
    // A message of files alone has no text to show above them.
    if (text.isEmpty && message.attachments.isNotEmpty) {
      return const SizedBox.shrink();
    }

    // Selecting text is a long press on touch and a right-click on desktop —
    // the very gestures the row uses for its own actions. On touch the row's
    // sheet (which has "Copy text") takes them over, so the text is plain
    // there; on desktop selection keeps them and delete is a hover button.
    final Widget words;
    if (message.textMentions.isEmpty) {
      words = isDesktopPlatform ? SelectableText(text) : Text(text);
    } else {
      final spans = _spans(context, ref, text);
      words = isDesktopPlatform ? SelectableText.rich(spans) : Text.rich(spans);
    }

    // Posted before the server required end-to-end encryption: the server
    // could (and can still) read it, which the reader should know.
    if (message.security == MessageSecurity.plaintext) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Flexible(child: words),
          const SizedBox(width: 6),
          Tooltip(
            message: 'Sent before end-to-end encryption. The server owner can read it.',
            child: Icon(
              Icons.lock_open,
              size: 14,
              color: scheme.onSurfaceVariant,
            ),
          ),
        ],
      );
    }
    return words;
  }
}

/// A held message: not an error, a question for the person.
class _AwaitingIdentityBody extends ConsumerWidget {
  const _AwaitingIdentityBody({required this.scope, required this.message});

  final ChatScope scope;
  final ChatMessage message;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final name = displayNameFor(ref, (
      serverId: scope.serverId,
      userId: message.authorId,
    ));
    // The change this message waits on: the author's, the one that touches
    // this channel if they have more than one.
    final changes =
        ref.watch(pendingIdentityChangesProvider(scope.serverId)).valueOrNull ??
        const [];
    final mine = [
      for (final change in changes)
        if (change.userId == message.authorId) change,
    ];
    final change =
        mine
            .where((c) => c.heldChannelIds.contains(scope.channelId))
            .firstOrNull ??
        mine.firstOrNull;

    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Icon(Icons.lock_outline, size: 14, color: scheme.onSurfaceVariant),
        const SizedBox(width: 4),
        Text(
          'Waiting for you to confirm $name\'s new key',
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(
            color: scheme.onSurfaceVariant,
            fontStyle: FontStyle.italic,
          ),
        ),
        if (change != null)
          TextButton(
            style: TextButton.styleFrom(
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 8),
            ),
            onPressed: () => reviewIdentityChange(
              context,
              serverId: scope.serverId,
              change: change,
              userName: name,
            ),
            child: const Text('Review'),
          ),
      ],
    );
  }
}
