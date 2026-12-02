import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/lyrics.dart';
import '../models/song.dart';
import '../providers/lyrics_provider.dart';
import '../providers/player_provider.dart';
import '../providers/providers.dart';
import '../services/lyrics_service.dart';
import '../theme/colors.dart';
import '../theme/text_styles.dart';
import '../utils/format_duration.dart';
import '../utils/responsive.dart';
import '../widgets/common/add_to_playlist_sheet.dart';
import '../widgets/common/cover_image.dart';

/// View mode for the song detail page.
enum _ViewMode { cover, lyrics }

class SongDetailPage extends ConsumerStatefulWidget {
  final int id;
  const SongDetailPage({super.key, required this.id});

  @override
  ConsumerState<SongDetailPage> createState() => _SongDetailPageState();
}

class _SongDetailPageState extends ConsumerState<SongDetailPage> {
  Song? _song;
  bool _songLoading = true;
  String? _songError;
  int? _requestedSongId;
  _ViewMode _viewMode = _ViewMode.cover;

  // Lyrics auto-scroll
  static const double _estimatedLyricExtent = 56;
  final ScrollController _lyricsScrollController = ScrollController();
  List<LyricLine> _boundLyrics = const [];
  List<GlobalKey> _lyricKeys = [];
  int _activeLyricIndex = -1;
  bool _userScrolling = false;
  Timer? _userScrollTimer;
  int _songLoadToken = 0;

  @override
  void initState() {
    super.initState();
    final playerSong = ref.read(playerProvider).currentSong;
    final initialId = playerSong?.id ?? widget.id;
    unawaited(
      _loadSong(
        initialId,
        immediateSong: playerSong?.id == initialId ? playerSong : null,
      ),
    );
  }

