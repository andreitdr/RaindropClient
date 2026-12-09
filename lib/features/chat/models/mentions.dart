import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../../core/crypto/message_payload.dart';
import '../../members/models/member.dart';

/// What can be in a username, as the server's `UsernamePolicy` has it: one
/// starts and ends with a letter or a digit, and has the rest in between.
final _mention = RegExp(r'(?<![A-Za-z0-9_])@([A-Za-z0-9][A-Za-z0-9_.-]*)');

/// The members [body] mentions, by their whole username after an `@`. The
/// punctuation a sentence puts after one is not part of it.
List<MessageMention> findMentions(String body, Iterable<Member> members) {
  if (!body.contains('@')) return const [];
  final byName = {for (final m in members) m.username.toLowerCase(): m.id};
  final found = <MessageMention>[];
  for (final match in _mention.allMatches(body)) {
    if (found.length == MessageMention.maximum) break;
    var name = match.group(1)!.toLowerCase();
    String? userId;
    while (true) {
      userId = byName[name];
      if (userId != null ||
          name.isEmpty ||
          !'_.-'.contains(name[name.length - 1])) {
        break;
      }
      name = name.substring(0, name.length - 1);
    }
    if (userId == null) continue;
    found.add(
      MessageMention(
        userId: userId,
        start: match.start,
        length: name.length + 1,
      ),
    );
  }
  return found;
}

/// The mention being written: the `@` before the caret and what follows it.
@immutable
class MentionQuery {
  const MentionQuery._(this._value, this.start, this.prefix);

  /// The one at the caret of [value], or null.
  static MentionQuery? of(TextEditingValue value) {
    final selection = value.selection;
    if (!selection.isValid || !selection.isCollapsed) return null;
    final before = value.text.substring(0, selection.baseOffset);
    final match = _unfinished.firstMatch(before);
    if (match == null) return null;
    return MentionQuery._(value, match.start, match.group(1)!);
  }

  static final _unfinished = RegExp(r'(?<![A-Za-z0-9_])@([A-Za-z0-9_.-]*)$');

  final TextEditingValue _value;

  /// Where the `@` is.
  final int start;

  /// What has been written after it.
  final String prefix;

  /// The text with the mention finished as [username], ready to go on.
  TextEditingValue complete(String username) {
    final before = '${_value.text.substring(0, start)}@$username ';
    final after = _value.text.substring(_value.selection.baseOffset);
    return TextEditingValue(
      // Not two spaces where the text already goes on with one.
      text: before + (after.startsWith(' ') ? after.substring(1) : after),
      selection: TextSelection.collapsed(offset: before.length),
    );
  }
}

/// The members whose username starts with [prefix], those around first, and
/// never the person themselves.
List<Member> suggestMentions(
  String prefix,
  Iterable<Member> members, {
  required String? currentUserId,
  int limit = 6,
}) {
  final start = prefix.toLowerCase();
  final matching =
      [
        for (final m in members)
          if (m.id != currentUserId &&
              m.username.toLowerCase().startsWith(start))
            m,
      ]..sort((a, b) {
        final byPresence = a.presence.index.compareTo(b.presence.index);
        return byPresence != 0
            ? byPresence
            : a.username.toLowerCase().compareTo(b.username.toLowerCase());
      });
  return matching.take(limit).toList();
}
