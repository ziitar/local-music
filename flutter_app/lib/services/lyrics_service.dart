import 'dart:collection';
import '../models/lyrics.dart';
import '../models/song.dart';
import '../widgets/lyrics/lrc_parser.dart';
import 'api_client.dart';

/// Shared state representing lyrics for a single song.
class LyricsState {
  final int? songId;
  final List<LyricLine> lines;
  final bool isLoading;
  final String? error;

  const LyricsState({
    this.songId,
    this.lines = const [],
    this.isLoading = false,
    this.error,
  });

  const LyricsState.empty() : this();

  LyricsState copyWith({
    int? songId,
    List<LyricLine>? lines,
    bool? isLoading,
    String? error,
  }) {
    return LyricsState(
      songId: songId ?? this.songId,
      lines: lines ?? this.lines,
      isLoading: isLoading ?? this.isLoading,
      error: error,
    );
  }
}

/// Shared lyrics loader and LRU cache used by both UI and Bluetooth AVRCP.
class LyricsService {
  static const int _maxCacheEntries = 50;

  final ApiClient _api;
  final LinkedHashMap<String, List<LyricLine>> _cache = LinkedHashMap();
  final Map<String, Future<LyricsState>> _inFlight = {};

  LyricsService(this._api);

  String _cacheKey(Song song) => '${song.id}:${song.title}|${song.artist}';

  /// Returns cached lyrics synchronously if available, otherwise null.
  List<LyricLine>? getCached(Song song) {
    final key = _cacheKey(song);
    final cached = _cache.remove(key);
    if (cached != null) {
      // Refresh LRU order.
      _cache[key] = cached;
    }
    return cached;
  }

  /// Loads and parses lyrics for [song], deduplicating concurrent requests.
  Future<LyricsState> loadLyrics(Song song) {
    final cached = getCached(song);
    if (cached != null) {
      return Future.value(
        LyricsState(songId: song.id, lines: cached, isLoading: false),
      );
    }

    final key = _cacheKey(song);
    final existing = _inFlight[key];
    if (existing != null) {
      return existing;
    }

    final future = _fetchAndCache(song, key);
    _inFlight[key] = future;
    return future.whenComplete(() {
      if (identical(_inFlight[key], future)) {
        _inFlight.remove(key);
      }
    });
  }

  Future<LyricsState> _fetchAndCache(Song song, String key) async {
    try {
      final resp = await _api.getLyrics(song.title, song.artist);
      final parsed = resp.lrc == null
          ? <LyricLine>[]
          : LrcParser.parse(resp.lrc!, translatedLrc: resp.translatedLrc);

      _cache.remove(key);
      _cache[key] = parsed;
      while (_cache.length > _maxCacheEntries) {
        _cache.remove(_cache.keys.first);
      }

      return LyricsState(songId: song.id, lines: parsed, isLoading: false);
    } catch (_) {
      return LyricsState(
        songId: song.id,
        lines: const [],
        isLoading: false,
        error: '歌词加载失败',
      );
    }
  }

  /// Finds the index of the active lyric line for [position].
  /// Returns -1 when before the first lyric timestamp or when [lines] is empty.
  static int findActiveLyricIndex(List<LyricLine> lines, Duration position) {
    if (lines.isEmpty) return -1;
    var low = 0;
    var high = lines.length - 1;
    var result = -1;

    while (low <= high) {
      final mid = low + ((high - low) >> 1);
      if (lines[mid].timestamp <= position) {
        result = mid;
        low = mid + 1;
      } else {
        high = mid - 1;
      }
    }
    return result;
  }
}