  @override
  void didUpdateWidget(covariant SongDetailPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.id != widget.id) {
      final playerSong = ref.read(playerProvider).currentSong;
      unawaited(
        _loadSong(
          widget.id,
          immediateSong: playerSong?.id == widget.id ? playerSong : null,
        ),
      );
    }
  }

  Future<void> _loadSong(int songId, {Song? immediateSong}) async {
    final token = ++_songLoadToken;
    final visibleSong = immediateSong ?? (_song?.id == songId ? _song : null);

    setState(() {
      _requestedSongId = songId;
      _songLoading = visibleSong == null;
      _songError = null;
      _song = visibleSong;
    });

    if (visibleSong != null) {
      unawaited(
        ref.read(currentLyricsProvider.notifier).loadForSong(visibleSong),
      );
    }

    try {
      final api = ref.read(apiClientProvider);
      final song = await api.getSong(songId);
      if (!mounted || token != _songLoadToken) return;

      final shouldLoadLyrics =
          visibleSong == null ||
          visibleSong.title != song.title ||
          visibleSong.artist != song.artist;

      setState(() {
        _song = song;
        _songLoading = false;
      });

      if (shouldLoadLyrics) {
        unawaited(ref.read(currentLyricsProvider.notifier).loadForSong(song));
      }
    } catch (_) {
      if (!mounted || token != _songLoadToken) return;
      setState(() {
        _songLoading = false;
        _songError = '加载失败';
      });
    }
  }

  void _resetScrollForNewSong() {
    _userScrollTimer?.cancel();
    _userScrolling = false;
    _activeLyricIndex = -1;
    _boundLyrics = const [];
    _lyricKeys = [];
    if (_lyricsScrollController.hasClients) {
      _lyricsScrollController.jumpTo(0);
    }
  }

  void _syncLyricKeys(List<LyricLine> lines) {
    if (identical(_boundLyrics, lines)) return;
    _boundLyrics = lines;
    _lyricKeys = List.generate(lines.length, (_) => GlobalKey());
    _activeLyricIndex = -1;
  }

  @override
  void dispose() {
    _userScrollTimer?.cancel();
    _lyricsScrollController.dispose();
    super.dispose();
  }

  void _scrollToActiveLyric(int index) {
    if (_userScrolling) return;
    if (!_lyricsScrollController.hasClients) return;
    if (index < 0 || index >= _lyricKeys.length) return;

    final keyContext = _lyricKeys[index].currentContext;
    if (keyContext == null) {
      final position = _lyricsScrollController.position;
      final targetOffset =
          (index * _estimatedLyricExtent) -
          (position.viewportDimension / 2) +
          (_estimatedLyricExtent / 2);
      final clampedOffset = targetOffset
          .clamp(position.minScrollExtent, position.maxScrollExtent)
          .toDouble();
      _lyricsScrollController.animateTo(
        clampedOffset,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeInOut,
      );
      return;
    }

    Scrollable.ensureVisible(
      keyContext,
      alignment: 0.5,
      alignmentPolicy: ScrollPositionAlignmentPolicy.explicit,
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeInOut,
    );
  }

  void _onSwipe(DragEndDetails details) {
    if (details.primaryVelocity == null) return;

    setState(() {
      if (details.primaryVelocity! < 0) {
        // Swipe left: cover → lyrics
        _viewMode = _ViewMode.lyrics;
      } else {
        // Swipe right: lyrics → cover
        _viewMode = _ViewMode.cover;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<int?>(playerProvider.select((p) => p.currentSong?.id), (
      prevId,
      nextId,
    ) {
      if (nextId != null && nextId != _requestedSongId) {
        final nextSong = ref.read(playerProvider).currentSong;
        unawaited(_loadSong(nextId, immediateSong: nextSong));
      }
    });

    ref.listen<int?>(currentLyricsProvider.select((l) => l.songId), (
      prevSongId,
      nextSongId,
    ) {
      if (prevSongId != nextSongId) {
        _resetScrollForNewSong();
      }
    });

    final colors = AppColors.of(context);
    final player = ref.watch(playerProvider);
    final lyricsState = ref.watch(currentLyricsProvider);
    final playerSong = player.currentSong;

    // Prefer the API-enriched _song if it matches the player's current song;
    // otherwise fall back to player.currentSong (which updates immediately).
    final song =
        (_song != null && playerSong != null && _song!.id == playerSong.id)
        ? _song
        : (playerSong ?? _song);

    return Scaffold(
      appBar: AppBar(
        title: Text(song?.title ?? '歌曲'),
        backgroundColor: Colors.transparent,
        elevation: 0,
        actions: [
          if (song != null)
            IconButton(
              icon: const Icon(Icons.playlist_add),
              tooltip: '添加到歌单',
              onPressed: () {
                AddToPlaylistSheet.show(context, ref, songId: song.id);
              },
            ),
        ],
      ),
      extendBodyBehindAppBar: true,
      body: _songLoading && song == null
          ? const Center(child: CircularProgressIndicator())
          : song == null
          ? Center(child: Text(_songError ?? '加载失败'))
          : Stack(
              children: [
                // Layer 1: Blurred album cover background
                if (song.coverImage != null)
                  Positioned.fill(
                    child: Image.network(
                      key: ValueKey('background-${song.id}-${song.coverImage}'),
                      '${ref.read(apiClientProvider).baseUrl}${song.coverImage}',
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => const SizedBox.shrink(),
                    ),
                  ),
                // Layer 2: Blur + dark overlay for readability
                Positioned.fill(
                  child: Container(
                    color: colors.background.withValues(alpha: 0.75),
                  ),
                ),
                // Layer 3: Gradient tint
                Positioned.fill(
                  child: Container(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          colors.primaryDark.withValues(alpha: 0.3),
                          colors.background.withValues(alpha: 0.5),
                        ],
                      ),
                    ),
                  ),
                ),
                // Layer 4: Main content
                SafeArea(
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final responsive =
                          AppResponsive.fromConstraints(constraints);
                      final isWideSplit =
                          constraints.maxWidth >= 700 &&
                          constraints.maxHeight >= 340;

                      if (isWideSplit && _viewMode != _ViewMode.lyrics) {
                        return _buildWideSplitLayout(
                          song,
                          player,
                          lyricsState,
                          responsive,
                        );
                      }

                      return Column(
                        children: [
                          if (!isWideSplit) _buildViewIndicator(),
                          Expanded(
                            child: GestureDetector(
                              onHorizontalDragEnd: _onSwipe,
                              child: _buildCurrentView(
                                song,
                                player,
                                lyricsState,
                              ),
                            ),
                          ),
                          ConstrainedBox(
                            constraints: BoxConstraints(
                              maxWidth: isWideSplit ? 820 : double.infinity,
                            ),
                            child: _buildControls(
                              song,
                              player,
                              responsive,
                              isWideSplit: isWideSplit,
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ],
            ),
    );
  }

  Widget _buildWideSplitLayout(
    Song song,
    PlayerState player,
    LyricsState lyricsState,
    AppResponsive responsive,
  ) {
    final isShort = responsive.height < 520;
    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: responsive.pagePadding,
        vertical: isShort ? 8 : 16,
      ),
      child: Row(
        children: [
          Expanded(
            flex: 5,
            child: Column(
              children: [
                Expanded(
                  child: _buildWideCoverInfo(song, responsive),
                ),
                _buildControls(
                  song,
                  player,
                  responsive,
                  isWideSplit: true,
                ),
              ],
            ),
          ),
          SizedBox(width: responsive.scale(24)),
          Expanded(
            flex: 6,
            child: _buildLyricsView(song, player, lyricsState),
          ),
        ],
      ),
    );
  }

  Widget _buildWideCoverInfo(Song song, AppResponsive responsive) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final isCompactHeight = constraints.maxHeight < 250;
        if (isCompactHeight) {
          final coverSize = (constraints.maxHeight * 0.72).clamp(72.0, 140.0);
          return Center(
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                CoverImage(
                  key: ValueKey('cover-${song.id}-${song.coverImage}'),
                  imageUrl: song.coverImage != null
                      ? '${ref.read(apiClientProvider).baseUrl}${song.coverImage}'
                      : null,
                  size: coverSize,
                  iconSize: coverSize * 0.35,
                  borderRadius: BorderRadius.circular(12),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        song.title,
                        style: AppTextStyles.titleLarge(context),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        song.artist,
                        style: AppTextStyles.bodyMedium(context),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        song.album,
                        style: AppTextStyles.bodySmall(context),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          );
        }

        final coverSize = math
            .min(constraints.maxWidth * 0.62, constraints.maxHeight * 0.56)
            .clamp(120.0, 320.0);
        return Center(
          child: SingleChildScrollView(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Container(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(16),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.3),
                        blurRadius: 20,
                        offset: const Offset(0, 10),
                      ),
                    ],
                  ),
                  child: CoverImage(
                    key: ValueKey('cover-${song.id}-${song.coverImage}'),
                    imageUrl: song.coverImage != null
                        ? '${ref.read(apiClientProvider).baseUrl}${song.coverImage}'
                        : null,
                    size: coverSize,
                    iconSize: coverSize * 0.28,
                    borderRadius: BorderRadius.circular(16),
                  ),
                ),
                SizedBox(height: responsive.scale(20)),
                Text(
                  song.title,
                  style: AppTextStyles.headlineMedium(context),
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 6),
                Text(
                  song.artist,
                  style: AppTextStyles.bodyMedium(context),
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 2),
                Text(
                  song.album,
                  style: AppTextStyles.bodySmall(context),
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildViewIndicator() {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          _buildDot(_ViewMode.cover),
          const SizedBox(width: 8),
          _buildDot(_ViewMode.lyrics),
        ],
      ),
    );
  }

  Widget _buildDot(_ViewMode mode) {
    final colors = AppColors.of(context);
    final isActive = _viewMode == mode;
    return GestureDetector(
      onTap: () => setState(() => _viewMode = mode),
      child: Container(
        width: isActive ? 24 : 8,
        height: 8,
        decoration: BoxDecoration(
          color: isActive
              ? colors.primary
              : colors.textTertiary.withValues(alpha: 0.3),
          borderRadius: BorderRadius.circular(4),
        ),
      ),
    );
  }

  Widget _buildCurrentView(
    Song song,
    PlayerState player,
    LyricsState lyricsState,
  ) {
    switch (_viewMode) {
      case _ViewMode.cover:
        return _buildCoverView(song);
      case _ViewMode.lyrics:
        return _buildLyricsView(song, player, lyricsState);
    }
  }

  Widget _buildCoverView(Song song) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final coverSize = math
            .min(constraints.maxHeight * 0.45, constraints.maxWidth * 0.65)
            .clamp(100.0, 280.0);
        final pad = constraints.maxHeight < 360 ? 12.0 : 24.0;
        return SingleChildScrollView(
          padding: EdgeInsets.all(pad),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: math.max(0.0, constraints.maxHeight - pad * 2),
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                // Album cover
                Container(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(16),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.3),
                        blurRadius: 20,
                        offset: const Offset(0, 10),
                      ),
                    ],
                  ),
                  child: CoverImage(
                    key: ValueKey('cover-${song.id}-${song.coverImage}'),
                    imageUrl: song.coverImage != null
                        ? '${ref.read(apiClientProvider).baseUrl}${song.coverImage}'
                        : null,
                    size: coverSize,
                    iconSize: coverSize * 0.28,
                    borderRadius: BorderRadius.circular(16),
                  ),
                ),
                SizedBox(height: constraints.maxHeight < 380 ? 12 : 24),
                Text(
                  song.title,
                  style: AppTextStyles.headlineMedium(context),
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 8),
                Text(
                  song.artist,
                  style: AppTextStyles.bodyMedium(context),
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 4),
                Text(
                  song.album,
                  style: AppTextStyles.bodySmall(context),
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildLyricsView(
    Song song,
    PlayerState player,
    LyricsState lyricsState,
  ) {
    final isStaleSong = lyricsState.songId != song.id;
    if (lyricsState.isLoading || isStaleSong) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(
              width: 28,
              height: 28,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            const SizedBox(height: 12),
            Text('歌词加载中...', style: AppTextStyles.bodyMedium(context)),
          ],
        ),
      );
    }

    final lines = lyricsState.lines;
    if (lines.isEmpty) {
      return Center(
        child: Text(
          lyricsState.error ?? '暂无歌词',
          style: AppTextStyles.bodyMedium(context),
        ),
      );
    }

    _syncLyricKeys(lines);

    final colors = AppColors.of(context);
    final activeIndex = LyricsService.findActiveLyricIndex(
      lines,
      player.position,
    );

    if (activeIndex != _activeLyricIndex && activeIndex >= 0) {
      _activeLyricIndex = activeIndex;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _scrollToActiveLyric(activeIndex);
        }
      });
    }

    // Use LayoutBuilder to get viewport height for proper center padding
    return LayoutBuilder(
      builder: (context, constraints) {
        final centerPadding = constraints.maxHeight / 2;

        return NotificationListener<ScrollNotification>(
          onNotification: (notification) {
            if (notification is ScrollStartNotification &&
                notification.dragDetails != null) {
              _userScrollTimer?.cancel();
              _userScrolling = true;
            } else if (notification is ScrollEndNotification) {
              _userScrollTimer?.cancel();
              _userScrollTimer = Timer(const Duration(seconds: 3), () {
                if (mounted) {
                  setState(() => _userScrolling = false);
                }
              });
            }
            return false;
          },
          child: ListView.builder(
            controller: _lyricsScrollController,
            padding: EdgeInsets.symmetric(
              vertical: centerPadding,
              horizontal: 32,
            ),
            itemCount: lines.length,
            itemBuilder: (context, index) {
              final line = lines[index];
              final isActive = index == activeIndex;

              return GestureDetector(
                key: index < _lyricKeys.length ? _lyricKeys[index] : null,
                onTap: () =>
                    ref.read(playerProvider.notifier).seek(line.timestamp),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Column(
                    children: [
                      Text(
                        line.text,
                        style: TextStyle(
                          fontSize: isActive ? 20 : 16,
                          fontWeight: isActive
                              ? FontWeight.bold
                              : FontWeight.normal,
                          color: isActive
                              ? colors.textPrimary
                              : colors.textTertiary,
                        ),
                        textAlign: TextAlign.center,
                      ),
                      if (line.translatedText != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(
                            line.translatedText!,
                            style: TextStyle(
                              fontSize: isActive ? 14 : 12,
                              color: isActive
                                  ? colors.textSecondary
                                  : colors.textTertiary,
                            ),
                            textAlign: TextAlign.center,
                          ),
                        ),
                    ],
                  ),
                ),
              );
            },
          ),
        );
      },
    );
  }

  Widget _buildControls(
    Song song,
    PlayerState player,
    AppResponsive responsive, {
    bool isWideSplit = false,
  }) {
    final colors = AppColors.of(context);
    final padH = isWideSplit ? 12.0 : responsive.pagePadding;
    final padV = responsive.isShort ? 8.0 : (isWideSplit ? 12.0 : 20.0);
    final primaryIconSize = responsive.isVeryNarrow
        ? 28.0
        : (responsive.scale(36).clamp(32.0, 42.0));

    return Padding(
      padding: EdgeInsets.symmetric(horizontal: padH, vertical: padV),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Progress
          Row(
            children: [
              Text(
                formatDuration(player.position),
                style: AppTextStyles.bodySmall(context),
              ),
              Expanded(
                child: Slider(
                  value: player.duration.inMilliseconds > 0
                      ? (player.position.inMilliseconds /
                                player.duration.inMilliseconds)
                            .clamp(0.0, 1.0)
                      : 0.0,
                  onChanged: (v) {
                    final pos = Duration(
                      milliseconds: (v * player.duration.inMilliseconds)
                          .round(),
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
          // Buttons
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              IconButton(
                icon: Icon(
                  _playModeIcon(player.playMode),
                  color: colors.textSecondary,
                ),
                tooltip: _playModeLabel(player.playMode),
                onPressed: () =>
                    ref.read(playerProvider.notifier).cyclePlayMode(),
              ),
              IconButton(
                icon: Icon(Icons.skip_previous, size: primaryIconSize),
                color: colors.textPrimary,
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
                    size: primaryIconSize,
                  ),
                  onPressed: () =>
                      ref.read(playerProvider.notifier).togglePlay(),
                ),
              ),
              IconButton(
                icon: Icon(Icons.skip_next, size: primaryIconSize),
                color: colors.textPrimary,
                onPressed: () => ref.read(playerProvider.notifier).next(),
              ),
              IconButton(
                icon: Icon(
                  _viewMode == _ViewMode.lyrics
                      ? Icons.music_note
                      : Icons.lyrics,
                  color: colors.textSecondary,
                ),
                onPressed: () => setState(() {
                  _viewMode = _viewMode == _ViewMode.lyrics
                      ? _ViewMode.cover
                      : _ViewMode.lyrics;
                }),
              ),
            ],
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

  String _playModeLabel(PlayMode mode) {
    switch (mode) {
      case PlayMode.sequential:
        return '顺序播放';
      case PlayMode.loopAll:
        return '列表循环';
      case PlayMode.loopOne:
        return '单曲循环';
      case PlayMode.shuffle:
        return '随机播放';
    }
  }
}
