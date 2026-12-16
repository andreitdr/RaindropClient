import 'package:flutter/material.dart';

import '../../../core/theme/tokens.dart';
import '../../../core/widgets/adaptive_sheet.dart';

/// The reactions one tap away.
const quickReactions = ['👍', '❤️', '😂', '🎉', '😮', '😢'];

/// The rest, as they are laid out in [EmojiGrid]. Emoji the system draws itself,
/// so nothing is shipped for them; ones from Unicode 12 (2019) or earlier, which
/// every system this app runs on has.
const _emoji = [
  // Faces.
  '😀', '😃', '😄', '😁', '😆', '😅', '🤣', '😂', '🙂', '🙃', '😉', '😊', //
  '😇', '🥰', '😍', '🤩', '😘', '😋', '😛', '😜', '🤪', '🤗', '🤭', '🤫', //
  '🤔', '🤨', '😐', '😑', '😶', '😏', '😒', '🙄', '😬', '😌', '😔', '😴', //
  '🤒', '🤢', '🥵', '🥶', '😵', '🤯', '🤠', '🥳', '😎', '🤓', '🧐', '😕', //
  '😟', '🙁', '😮', '😲', '😳', '🥺', '😨', '😰', '😢', '😭', '😱', '😖', //
  '😩', '😤', '😡', '🤬', '😈', '💀', '💩', '🤡', '👻', '👽', '🤖', '🙈', //
  // Hands and people.
  '👍', '👎', '👌', '✌️', '🤞', '🤘', '👈', '👉', '👆', '👇', '☝️', '✋', //
  '👋', '🤙', '💪', '🙏', '👏', '🙌', '🤝', '✍️', '👀', '🧠', '🤷', '🤦', //
  // Hearts and symbols.
  '❤️', '🧡', '💛', '💚', '💙', '💜', '🖤', '💔', '💯', '🔥', '✨', '⭐', //
  '💥', '🎉', '🎊', '✅', '❌', '❓', '❗', '⚠️', '➕', '💤', '♻️', '🚫', //
  // Things.
  '☕', '🍺', '🍕', '🎂', '🍿', '🏆', '🎁', '🎮', '🎵', '📌', '📎', '💡', //
  '🔒', '🔑', '🐛', '🔧', '💻', '📱', '📷', '🚀', '🚗', '🏠', '⏰', '💰', //
  // Nature.
  '🐶', '🐱', '🦊', '🐻', '🐼', '🐸', '🐧', '🦄', '🐢', '🐙', '🌈', '☀️', //
  '🌧️', '❄️', '🌊', '🌱', '🌸', '🍀', '🌍', '🌙', '⚡', '🍎', '🍌', '🥑', //
];

/// A grid of emoji to pick one from.
class EmojiGrid extends StatelessWidget {
  const EmojiGrid({super.key, required this.onPicked});

  final ValueChanged<String> onPicked;

  @override
  Widget build(BuildContext context) => GridView.builder(
    padding: const EdgeInsets.all(8),
    gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
      maxCrossAxisExtent: 44,
    ),
    itemCount: _emoji.length,
    itemBuilder: (context, index) =>
        EmojiButton(emoji: _emoji[index], onPicked: onPicked),
  );
}

/// One emoji, to react with.
class EmojiButton extends StatelessWidget {
  const EmojiButton({super.key, required this.emoji, required this.onPicked});

  final String emoji;
  final ValueChanged<String> onPicked;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: 'React with $emoji',
    excludeSemantics: true,
    child: InkWell(
      borderRadius: BorderRadius.circular(Corner.control),
      onTap: () => onPicked(emoji),
      child: SizedBox.square(
        dimension: 44,
        child: Center(child: Text(emoji, style: const TextStyle(fontSize: 22))),
      ),
    ),
  );
}

/// Asks for an emoji: in a sheet on a phone, beside [anchor] or in a dialog
/// elsewhere ([showAdaptiveSheet]). Null when none was picked.
Future<String?> pickEmoji(BuildContext context, {Rect? anchor}) =>
    showAdaptiveSheet<String>(
      context,
      anchor: anchor,
      maxWidth: 360,
      contentPadding: const EdgeInsets.all(8),
      builder: (context) => SafeArea(
        child: SizedBox(
          height: 320,
          child: EmojiGrid(onPicked: (emoji) => Navigator.pop(context, emoji)),
        ),
      ),
    );
