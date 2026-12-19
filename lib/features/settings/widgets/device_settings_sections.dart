import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/layout/layout_controller.dart';
import '../../../core/storage/app_prefs.dart';
import '../../../core/theme/theme_controller.dart';
import '../../../core/theme/theme_definition.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/widgets/adaptive.dart';
import '../screens/layout_editor_screen.dart';
import 'theme_miniature.dart';

/// The themes to pick from, with editing and deleting the person's own, and
/// the way to make a new one.
class ThemeSettingsSection extends ConsumerWidget {
  const ThemeSettingsSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final activeId = ref.watch(activeThemeIdProvider);
    final catalog = ref.watch(themeCatalogProvider);
    final platformBrightness = MediaQuery.platformBrightnessOf(context);
    final activeTheme = resolveActiveTheme(
      activeId: activeId,
      catalog: catalog,
      platformBrightness: platformBrightness,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            // As many to a row as fit at a size that still shows something.
            final columns = (constraints.maxWidth / 200).floor().clamp(1, 4);
            final width =
                (constraints.maxWidth - Gap.m * (columns - 1)) / columns;
            final builtIn = {
              for (final theme in catalog)
                if (theme.isBuiltIn) theme.id: theme,
            };
            return Wrap(
              spacing: Gap.m,
              runSpacing: Gap.m,
              children: [
                SizedBox(
                  width: width,
                  child: _ThemeOption(
                    name: 'Match system',
                    subtitle: 'Follows your OS light/dark setting',
                    themes: [?builtIn['light'], ?builtIn['dark']],
                    selected: activeId == kSystemThemeId,
                    onTap: () => ref
                        .read(activeThemeIdProvider.notifier)
                        .select(kSystemThemeId),
                  ),
                ),
                for (final theme in catalog)
                  SizedBox(
                    width: width,
                    child: _ThemeOption(
                      name: theme.name,
                      subtitle: theme.isBuiltIn ? null : 'Custom',
                      themes: [theme],
                      selected: activeId == theme.id,
                      onTap: () => ref
                          .read(activeThemeIdProvider.notifier)
                          .select(theme.id),
                      onEdit: theme.isBuiltIn
                          ? null
                          : () => context.push(
                              '/settings/theme-editor',
                              extra: (starting: theme, editing: theme),
                            ),
                      onDelete: theme.isBuiltIn
                          ? null
                          : () => _deleteTheme(context, ref, theme, activeId),
                    ),
                  ),
              ],
            );
          },
        ),
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerRight,
          child: TextButton.icon(
            onPressed: () => context.push(
              '/settings/theme-editor',
              extra: (starting: activeTheme, editing: null),
            ),
            icon: const Icon(Icons.add),
            label: const Text('New theme'),
          ),
        ),
      ],
    );
  }

  Future<void> _deleteTheme(
    BuildContext context,
    WidgetRef ref,
    AppThemeDefinition theme,
    String activeId,
  ) async {
    final confirmed = await showAdaptiveConfirm(
      context,
      title: 'Delete "${theme.name}"?',
      message:
          'This removes the theme from every device that shares this install.',
      confirmLabel: 'Delete',
      destructive: true,
    );
    if (!confirmed) return;
    ref.read(themeCatalogProvider.notifier).remove(theme.id);
    if (activeId == theme.id) {
      ref.read(activeThemeIdProvider.notifier).select(kSystemThemeId);
    }
  }
}

/// The way into the layout editor — offered on windows wide enough for the
/// layout it edits.
class LayoutSettingsSection extends ConsumerWidget {
  const LayoutSettingsSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final wide = MediaQuery.sizeOf(context).width >= kLayoutEditorMinWidth;
    final rules = ref.watch(layoutRulesProvider);
    final custom =
        ref.watch(layoutConfigProvider) != rules.defaults.normalize(rules);
    return Card(
      margin: EdgeInsets.zero,
      child: ListTile(
        enabled: wide,
        leading: const Icon(Icons.dashboard_customize_outlined),
        title: const Text('Customize layout'),
        subtitle: Text(
          !wide
              ? 'Widen the window to edit the layout.'
              : custom
              ? 'Using your own layout on every server.'
              : 'Move, resize and hide panes and buttons in the main view.',
        ),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => context.push('/settings/layout'),
      ),
    );
  }
}

/// One theme to pick, shown as the main view in its colors. [themes] is two
/// for "Match system": each shows half.
class _ThemeOption extends StatelessWidget {
  const _ThemeOption({
    required this.name,
    required this.themes,
    required this.selected,
    required this.onTap,
    this.subtitle,
    this.onEdit,
    this.onDelete,
  });

  final String name;
  final String? subtitle;
  final List<AppThemeDefinition> themes;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Semantics(
      selected: selected,
      button: true,
      child: Card(
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(Corner.card),
          side: BorderSide(
            color: selected ? scheme.primary : scheme.outlineVariant,
            width: selected ? 2 : 1,
          ),
        ),
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(Gap.s),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  height: 104,
                  child: ThemeMiniatureFrame(
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        for (final (index, shown) in themes.indexed)
                          ClipPath(
                            clipper: index == 0 ? null : const _LowerHalf(),
                            child: ThemeMiniature(theme: shown),
                          ),
                      ],
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(left: Gap.xs, top: Gap.s),
                  child: ConstrainedBox(
                    // As tall as a row with buttons, so the cards line up.
                    constraints: const BoxConstraints(minHeight: 44),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.titleSmall,
                              ),
                              if (subtitle case final subtitle?)
                                Text(
                                  subtitle,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: scheme.onSurfaceVariant,
                                  ),
                                ),
                            ],
                          ),
                        ),
                        if (onEdit != null)
                          IconButton(
                            icon: const Icon(Icons.edit_outlined, size: 18),
                            tooltip: 'Edit',
                            visualDensity: VisualDensity.compact,
                            onPressed: onEdit,
                          ),
                        if (onDelete != null)
                          IconButton(
                            icon: const Icon(Icons.delete_outline, size: 18),
                            tooltip: 'Delete',
                            visualDensity: VisualDensity.compact,
                            onPressed: onDelete,
                          ),
                        if (selected)
                          Icon(Icons.check, size: 20, color: scheme.primary),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The half under the diagonal, for a theme drawn over another.
class _LowerHalf extends CustomClipper<Path> {
  const _LowerHalf();

  @override
  Path getClip(Size size) => Path()
    ..moveTo(size.width * 0.62, 0)
    ..lineTo(size.width, 0)
    ..lineTo(size.width, size.height)
    ..lineTo(size.width * 0.38, size.height)
    ..close();

  @override
  bool shouldReclip(_LowerHalf oldClipper) => false;
}
