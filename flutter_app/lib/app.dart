import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'theme/app_theme.dart';
import 'app_router.dart';
import 'providers/settings_provider.dart';
import 'utils/responsive.dart';

/// Root app widget.
class LocalMusicApp extends ConsumerWidget {
  const LocalMusicApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final router = ref.watch(routerProvider);
    final themeMode = ref.watch(themeModeProvider);

    return MaterialApp.router(
      title: 'Local Music',
      theme: AppTheme.lightTheme,
      darkTheme: AppTheme.darkTheme,
      themeMode: themeMode,
      routerConfig: router,
      debugShowCheckedModeBanner: false,
      builder: (context, child) {
        if (child == null) return const SizedBox.shrink();
        final media = MediaQuery.of(context);
        final responsive = AppResponsive(
          width: media.size.width,
          height: media.size.height,
        );
        final baseScale = media.textScaler.scale(1.0);
        final effectiveScale = (baseScale * responsive.textScale).clamp(0.85, 1.4);
        return MediaQuery(
          data: media.copyWith(
            textScaler: TextScaler.linear(effectiveScale),
          ),
          child: child,
        );
      },
    );
  }
}
