import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../models/play_history.dart';
import '../providers/history_provider.dart';
import '../providers/player_provider.dart';
import '../theme/colors.dart';
import '../theme/text_styles.dart';
import '../utils/responsive.dart';
import '../widgets/common/song_list_tile.dart';

class HomePage extends ConsumerWidget {
  const HomePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final historyState = ref.watch(playHistoryProvider);
    final history = historyState.items;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Local Music'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: '刷新',
            onPressed: () => ref.read(playHistoryProvider.notifier).refresh(),
          ),
          IconButton(
            icon: const Icon(Icons.search),
            onPressed: () => context.go('/search'),
          ),
        ],
      ),
      body: historyState.isLoading && history.isEmpty
          ? const Center(child: CircularProgressIndicator())
          : LayoutBuilder(
              builder: (context, constraints) {
                final responsive = AppResponsive.fromConstraints(constraints);
                final pad = responsive.pagePadding;

                return RefreshIndicator(
                  onRefresh: () =>
                      ref.read(playHistoryProvider.notifier).refresh(),
                  child: ListView(
                    padding: EdgeInsets.all(pad),
                    children: [
                      Text('曲库', style: AppTextStyles.titleLarge(context)),
                      SizedBox(height: responsive.scale(12)),
                      _buildQuickAccess(context, responsive),
                      SizedBox(height: responsive.scale(24)),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              '最近播放',
                              style: AppTextStyles.titleLarge(context),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (history.isNotEmpty) ...[
                            const SizedBox(width: 8),
                            Text(
                              '${history.length} 条记录',
                              style: AppTextStyles.bodySmall(context),
                            ),
                          ],
                        ],
                      ),
                      SizedBox(height: responsive.scale(12)),
                      if (history.isEmpty)
                        _buildEmptyHistory(context)
                      else if (responsive.width >= 700)
                        _buildHistoryGrid(
                          context,
                          ref,
                          history,
                          responsive,
                        )
                      else
                        ..._buildHistoryList(context, ref, history),
                    ],
                  ),
                );
              },
            ),
    );
  }

  Widget _buildQuickAccess(BuildContext context, AppResponsive responsive) {
    final cards = [
      _QuickAccessData(
        icon: Icons.person,
        label: '歌手',
        onTap: () => context.push('/artists'),
      ),
      _QuickAccessData(
        icon: Icons.album,
        label: '专辑',
        onTap: () => context.push('/albums'),
      ),
      _QuickAccessData(
        icon: Icons.playlist_play,
        label: '歌单',
        onTap: () => context.push('/playlists'),
      ),
    ];

    if (responsive.isWide) {
      return Align(
        alignment: Alignment.centerLeft,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: Row(
            children: [
              for (var i = 0; i < cards.length; i++) ...[
                if (i > 0) const SizedBox(width: 16),
                Expanded(
                  child: _QuickAccessCard(
                    data: cards[i],
                    verticalPadding: responsive.scale(22),
                    iconSize: responsive.scale(34),
                  ),
                ),
              ],
            ],
          ),
        ),
      );
    }

    if (responsive.width < 260) {
      return Column(
        children: [
          for (var i = 0; i < cards.length; i++) ...[
            if (i > 0) const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: _QuickAccessCard(
                data: cards[i],
                verticalPadding: 12,
                iconSize: 24,
              ),
            ),
          ],
        ],
      );
    }

    return Row(
      children: [
        for (var i = 0; i < cards.length; i++) ...[
          if (i > 0) SizedBox(width: responsive.isVeryNarrow ? 8 : 12),
          Expanded(
            child: _QuickAccessCard(
              data: cards[i],
              verticalPadding: responsive.isShort ? 14 : 20,
              iconSize: responsive.isVeryNarrow ? 26 : 32,
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildEmptyHistory(BuildContext context) {
    final colors = AppColors.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 32, horizontal: 16),
      decoration: BoxDecoration(
        color: colors.surfaceVariant.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Center(
        child: Text(
          '暂无最近播放记录，去曲库播放一首歌吧',
          style: AppTextStyles.bodyMedium(context),
        ),
      ),
    );
  }

  List<Widget> _buildHistoryList(
    BuildContext context,
    WidgetRef ref,
    List<PlayHistory> history,
  ) {
    final visible = history.take(15).toList();
    final queue = visible.map((h) => h.toSong()).toList();
    return ListTile.divideTiles(
      context: context,
      tiles: visible.asMap().entries.map((entry) {
        final h = entry.value;
        return SongListTile(
          title: h.title,
          artist: h.artist,
          duration: h.duration,
          onTap: () {
            ref.read(playerProvider.notifier).playSong(
                  queue[entry.key],
                  queue: queue,
                  index: entry.key,
                );
          },
        );
      }),
    ).toList();
  }

  Widget _buildHistoryGrid(
    BuildContext context,
    WidgetRef ref,
    List<PlayHistory> history,
    AppResponsive responsive,
  ) {
    final visible = history.take(20).toList();
    final queue = visible.map((h) => h.toSong()).toList();
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: responsive.listGridMaxExtent,
        mainAxisExtent: 74 * responsive.uiScale,
        crossAxisSpacing: 12,
        mainAxisSpacing: 10,
      ),
      itemCount: visible.length,
      itemBuilder: (context, index) {
        final h = visible[index];
        return SongListTile(
          title: h.title,
          artist: h.artist,
          duration: h.duration,
          asCard: true,
          onTap: () {
            ref.read(playerProvider.notifier).playSong(
                  queue[index],
                  queue: queue,
                  index: index,
                );
          },
        );
      },
    );
  }
}

class _QuickAccessData {
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  const _QuickAccessData({
    required this.icon,
    required this.label,
    required this.onTap,
  });
}

class _QuickAccessCard extends StatelessWidget {
  final _QuickAccessData data;
  final double verticalPadding;
  final double iconSize;

  const _QuickAccessCard({
    required this.data,
    required this.verticalPadding,
    required this.iconSize,
  });

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return InkWell(
      onTap: data.onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: EdgeInsets.symmetric(vertical: verticalPadding, horizontal: 8),
        decoration: BoxDecoration(
          color: colors.surfaceVariant,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(data.icon, color: colors.primary, size: iconSize),
            const SizedBox(height: 8),
            Text(
              data.label,
              style: AppTextStyles.bodyMedium(context),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
      ),
    );
  }
}
