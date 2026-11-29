import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/router/app_router.dart';
import 'core/theme/theme_controller.dart';
import 'features/notifications/controllers/notifications_binding.dart';
import 'features/settings/controllers/residency_binding.dart';

class RaindropApp extends ConsumerWidget {
  const RaindropApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // What closing the window does on a desktop, for the life of the app.
    ref.watch(appResidencyBindingProvider);
    // Following every server for its notifications, and opening the one the
    // person tapped.
    ref.watch(notificationsBindingProvider);

    final activeId = ref.watch(activeThemeIdProvider);
    final catalog = ref.watch(themeCatalogProvider);
    final platformBrightness = MediaQuery.platformBrightnessOf(context);
    final theme = resolveActiveTheme(
      activeId: activeId,
      catalog: catalog,
      platformBrightness: platformBrightness,
    );

    return MaterialApp.router(
      title: 'Raindrop',
      debugShowCheckedModeBanner: false,
      theme: theme.toThemeData(),
      routerConfig: appRouter,
    );
  }
}
