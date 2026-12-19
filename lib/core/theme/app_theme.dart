import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;

import '../platform/platform_info.dart';
import 'app_colors.dart';
import 'contrast.dart';
import 'tokens.dart';

/// Turns one [AppThemeDefinition]'s raw colors into a full [ThemeData]. This
/// is the only place Material component theming is defined, so every theme —
/// built-in or user-created — gets identical component styling and differs
/// only in the colors it supplies.
class AppTheme {
  AppTheme._();

  static ThemeData build({
    required Brightness brightness,
    required Color seedColor,
    required AppSurfaces surfaces,
  }) {
    final scheme = _scheme(brightness, seedColor, surfaces);
    final text = _text(scheme);

    const control = RoundedRectangleBorder(
      borderRadius: BorderRadius.all(Radius.circular(Corner.control)),
    );
    final hairline = BorderSide(color: scheme.outlineVariant);
    final card = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(Corner.card),
    );
    final floating = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(Corner.card),
      side: hairline,
    );

    // A keyboard's focus is a ring in the ink, on every kind of button.
    final focusRing = WidgetStateProperty.resolveWith<BorderSide?>(
      (states) => states.contains(WidgetState.focused)
          ? BorderSide(color: scheme.onSurface, width: 2)
          : null,
    );
    final buttonBase = ButtonStyle(
      shape: const WidgetStatePropertyAll(control),
      side: focusRing,
      textStyle: WidgetStatePropertyAll(text.labelLarge),
      padding: const WidgetStatePropertyAll(
        EdgeInsets.symmetric(horizontal: Gap.l, vertical: Gap.m),
      ),
    );

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
      fontFamily: kFontFamily,
      textTheme: text,
      scaffoldBackgroundColor: surfaces.sidebar,
      canvasColor: surfaces.raised,
      extensions: [surfaces],
      // Rows, buttons and fields sized for a pointer on the desktops, for a
      // finger on phones and tablets — what Material itself recommends, and
      // most of the difference between a desktop app and a tablet app blown up.
      visualDensity: isDesktopPlatform
          ? VisualDensity.compact
          : VisualDensity.standard,
      // A touch spreads under a finger; a pointer gets a plain highlight.
      splashFactory: isDesktopPlatform
          ? NoSplash.splashFactory
          : InkSparkle.splashFactory,
      hoverColor: scheme.onSurface.withValues(alpha: 0.06),
      highlightColor: scheme.onSurface.withValues(alpha: 0.08),
      focusColor: scheme.primary.withValues(alpha: 0.22),
      appBarTheme: AppBarTheme(
        backgroundColor: surfaces.sidebar,
        foregroundColor: scheme.onSurface,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: text.titleLarge?.place.copyWith(
          color: scheme.onSurface,
        ),
      ),
      cardTheme: CardThemeData(
        color: surfaces.raised,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        clipBehavior: Clip.antiAlias,
        shape: card,
      ),
      filledButtonTheme: FilledButtonThemeData(style: buttonBase),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: buttonBase.copyWith(
          foregroundColor: WidgetStateProperty.resolveWith(
            (states) =>
                states.contains(WidgetState.disabled) ? null : scheme.onSurface,
          ),
          side: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.focused)
                ? BorderSide(color: scheme.onSurface, width: 2)
                : BorderSide(
                    color: states.contains(WidgetState.disabled)
                        ? scheme.outlineVariant
                        : scheme.outline,
                  ),
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: buttonBase.copyWith(
          padding: const WidgetStatePropertyAll(
            EdgeInsets.symmetric(horizontal: Gap.m, vertical: Gap.m),
          ),
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: ButtonStyle(
          shape: const WidgetStatePropertyAll(control),
          side: focusRing,
        ),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          shape: const WidgetStatePropertyAll(control),
          textStyle: WidgetStatePropertyAll(text.labelLarge),
          backgroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.selected)
                ? scheme.primaryContainer
                : null,
          ),
          side: WidgetStatePropertyAll(hairline),
        ),
      ),
      chipTheme: ChipThemeData(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(Corner.control),
        ),
        side: hairline,
        backgroundColor: scheme.surfaceContainer,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: scheme.surfaceContainerHighest,
        hintStyle: TextStyle(color: scheme.onSurfaceVariant),
        border: _field(BorderSide.none),
        enabledBorder: _field(BorderSide.none),
        disabledBorder: _field(BorderSide.none),
        focusedBorder: _field(BorderSide(color: scheme.primary, width: 2)),
        errorBorder: _field(BorderSide(color: scheme.error)),
        focusedErrorBorder: _field(BorderSide(color: scheme.error, width: 2)),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 10,
        ),
      ),
      dividerTheme: DividerThemeData(
        color: scheme.outlineVariant,
        thickness: 1,
        space: 1,
      ),
      listTileTheme: ListTileThemeData(
        iconColor: scheme.onSurfaceVariant,
        subtitleTextStyle: text.bodySmall?.copyWith(
          color: scheme.onSurfaceVariant,
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: surfaces.raised,
        surfaceTintColor: Colors.transparent,
        elevation: 8,
        shadowColor: scheme.shadow,
        shape: floating,
        menuPadding: const EdgeInsets.symmetric(vertical: 6),
      ),
      menuTheme: MenuThemeData(
        style: MenuStyle(
          backgroundColor: WidgetStatePropertyAll(surfaces.raised),
          surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
          shape: WidgetStatePropertyAll(floating),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: surfaces.raised,
        surfaceTintColor: Colors.transparent,
        elevation: 12,
        shadowColor: scheme.shadow,
        titleTextStyle: text.titleLarge,
        contentTextStyle: text.bodyMedium,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(Corner.sheet),
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: surfaces.raised,
        surfaceTintColor: Colors.transparent,
        dragHandleColor: scheme.outline,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(Corner.sheet),
          ),
        ),
      ),
      drawerTheme: DrawerThemeData(
        backgroundColor: surfaces.sidebar,
        surfaceTintColor: Colors.transparent,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadiusDirectional.horizontal(
            end: Radius.circular(Corner.sheet),
          ),
        ),
        endShape: const RoundedRectangleBorder(
          borderRadius: BorderRadiusDirectional.horizontal(
            start: Radius.circular(Corner.sheet),
          ),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: scheme.inverseSurface,
        contentTextStyle: text.bodyMedium?.copyWith(
          color: scheme.onInverseSurface,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(Corner.control),
        ),
      ),
      tooltipTheme: TooltipThemeData(
        waitDuration: const Duration(milliseconds: 400),
        textStyle: text.bodySmall?.copyWith(color: scheme.onInverseSurface),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: scheme.inverseSurface,
          borderRadius: BorderRadius.circular(Corner.small),
        ),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: scheme.primary,
        linearTrackColor: scheme.outlineVariant,
        borderRadius: BorderRadius.circular(Corner.small),
      ),
    );
  }

  static InputBorder _field(BorderSide side) => FieldBorder(side);

  /// Material's roles, from the theme's own colors rather than from greys
  /// Material would make up: a menu or a dialog is then the same [AppSurfaces]
  /// color as the cards and the composer, and the accent is the accent.
  static ColorScheme _scheme(
    Brightness brightness,
    Color seed,
    AppSurfaces surfaces,
  ) {
    final dark = brightness == Brightness.dark;
    final backgrounds = [
      surfaces.rail,
      surfaces.sidebar,
      surfaces.chat,
      surfaces.raised,
    ];

    // The ink is the sheet's own hue, nearly white or nearly black.
    final sheet = HSLColor.fromColor(surfaces.chat);
    Color ink(double lightness, double saturation) => sheet
        .withLightness(lightness)
        .withSaturation(sheet.saturation.clamp(0, saturation))
        .toColor();
    final onSurface = readableOn(
      dark ? ink(0.92, 0.36) : ink(0.13, 0.39),
      backgrounds,
      minimum: 7,
    );
    final muted = readableOn(
      dark ? ink(0.70, 0.22) : ink(0.35, 0.20),
      backgrounds,
    );

    final primary = readableOn(seed, backgrounds);
    final attention = readableOn(surfaces.attention, backgrounds);
    final error = readableOn(
      dark ? const Color(0xFFFF8A80) : const Color(0xFFB3261E),
      backgrounds,
    );
    Color on(Color color) {
      const light = Color(0xFFFFFFFF);
      final deep = ink(0.10, 0.39);
      return contrastRatio(light, color) >= contrastRatio(deep, color)
          ? light
          : deep;
    }

    Color mix(Color a, Color b, double t) => Color.lerp(a, b, t)!;
    final tint = mix(surfaces.raised, primary, dark ? 0.26 : 0.14);
    final onTint = readableOn(onSurface, [tint]);

    return ColorScheme.fromSeed(
      seedColor: seed,
      brightness: brightness,
    ).copyWith(
      primary: primary,
      onPrimary: on(primary),
      primaryContainer: tint,
      onPrimaryContainer: onTint,
      secondary: muted,
      onSecondary: on(muted),
      secondaryContainer: tint,
      onSecondaryContainer: onTint,
      // The lamp as text is read; [AppSurfaces.attention] itself only glows.
      tertiary: attention,
      onTertiary: on(attention),
      tertiaryContainer: mix(surfaces.raised, surfaces.attention, 0.2),
      onTertiaryContainer: onSurface,
      error: error,
      onError: on(error),
      errorContainer: mix(surfaces.raised, error, dark ? 0.22 : 0.12),
      onErrorContainer: onSurface,
      surface: surfaces.chat,
      onSurface: onSurface,
      onSurfaceVariant: muted,
      surfaceTint: Colors.transparent,
      surfaceContainerLowest: surfaces.sidebar,
      surfaceContainerLow: surfaces.chat,
      surfaceContainer: mix(surfaces.chat, surfaces.raised, 0.5),
      surfaceContainerHigh: surfaces.raised,
      surfaceContainerHighest: mix(surfaces.raised, onSurface, 0.07),
      // Ink thinned out rather than a color of its own, so an edge shows on
      // the ground as it does on the sheet.
      outline: onSurface.withValues(alpha: 0.45),
      outlineVariant: onSurface.withValues(alpha: 0.14),
      inverseSurface: onSurface,
      onInverseSurface: on(onSurface),
      inversePrimary: readableOn(seed, [onSurface]),
      shadow: const Color(0xFF000000),
    );
  }

  /// Seven sizes on a scale of about 1.18, and three weights: 400 to read, 500
  /// for controls, 700 for names. Line heights are looser the smaller the
  /// text.
  static TextTheme _text(ColorScheme scheme) {
    TextStyle style(double size, double height, FontWeight weight) => TextStyle(
      fontFamily: kFontFamily,
      fontSize: size,
      height: height,
      fontWeight: weight,
      letterSpacing: 0,
      color: scheme.onSurface,
    );
    const regular = FontWeight.w400;
    const medium = FontWeight.w500;
    const bold = FontWeight.w700;
    return TextTheme(
      displayLarge: style(48, 1.1, bold),
      displayMedium: style(40, 1.1, bold),
      displaySmall: style(34, 1.15, bold),
      headlineLarge: style(30, 1.2, bold),
      headlineMedium: style(27, 1.2, bold),
      headlineSmall: style(23, 1.25, bold),
      titleLarge: style(19, 1.3, bold),
      titleMedium: style(16, 1.35, bold),
      titleSmall: style(14, 1.4, bold),
      bodyLarge: style(15, 1.45, regular),
      bodyMedium: style(14, 1.45, regular),
      bodySmall: style(12.5, 1.4, regular),
      labelLarge: style(14, 1.3, medium),
      labelMedium: style(12.5, 1.35, medium),
      labelSmall: style(11.5, 1.35, medium),
    );
  }
}

