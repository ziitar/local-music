import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../providers/player_provider.dart';
import '../../theme/colors.dart';
import '../player/now_playing_panel.dart';
import '../player/player_bar.dart';

/// Main app shell that adapts between bottom navigation (compact/split)
/// and side navigation rail + optional ultra-wide Now Playing dock (car/desktop).
class AppShell extends ConsumerStatefulWidget {
  final Widget child;

  const AppShell({super.key, required this.child});

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell> {
  bool _dockExpanded = true;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final selectedIndex = _currentIndex(context);
    final hasSong = ref.watch(
      playerProvider.select((p) => p.currentSong != null),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final height = constraints.maxHeight;

        // Compact / narrow split-screen (< 600dp): bottom NavigationBar + PlayerBar
        if (width < 600) {
          return Scaffold(
            body: SafeArea(
              bottom: false,
              child: Column(
                children: [
                  Expanded(child: widget.child),
                  const PlayerBar(),
                ],
              ),
            ),
            bottomNavigationBar: NavigationBar(
              height: height < 500 ? 60 : null,
              selectedIndex: selectedIndex,
              onDestinationSelected: (index) => _onTap(context, index),
              backgroundColor: colors.surface,
              indicatorColor: colors.primary.withValues(alpha: 0.2),
              destinations: _navDestinations(colors),
            ),
          );
        }

        // Wide / ultra-wide landscape (car head unit or medium+ split-screen)
        final extendedRail = width >= 1120;
        final canShowDock = hasSong && width >= 1120 && height >= 460;
        final showDock = canShowDock && _dockExpanded;

        return Scaffold(
          body: SafeArea(
            child: Row(
              children: [
                _buildNavigationRail(
                  context,
                  colors,
                  selectedIndex,
                  extended: extendedRail,
                  compactHeight: height < 460,
                  canShowDock: canShowDock,
                  showDock: showDock,
                ),
                VerticalDivider(width: 1, color: colors.divider),
                Expanded(
                  child: Column(
                    children: [
                      Expanded(child: widget.child),
                      if (!showDock) const PlayerBar(),
                    ],
                  ),
                ),
                if (showDock)
                  NowPlayingPanel(
                    onCollapse: () => setState(() => _dockExpanded = false),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildNavigationRail(
    BuildContext context,
    AppColors colors,
    int selectedIndex, {
    required bool extended,
    required bool compactHeight,
    required bool canShowDock,
    required bool showDock,
  }) {
    return Container(
      color: colors.surface,
      child: LayoutBuilder(
        builder: (context, railConstraints) {
          final railHeight = math.max(railConstraints.maxHeight, 320.0);
          return SingleChildScrollView(
            child: SizedBox(
              height: railHeight,
              child: NavigationRail(
                  extended: extended,
                  minWidth: 72,
                  minExtendedWidth: 176,
                  selectedIndex: selectedIndex,
                  onDestinationSelected: (index) => _onTap(context, index),
                  backgroundColor: colors.surface,
                  indicatorColor: colors.primary.withValues(alpha: 0.2),
                  labelType: extended
                      ? NavigationRailLabelType.none
                      : (compactHeight
                          ? NavigationRailLabelType.selected
                          : NavigationRailLabelType.all),
                  leading: Padding(
                    padding: EdgeInsets.symmetric(
                      vertical: compactHeight ? 8 : 16,
                      horizontal: extended ? 16 : 8,
                    ),
                    child: extended
                        ? Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.music_note, color: colors.primary, size: 26),
                              const SizedBox(width: 10),
                              Text(
                                'Local Music',
                                style: TextStyle(
                                  color: colors.textPrimary,
                                  fontWeight: FontWeight.bold,
                                  fontSize: 16,
                                ),
                              ),
                            ],
                          )
                        : Icon(Icons.music_note, color: colors.primary, size: 26),
                  ),
                  trailing: canShowDock && !showDock
                      ? Expanded(
                          child: Align(
                            alignment: Alignment.bottomCenter,
                            child: Padding(
                              padding: const EdgeInsets.only(bottom: 12),
                              child: IconButton(
                                icon: Icon(
                                  Icons.queue_music,
                                  color: colors.primary,
                                ),
                                tooltip: '展开正在播放面板',
                                onPressed: () =>
                                    setState(() => _dockExpanded = true),
                              ),
                            ),
                          ),
                        )
                      : null,
                  destinations: [
                    NavigationRailDestination(
                      icon: const Icon(Icons.home_outlined),
                      selectedIcon: Icon(Icons.home, color: colors.primary),
                      label: const Text('首页'),
                    ),
                    NavigationRailDestination(
                      icon: const Icon(Icons.library_music_outlined),
                      selectedIcon:
                          Icon(Icons.library_music, color: colors.primary),
                      label: const Text('曲库'),
                    ),
                    NavigationRailDestination(
                      icon: const Icon(Icons.search_outlined),
                      selectedIcon: Icon(Icons.search, color: colors.primary),
                      label: const Text('搜索'),
                    ),
                    NavigationRailDestination(
                      icon: const Icon(Icons.settings_outlined),
                      selectedIcon:
                          Icon(Icons.settings, color: colors.primary),
                      label: const Text('设置'),
                    ),
                  ],
                ),
            ),
          );
        },
      ),
    );
  }

  List<NavigationDestination> _navDestinations(AppColors colors) {
    return [
      NavigationDestination(
        icon: const Icon(Icons.home_outlined),
        selectedIcon: Icon(Icons.home, color: colors.primary),
        label: '首页',
      ),
      NavigationDestination(
        icon: const Icon(Icons.library_music_outlined),
        selectedIcon: Icon(Icons.library_music, color: colors.primary),
        label: '曲库',
      ),
      NavigationDestination(
        icon: const Icon(Icons.search_outlined),
        selectedIcon: Icon(Icons.search, color: colors.primary),
        label: '搜索',
      ),
      NavigationDestination(
        icon: const Icon(Icons.settings_outlined),
        selectedIcon: Icon(Icons.settings, color: colors.primary),
        label: '设置',
      ),
    ];
  }

  int _currentIndex(BuildContext context) {
    final location = GoRouterState.of(context).matchedLocation;
    if (location == '/') return 0;
    if (location == '/library') return 1;
    if (location == '/search') return 2;
    if (location == '/settings') return 3;
    return 0;
  }

  void _onTap(BuildContext context, int index) {
    switch (index) {
      case 0:
        context.go('/');
        break;
      case 1:
        context.go('/library');
        break;
      case 2:
        context.go('/search');
        break;
      case 3:
        context.go('/settings');
        break;
    }
  }
}
