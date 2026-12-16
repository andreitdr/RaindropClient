import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/layout/layout_controller.dart';
import '../../../core/storage/app_prefs.dart';
import '../../../core/theme/theme_controller.dart';
import '../../../core/theme/theme_definition.dart';
import '../../../core/widgets/adaptive.dart';
import '../screens/layout_editor_screen.dart';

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
        Card(
          margin: EdgeInsets.zero,
          child: Column(
            children: [
              _ThemeOptionTile(
                name: 'Match system',
                subtitle: 'Follows your OS light/dark setting',
                swatch: null,
                selected: activeId == kSystemThemeId,
                onTap: () => ref
                    .read(activeThemeIdProvider.notifier)
                    .select(kSystemThemeId),
              ),
              for (final theme in catalog) ...[
                const Divider(height: 1),
                _ThemeOptionTile(
                  name: theme.name,
                  subtitle: theme.isBuiltIn ? null : 'Custom',
                  swatch: theme.seedColor,
                  selected: activeId == theme.id,
                  onTap: () =>
                      ref.read(activeThemeIdProvider.notifier).select(theme.id),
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
              ],
            ],
          ),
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

class _ThemeOptionTile extends StatelessWidget {
  const _ThemeOptionTile({
    required this.name,
    required this.selected,
    required this.onTap,
    this.subtitle,
    this.swatch,
    this.onEdit,
    this.onDelete,
  });

  final String name;
  final String? subtitle;
  final Color? swatch;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ListTile(
      onTap: onTap,
      leading: swatch == null
          ? const Icon(Icons.brightness_auto)
          : Container(
              width: 24,
              height: 24,
              decoration: BoxDecoration(color: swatch, shape: BoxShape.circle),
            ),
      title: Text(name),
      subtitle: subtitle == null ? null : Text(subtitle!),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (onEdit != null)
            IconButton(
              icon: const Icon(Icons.edit_outlined, size: 20),
              tooltip: 'Edit',
              onPressed: onEdit,
            ),
          if (onDelete != null)
            IconButton(
              icon: const Icon(Icons.delete_outline, size: 20),
              tooltip: 'Delete',
              onPressed: onDelete,
            ),
          if (selected) Icon(Icons.check, color: scheme.primary),
        ],
      ),
    );
  }
}
