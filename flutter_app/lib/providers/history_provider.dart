import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/play_history.dart';
import '../services/api_client.dart';
import '../services/audio_handler.dart';
import 'auth_provider.dart';
import 'providers.dart';

/// State for recently played history.
class PlayHistoryState {
  final List<PlayHistory> items;
  final bool isLoading;
  final String? error;

  const PlayHistoryState({
    this.items = const [],
    this.isLoading = false,
    this.error,
  });

  PlayHistoryState copyWith({
    List<PlayHistory>? items,
    bool? isLoading,
    String? error,
    bool clearError = false,
  }) {
    return PlayHistoryState(
      items: items ?? this.items,
      isLoading: isLoading ?? this.isLoading,
      error: clearError ? null : (error ?? this.error),
    );
  }
}

/// Manages recently played history and automatically refreshes when playback records a track.
class PlayHistoryNotifier extends StateNotifier<PlayHistoryState> {
  final ApiClient _api;
  final bool _enabled;
  StreamSubscription<int>? _historySub;
  int _loadToken = 0;

  PlayHistoryNotifier(this._api, AudioPlayerHandler handler, {bool enabled = true})
      : _enabled = enabled,
        super(PlayHistoryState(isLoading: enabled)) {
    _historySub = handler.historyRecordedStream.listen((_) {
      unawaited(refresh(silent: true));
    });
    if (_enabled) {
      unawaited(refresh());
    }
  }

  /// Fetches recent play history from the server.
  Future<void> refresh({bool silent = false, int limit = 20}) async {
    if (!_enabled) return;
    final token = ++_loadToken;
    if (!silent) {
      state = state.copyWith(isLoading: true, clearError: true);
    }
    try {
      final items = await _api.listHistory(limit: limit);
      if (!mounted || token != _loadToken) return;
      state = PlayHistoryState(items: items, isLoading: false);
    } catch (e) {
      if (!mounted || token != _loadToken) return;
      state = state.copyWith(isLoading: false, error: e.toString());
    }
  }

  @override
  void dispose() {
    unawaited(_historySub?.cancel());
    super.dispose();
  }
}

/// Recently played songs provider.
final playHistoryProvider =
    StateNotifierProvider<PlayHistoryNotifier, PlayHistoryState>((ref) {
  final isAuthenticated = ref.watch(authProvider.select((a) => a.isAuthenticated));
  final api = ref.watch(apiClientProvider);
  final handler = ref.watch(audioHandlerProvider);
  return PlayHistoryNotifier(api, handler, enabled: isAuthenticated);
});
