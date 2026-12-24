import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show StringCharacters;

import '../../../core/crypto/message_payload.dart';
import '../../../core/network/text_messages_api.dart';

enum ChatUpdateKind {
  /// The message's author changed its text.
  edit,

  /// Somebody reacted to it.
  reaction,
}

/// An update to a message, decrypted: what it does, and who the encryption
/// proves did it.
@immutable
class ChatUpdate {
  const ChatUpdate({
    required this.id,
    required this.messageId,
    required this.authorId,
    required this.sentAt,
    required this.kind,
    required this.body,
    this.mentions = const [],
    this.clientMessageId,
    this.clientSentAt,
    this.attestation,
    this.senderCertificate,
  });

  final String id;
  final String messageId;
  final String authorId;
  final DateTime sentAt;
  final ChatUpdateKind kind;

  /// An edit's new text, or a reaction's emoji.
  final String body;

  /// The members an edit's text mentions.
  final List<MessageMention> mentions;

  /// What reporting an edit needs to prove who wrote it, as for a message.
  final String? clientMessageId;
  final DateTime? clientSentAt;
  final Uint8List? attestation;
  final Uint8List? senderCertificate;

  /// Reads [payload], decrypted from [wire], or returns null for one that
  /// does nothing here: a kind this build does not know, a reaction that is not
  /// one character, or — what a server could do — an update its sender meant
  /// for another message than the one it is attached to.
  static ChatUpdate? tryOpen(
    MessageUpdate wire,
    MessagePayload payload, {
    Uint8List? senderCertificate,
  }) {
    if (payload.targetMessageId?.toLowerCase() !=
        wire.messageId.toLowerCase()) {
      return null;
    }
    final kind = switch (payload.type) {
      MessagePayload.editType => ChatUpdateKind.edit,
      MessagePayload.reactionType when isReaction(payload.body) =>
        ChatUpdateKind.reaction,
      _ => null,
    };
    if (kind == null) return null;
    return ChatUpdate(
      id: wire.updateId,
      messageId: wire.messageId,
      authorId: wire.authorId,
      sentAt: wire.sentAtUtc,
      kind: kind,
      body: payload.body,
      mentions: payload.mentions,
      clientMessageId: payload.clientMessageId,
      clientSentAt: payload.sentAt,
      attestation: payload.attestation,
      senderCertificate: senderCertificate,
    );
  }

  /// One character as a person counts them, however many code units a flag or
  /// a family takes, so nobody can write a message as a reaction.
  static bool isReaction(String body) =>
      body.trim().isNotEmpty &&
      body.length <= 32 &&
      body.characters.length == 1;

  /// The order updates apply in.
  static int compare(ChatUpdate a, ChatUpdate b) {
    final byTime = a.sentAt.compareTo(b.sentAt);
    return byTime != 0 ? byTime : a.id.compareTo(b.id);
  }
}

/// Everybody who reacted to a message with one emoji, first to last.
@immutable
class MessageReaction {
  const MessageReaction(this.emoji, this.updates);

  final String emoji;
  final List<ChatUpdate> updates;

  /// Who reacted, each once however often they did.
  List<String> get userIds => {for (final u in updates) u.authorId}.toList();

  /// [userId]'s own reactions with it: what taking it back takes back.
  List<ChatUpdate> by(String? userId) => [
    for (final u in updates)
      if (u.authorId == userId) u,
  ];
}

/// The updates that arrived for one channel's messages while it was being
/// read, for putting together a page with what changed since it was asked for.
///
/// A page says everything about its messages' updates as of when the server
/// read it, so it replaces what is held: that is how one taken back while
/// this device was away disappears. But an update pushed while the page was on
/// its way is newer than the page, and must not disappear with it.
class UpdateLog {
  final _arrived = <({int at, ChatUpdate update})>[];
  final _removed = <String>{};
  int _now = 0;

  /// Enough for anything that can arrive while a page is on its way.
  static const _kept = 1000;

  /// A moment to ask [onto] about: before a page is asked for.
  int mark() => _now;

  void add(ChatUpdate update) {
    _arrived.add((at: ++_now, update: update));
    if (_arrived.length > _kept) _arrived.removeAt(0);
  }

  /// [updateId] was taken back, and never comes again.
  void remove(String updateId) => _removed.add(updateId);

  /// [updates], as a page asked for at [since] gives them for [messageId], with
  /// what has happened to it meanwhile.
  List<ChatUpdate> onto(
    String messageId,
    Iterable<ChatUpdate> updates, {
    required int since,
  }) => merge(const [], [
    ...updates,
    for (final (:at, :update) in _arrived)
      if (at > since && update.messageId == messageId) update,
  ]);

  /// [held] with [more], in order, less any that were taken back.
  List<ChatUpdate> merge(List<ChatUpdate> held, Iterable<ChatUpdate> more) {
    final byId = {
      for (final u in [...held, ...more]) u.id: u,
    };
    return [
      for (final u in byId.values)
        if (!_removed.contains(u.id)) u,
    ]..sort(ChatUpdate.compare);
  }
}
