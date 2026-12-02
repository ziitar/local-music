import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../providers/player_provider.dart';
import '../../providers/providers.dart';
import '../../theme/colors.dart';
import '../../utils/format_duration.dart';
import '../../utils/responsive.dart';
import '../common/cover_image.dart';

/// Adaptive player bar shown at the bottom of the app shell.
class PlayerBar extends ConsumerWidget {
  const PlayerBar({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = AppColors.of(context);
    final player = ref.watch(playerProvider);
    final song = player.currentSong;

    if (song == null) return const SizedBox.shrink();

    final baseUrl = ref.read(apiClientProvider).baseUrl;
    final coverUrl = song.coverImage != null ? '$baseUrl${song.coverImage}' : null;

    return LayoutBuilder(
      builder: (context, constraints) {
        final responsive = AppResponsive.fromConstraints(constraints);
        final progressValue = player.duration.inMilliseconds > 0
            ? (player.position.inMilliseconds / player.duration.inMilliseconds)
                .clamp(0.0, 1.0)
            : 0.0;

        if (constraints.maxWidth >= 680) {
          return _buildWideBar(
            context,
            ref,
            colors,
            player,
            song.id,
            song.title,
            song.artist,
            coverUrl,
            progressValue,
            responsive,
          );
        }

        return _buildCompactBar(
          context,
          ref,
          colors,
          player,
          song.id,
          song.title,
          song.artist,
          coverUrl,
          progressValue,
          constraints.maxWidth,
        );
      },
    );
  }

  Widget _buildWideBar(
    BuildContext context,
    WidgetRef ref,
    AppColors colors,
    PlayerState player,
    int songId,
    String title,
    String artist,
    String? coverUrl,
    double progressValue,
    AppResponsive responsive,
  ) {
    final coverSize = responsive.scale(48).clamp(44.0, 56.0);
    final iconSize = responsive.scale(24).clamp(22.0, 28.0);

    return Material(
      color: colors.surfaceVariant,
      child: InkWell(
        onTap: () => context.push('/song/$songId'),
        child: Container(
          padding: EdgeInsets.symmetric(
            horizontal: responsive.scale(16),
            vertical: responsive.scale(8),
          ),
          decoration: BoxDecoration(
            border: Border(top: BorderSide(color: colors.divider)),
          ),
          child: Row(
            children: [
              CoverImage(
                imageUrl: coverUrl,
                size: coverSize,
                iconSize: coverSize * 0.5,
                borderRadius: BorderRadius.circular(8),
              ),
              const SizedBox(width: 12),
              Expanded(
                flex: 3,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        color: colors.textPrimary,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      artist,
                      style: TextStyle(
                        color: colors.textSecondary,
                        fontSize: 12,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              IconButton(
                icon: Icon(Icons.skip_previous, color: colors.textPrimary),
                iconSize: iconSize,
                onPressed: () => ref.read(playerProvider.notifier).previous(),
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
                  ),
                  iconSize: iconSize,
                  onPressed: () => ref.read(playerProvider.notifier).togglePlay(),
                ),
              ),
              IconButton(
                icon: Icon(Icons.skip_next, color: colors.textPrimary),
                iconSize: iconSize,
                onPressed: () => ref.read(playerProvider.notifier).next(),
              ),
              if (responsive.width >= 820)
                IconButton(
                  icon: Icon(
                    _playModeIcon(player.playMode),
                    color: colors.textSecondary,
                  ),
                  iconSize: 20,
                  onPressed: () =>
                      ref.read(playerProvider.notifier).cyclePlayMode(),
                ),
              const SizedBox(width: 8),
              Expanded(
                flex: 3,
                child: Row(
                  children: [
                    Text(
                      formatDuration(player.position),
                      style: TextStyle(color: colors.textTertiary, fontSize: 11),
                    ),
                    Expanded(
                      child: SliderTheme(
                        data: SliderThemeData(
                          activeTrackColor: colors.primary,
                          inactiveTrackColor: colors.divider,
                          thumbColor: colors.primary,
                          thumbShape: const RoundSliderThumbShape(
                            enabledThumbRadius: 5,
                          ),
                          overlayShape: const RoundSliderOverlayShape(
                            overlayRadius: 12,
                          ),
                          trackHeight: 3,
                        ),
                        child: Slider(
                          value: progressValue,
                          onChanged: (value) {
                            final pos = Duration(
                              milliseconds:
                                  (value * player.duration.inMilliseconds)
                                      .round(),
                            );
                            ref.read(playerProvider.notifier).seek(pos);
                          },
                        ),
                      ),
                    ),
                    Text(
                      formatDuration(player.duration),
                      style: TextStyle(color: colors.textTertiary, fontSize: 11),
                    ),
                  ],
                ),
              ),
              IconButton(
                icon: Icon(Icons.open_in_full, color: colors.textSecondary),
                iconSize: 20,
                tooltip: '播放详情',
                onPressed: () => context.push('/song/$songId'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCompactBar(
    BuildContext context,
    WidgetRef ref,
    AppColors colors,
    PlayerState player,
    int songId,
    String title,
    String artist,
    String? coverUrl,
    double progressValue,
    double maxWidth,
  ) {
    return GestureDetector(
      onTap: () => context.push('/song/$songId'),
      child: Container(
        decoration: BoxDecoration(
          color: colors.surfaceVariant,
          border: Border(top: BorderSide(color: colors.divider)),
        ),
        padding: const EdgeInsets.fromLTRB(12, 2, 8, 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SliderTheme(
              data: SliderThemeData(
                activeTrackColor: colors.primary,
                inactiveTrackColor: colors.divider,
                thumbColor: colors.primary,
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 4),
                overlayShape: const RoundSliderOverlayShape(overlayRadius: 8),
                trackHeight: 2,
              ),
              child: SizedBox(
                height: 18,
                child: Slider(
                  value: progressValue,
                  onChanged: (value) {
                    final pos = Duration(
                      milliseconds:
                          (value * player.duration.inMilliseconds).round(),
                    );
                    ref.read(playerProvider.notifier).seek(pos);
                  },
                ),
              ),
            ),
            Row(
              children: [
                if (maxWidth >= 220) ...[
                  CoverImage(
                    imageUrl: coverUrl,
                    size: maxWidth < 300 ? 32 : 40,
                    iconSize: maxWidth < 300 ? 16 : 20,
                    borderRadius: BorderRadius.circular(4),
                  ),
                  const SizedBox(width: 8),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        title,
                        style: TextStyle(
                          color: colors.textPrimary,
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        artist,
                        style: TextStyle(
                          color: colors.textSecondary,
                          fontSize: 11,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                if (maxWidth >= 380) ...[
                  const SizedBox(width: 6),
                  Text(
                    '${formatDuration(player.position)} / ${formatDuration(player.duration)}',
                    style: TextStyle(color: colors.textTertiary, fontSize: 11),
                  ),
                ],
                if (maxWidth >= 460)
                  IconButton(
                    icon: Icon(Icons.skip_previous, color: colors.textPrimary),
                    visualDensity: VisualDensity.compact,
                    onPressed: () =>
                        ref.read(playerProvider.notifier).previous(),
                  ),
                IconButton(
                  icon: Icon(
                    player.isPlaying ? Icons.pause : Icons.play_arrow,
                    color: colors.textPrimary,
                  ),
                  padding: maxWidth < 300 ? EdgeInsets.zero : null,
                  constraints: maxWidth < 300
                      ? const BoxConstraints(minWidth: 32, minHeight: 32)
                      : null,
                  visualDensity: VisualDensity.compact,
                  onPressed: () =>
                      ref.read(playerProvider.notifier).togglePlay(),
                ),
                IconButton(
                  icon: Icon(Icons.skip_next, color: colors.textPrimary),
                  padding: maxWidth < 300 ? EdgeInsets.zero : null,
                  constraints: maxWidth < 300
                      ? const BoxConstraints(minWidth: 32, minHeight: 32)
                      : null,
                  visualDensity: VisualDensity.compact,
                  onPressed: () => ref.read(playerProvider.notifier).next(),
                ),
              ],
            ),
          ],
        ),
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
