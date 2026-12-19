import 'package:flutter/material.dart';

/// Fallback brand seed used only when constructing a brand-new custom theme
/// in the theme editor before the user has picked their own accent color.
/// Every shipped or user-created theme carries its own [seedColor] instead
/// of relying on this — see `core/theme/theme_definition.dart`.
const Color raindropSeed = Color(0xFF4C6FFF);

/// What the app is painted on, independent of Material's ColorScheme surface
/// roles: the ground ([rail], [sidebar]) that everything lies on, the sheet
/// ([chat]) the conversation is on, and what is [raised] above either.
/// One instance of this lives
/// inside every [AppThemeDefinition] and is what a theme JSON file's
/// `surfaces` object deserializes into.
class AppSurfaces extends ThemeExtension<AppSurfaces> {
  const AppSurfaces({
    required this.rail,
    required this.sidebar,
    required this.chat,
    required this.raised,
    required this.onlineIndicator,
    required this.attention,
  });

  final Color rail;
  final Color sidebar;
  final Color chat;
  final Color raised;
  final Color onlineIndicator;

  /// The one warm color: only what wants the person, such as something unread
  /// or a message that mentions them.
  final Color attention;

  /// [attention] for a theme that names none, as those saved before it existed.
  static Color defaultAttention(Brightness brightness) =>
      brightness == Brightness.dark ? dark.attention : light.attention;

  static const dark = AppSurfaces(
    rail: Color(0xFF15222C),
    sidebar: Color(0xFF15222C),
    chat: Color(0xFF1D2D39),
    raised: Color(0xFF283B49),
    onlineIndicator: Color(0xFF4FCB8D),
    attention: Color(0xFFF2B45C),
  );

  static const light = AppSurfaces(
    rail: Color(0xFFD8E2E8),
    sidebar: Color(0xFFD8E2E8),
    chat: Color(0xFFF6FAFB),
    raised: Color(0xFFFFFFFF),
    onlineIndicator: Color(0xFF167247),
    attention: Color(0xFFB56A00),
  );

  @override
  AppSurfaces copyWith({
    Color? rail,
    Color? sidebar,
    Color? chat,
    Color? raised,
    Color? onlineIndicator,
    Color? attention,
  }) {
    return AppSurfaces(
      rail: rail ?? this.rail,
      sidebar: sidebar ?? this.sidebar,
      chat: chat ?? this.chat,
      raised: raised ?? this.raised,
      onlineIndicator: onlineIndicator ?? this.onlineIndicator,
      attention: attention ?? this.attention,
    );
  }

  @override
  AppSurfaces lerp(ThemeExtension<AppSurfaces>? other, double t) {
    if (other is! AppSurfaces) return this;
    return AppSurfaces(
      rail: Color.lerp(rail, other.rail, t)!,
      sidebar: Color.lerp(sidebar, other.sidebar, t)!,
      chat: Color.lerp(chat, other.chat, t)!,
      raised: Color.lerp(raised, other.raised, t)!,
      onlineIndicator: Color.lerp(onlineIndicator, other.onlineIndicator, t)!,
      attention: Color.lerp(attention, other.attention, t)!,
    );
  }
}

extension AppSurfacesX on BuildContext {
  AppSurfaces get surfaces => Theme.of(this).extension<AppSurfaces>()!;
}
