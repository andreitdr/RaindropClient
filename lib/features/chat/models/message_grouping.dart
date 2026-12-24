import 'message.dart';

/// How long after somebody's last message the next one still belongs to it.
const kGroupingWindow = Duration(minutes: 5);

/// Whether [message] is the first of its day, in the reader's own time zone,
/// after [previous] (null at the top of what is loaded). Such a message has
/// the date above it.
bool startsDay(ChatMessage? previous, ChatMessage message) {
  if (previous == null) return true;
  final before = previous.sentAt.toLocal();
  final at = message.sentAt.toLocal();
  return before.year != at.year ||
      before.month != at.month ||
      before.day != at.day;
}

/// Whether [message] goes on from [previous]: the same person, still talking.
/// It is then drawn without their picture and name again.
///
/// Never for a reply, which has a line of its own above the name, and never
/// where the two differ in how far the author can be trusted: a message whose
/// author the server got wrong, or that is not attested, must not read as part
/// of somebody's.
bool continuesPrevious(ChatMessage? previous, ChatMessage message) {
  if (previous == null || startsDay(previous, message)) return false;
  final gap = message.sentAt.difference(previous.sentAt);
  return previous.authorId == message.authorId &&
      message.replyTo == null &&
      !_doubtful(previous) &&
      !_doubtful(message) &&
      !gap.isNegative &&
      gap <= kGroupingWindow;
}

bool _doubtful(ChatMessage message) =>
    message.security == MessageSecurity.wrongAuthor ||
    message.security == MessageSecurity.unproven;
