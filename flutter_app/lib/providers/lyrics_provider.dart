import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/song.dart';
import '../services/audio_handler.dart';
import '../services/lyrics_service.dart';
import 'providers.dart';

/// Reactive lyrics state synchronized with [AudioPlayerHandler] and [LyricsService].
class LyricsNotifier extends StateNotifier<LyricsState> {
  final AudioPlayerHandler _handler;
  final LyricsService _lyricsService;
  StreamSubscription<LyricsState>? _sub;
  int _fallbackToken = 0;

  LyricsNotifier(this._handler, this._lyricsService)
      : super(_handler.currentLyricsState) {
    _sub = _handler.lyricsStream.listen((next) {
      state = next;
    });
  }

  /// Ensures lyrics for [song] are loaded when viewing a song not managed
  /// by the active playback handler, or refreshes the active song's lyrics.
  Future<void> loadForSong(Song song) async {
    if (_handler.currentSnapshot.currentSong?.id == song.id) {
      await _handler.ensureLyricsForSong(song);
      return;
    }

    final token = ++_fallbackToken;
    final cached = _lyricsService.getCached(song);
    if (cached != null) {
      state = LyricsState(songId: song.id, lines: cached, isLoading: false);
      return;
    }

    state = LyricsState(songId: song.id, isLoading: true);
    final result = await _lyricsService.loadLyrics(song);
    if (token != _fallbackToken) return;
    if (_handler.currentSnapshot.currentSong?.id == song.id) return;
    state = result;
  }

  @override
  void dispose() {
    unawaited(_sub?.cancel());
    super.dispose();
  }
}

/// Shared lyrics provider for the active song (and fallback song detail view).
final currentLyricsProvider =
    StateNotifierProvider<LyricsNotifier, LyricsState>((ref) {
  final handler = ref.watch(audioHandlerProvider);
  final lyricsService = ref.watch(lyricsServiceProvider);
  return LyricsNotifier(handler, lyricsService);
});