/// Puts the typeface's licence with everybody else's.
void registerFontLicense() => LicenseRegistry.addLicense(() async* {
  yield LicenseEntryWithLineBreaks(const [
    kFontFamily,
  ], await rootBundle.loadString('assets/fonts/OFL.txt'));
});

/// A field's edge: a ring all the way around, with the label inside it. Flutter
/// has the ring with the label cut into it, or the label inside and only a
/// line underneath, but not this.
class FieldBorder extends InputBorder {
  const FieldBorder(BorderSide side) : super(borderSide: side);

  static const _radius = BorderRadius.all(Radius.circular(Corner.control));

  /// What puts the label inside rather than on the edge.
  @override
  bool get isOutline => false;

  @override
  EdgeInsetsGeometry get dimensions => EdgeInsets.zero;

  @override
  FieldBorder copyWith({BorderSide? borderSide}) =>
      FieldBorder(borderSide ?? this.borderSide);

  @override
  ShapeBorder scale(double t) => FieldBorder(borderSide.scale(t));

  @override
  ShapeBorder? lerpFrom(ShapeBorder? a, double t) => a is FieldBorder
      ? FieldBorder(BorderSide.lerp(a.borderSide, borderSide, t))
      : super.lerpFrom(a, t);

  @override
  ShapeBorder? lerpTo(ShapeBorder? b, double t) => b is FieldBorder
      ? FieldBorder(BorderSide.lerp(borderSide, b.borderSide, t))
      : super.lerpTo(b, t);

  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) =>
      Path()..addRRect(_radius.toRRect(rect));

  @override
  Path getInnerPath(Rect rect, {TextDirection? textDirection}) =>
      Path()..addRRect(_radius.toRRect(rect).deflate(borderSide.width));

  @override
  void paint(
    Canvas canvas,
    Rect rect, {
    double? gapStart,
    double gapExtent = 0,
    double gapPercentage = 0,
    TextDirection? textDirection,
  }) {
    if (borderSide.style == BorderStyle.none || borderSide.width == 0) return;
    canvas.drawRRect(
      _radius.toRRect(rect).deflate(borderSide.width / 2),
      borderSide.toPaint(),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is FieldBorder && other.borderSide == borderSide;

  @override
  int get hashCode => borderSide.hashCode;
}
