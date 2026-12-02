import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../providers/lyrics_provider.dart';
import '../../providers/player_provider.dart';
import '../../providers/providers.dart';
import '../../services/lyrics_service.dart';
import '../../theme/colors.dart';
import '../../theme/text_styles.dart';
import '../../utils/format_duration.dart';
import '../common/cover_image.dart';

/// Persistent Now Playing & live lyrics dock for ultra-wide car landscapes.
class NowPlayingPanel extends ConsumerWidget {
  final VoidCallback? onCollapse;

  const NowPlayingPanel({super.key, this.onCollapse});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = AppColors.of(context);
    final player = ref.watch(playerProvider);
    final song = player.currentSong;

    if (song == null) return const SizedBox.shrink();

    final lyricsState = ref.watch(currentLyricsProvider);
    final baseUrl = ref.read(apiClientProvider).baseUrl;
    final coverUrl =
        song.coverImage != null ? '$baseUrl${song.coverImage}' : null;

    final progressValue = player.duration.inMilliseconds > 0
        ? (player.position.inMilliseconds / player.duration.inMilliseconds)
            .clamp(0.0, 1.0)
        : 0.0;

    return Container(
      width: 340,
      decoration: BoxDecoration(
        color: colors.surface,
        border: Border(left: BorderSide(color: colors.divider)),
      ),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
            child: Row(
              children: [
                Icon(Icons.graphic_eq, size: 18, color: colors.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '正在播放',
                    style: AppTextStyles.titleMedium(context),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.open_in_full, size: 20),
                  tooltip: '全屏播放页',
                  onPressed: () => context.push('/song/${song.id}'),
                ),
                if (onCollapse != null)
                  IconButton(
                    icon: const Icon(Icons.chevron_right, size: 22),
                    tooltip: '收起侧边栏',
                    onPressed: onCollapse,
                  ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                children: [
                  GestureDetector(
                    onTap: () => context.push('/song/${song.id}'),
                    child: CoverImage(
                      imageUrl: coverUrl,
                      size: 168,
                      iconSize: 56,
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    song.title,
                    style: AppTextStyles.titleLarge(context),
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${song.artist} · ${song.album}',
                    style: AppTextStyles.bodySmall(context),
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 14),
                  Expanded(
                    child: _buildLyricsPreview(context, ref, colors, player, lyricsState),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Text(
                        formatDuration(player.position),
                        style: AppTextStyles.bodySmall(context),
                      ),
                      Expanded(
                        child: Slider(
                          value: progressValue,
                          onChanged: (v) {
                            final pos = Duration(
                              milliseconds:
                                  (v * player.duration.inMilliseconds).round(),
                            );
                            ref.read(playerProvider.notifier).seek(pos);
                          },
                        ),
                      ),
                      Text(
                        formatDuration(player.duration),
                        style: AppTextStyles.bodySmall(context),
                      ),
                    ],
                  ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      IconButton(
                        icon: Icon(
                          _playModeIcon(player.playMode),
                          color: colors.textSecondary,
                        ),
                        onPressed: () =>
                            ref.read(playerProvider.notifier).cyclePlayMode(),
                      ),
                      IconButton(
                        icon: const Icon(Icons.skip_previous, size: 30),
                        color: colors.textPrimary,
                        onPressed: () =>
                            ref.read(playerProvider.notifier).previous(),
                      ),
                      Container(
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: colors.primary,
                        ),
                        child: IconButton(
                          icon: Icon(
                            player.isPlaying ? Icons.pause : Icons.play_arrow,
                            color: Colors.white,
                            size: 30,
                          ),
                          onPressed: () =>
                              ref.read(playerProvider.notifier).togglePlay(),
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.skip_next, size: 30),
                        color: colors.textPrimary,
                        onPressed: () =>
                            ref.read(playerProvider.notifier).next(),
                      ),
                      IconButton(
                        icon: Icon(
                          Icons.fullscreen,
                          color: colors.textSecondary,
                        ),
                        onPressed: () => context.push('/song/${song.id}'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLyricsPreview(
    BuildContext context,
    WidgetRef ref,
    AppColors colors,
    PlayerState player,
    LyricsState lyricsState,
  ) {
    final song = player.currentSong;
    if (song == null) return const SizedBox.shrink();

    if (lyricsState.isLoading || lyricsState.songId != song.id) {
      return Center(
        child: Text(
          '歌词同步中...',
          style: AppTextStyles.bodySmall(context),
        ),
      );
    }

    final lines = lyricsState.lines;
    if (lines.isEmpty) {
      return Center(
        child: Text(
          '暂无歌词',
          style: AppTextStyles.bodySmall(context),
        ),
      );
    }

    final activeIndex = LyricsService.findActiveLyricIndex(
      lines,
      player.position,
    );
    final start = (activeIndex - 1).clamp(0, lines.length - 1);
    final end = (start + 4).clamp(0, lines.length);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: colors.surfaceVariant.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          for (var i = start; i < end; i++)
            GestureDetector(
              onTap: () =>
                  ref.read(playerProvider.notifier).seek(lines[i].timestamp),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Text(
                  lines[i].text,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: i == activeIndex ? 14 : 12,
                    fontWeight:
                        i == activeIndex ? FontWeight.w600 : FontWeight.normal,
                    color: i == activeIndex
                        ? colors.primary
                        : colors.textSecondary,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  IconData _playModeIcon(PlayMode mode) {
    switch (mode) {
      case PlayMode.sequential:
        return Icons.arrow_forward;
      case PlayMode.loopAll:
        return Icons.repeat;
      case PlayMode.loopOne:
        return Icons.repeat_one;
      case PlayMode.shuffle:
        return Icons.shuffle;
    }
  }
}
