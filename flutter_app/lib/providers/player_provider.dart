import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/play_mode.dart';
import '../models/song.dart';
import '../services/audio_handler.dart';
import '../services/equalizer_service.dart';
import 'providers.dart';
import 'settings_provider.dart';

export '../models/play_mode.dart';

/// Player state exposed to Flutter UI widgets.
class PlayerState {
  final Song? currentSong;
  final List<Song> queue;
  final int currentIndex;
  final bool isPlaying;
  final Duration position;
  final Duration duration;
  final double volume;
  final double loudnessMultiplier;
  final bool loudnessNormalizationEnabled;
  final PlayMode playMode;
  final String? quality;
  final String? error;
  final bool bluetoothConnected;
  final bool bluetoothLyricsEnabled;
  final bool bluetoothLyricsForce;

  const PlayerState({
    this.currentSong,
    this.queue = const [],
    this.currentIndex = -1,
    this.isPlaying = false,
    this.position = Duration.zero,
    this.duration = Duration.zero,
    this.volume = 1.0,
    this.loudnessMultiplier = 1.0,
    this.loudnessNormalizationEnabled = true,
    this.playMode = PlayMode.sequential,
    this.quality,
    this.error,
    this.bluetoothConnected = false,
    this.bluetoothLyricsEnabled = true,
    this.bluetoothLyricsForce = false,
  });

  factory PlayerState.fromSnapshot(PlayerSnapshot snap) {
    return PlayerState(
      currentSong: snap.currentSong,
      queue: snap.queue,
      currentIndex: snap.currentIndex,
      isPlaying: snap.isPlaying,
      position: snap.position,
      duration: snap.duration,
      volume: snap.volume,
      loudnessMultiplier: snap.loudnessMultiplier,
      loudnessNormalizationEnabled: snap.loudnessNormalizationEnabled,
      playMode: snap.playMode,
      quality: snap.quality,
      error: snap.error,
      bluetoothConnected: snap.bluetoothConnected,
      bluetoothLyricsEnabled: snap.bluetoothLyricsEnabled,
      bluetoothLyricsForce: snap.bluetoothLyricsForce,
    );
  }

  /// Effective volume = user volume * loudness multiplier (if enabled), clamped to [0, 1].
  double get effectiveVolume {
    final mult = loudnessNormalizationEnabled ? loudnessMultiplier : 1.0;
    return (volume * mult).clamp(0.0, 1.0);
  }

  PlayerState copyWith({
    Song? currentSong,
    List<Song>? queue,
    int? currentIndex,
    bool? isPlaying,
    Duration? position,
    Duration? duration,
    double? volume,
    double? loudnessMultiplier,
    bool? loudnessNormalizationEnabled,
    PlayMode? playMode,
    String? quality,
    String? error,
    bool? bluetoothConnected,
    bool? bluetoothLyricsEnabled,
    bool? bluetoothLyricsForce,
  }) {
    return PlayerState(
      currentSong: currentSong ?? this.currentSong,
      queue: queue ?? this.queue,
      currentIndex: currentIndex ?? this.currentIndex,
      isPlaying: isPlaying ?? this.isPlaying,
      position: position ?? this.position,
      duration: duration ?? this.duration,
      volume: volume ?? this.volume,
      loudnessMultiplier: loudnessMultiplier ?? this.loudnessMultiplier,
      loudnessNormalizationEnabled:
          loudnessNormalizationEnabled ?? this.loudnessNormalizationEnabled,
      playMode: playMode ?? this.playMode,
      quality: quality ?? this.quality,
      error: error,
      bluetoothConnected: bluetoothConnected ?? this.bluetoothConnected,
      bluetoothLyricsEnabled:
          bluetoothLyricsEnabled ?? this.bluetoothLyricsEnabled,
      bluetoothLyricsForce: bluetoothLyricsForce ?? this.bluetoothLyricsForce,
    );
  }
}

/// Thin Riverpod adapter delegating playback to [AudioPlayerHandler].
class PlayerNotifier extends StateNotifier<PlayerState> {
  final AudioPlayerHandler _handler;
  final void Function(PlayMode mode)? onPlayModeChanged;
  StreamSubscription<PlayerSnapshot>? _snapshotSub;
  StreamSubscription<PlayMode>? _playModeSub;

  PlayerNotifier(
    this._handler, {
    this.onPlayModeChanged,
  }) : super(PlayerState.fromSnapshot(_handler.currentSnapshot)) {
    _snapshotSub = _handler.snapshotStream.listen((snapshot) {
      state = PlayerState.fromSnapshot(snapshot);
    });
    _playModeSub = _handler.playModeChangedStream.listen((mode) {
      onPlayModeChanged?.call(mode);
    });
  }

  Future<void> playSong(Song song, {List<Song>? queue, int? index}) =>
      _handler.playSong(song, queue: queue, index: index);

  Future<void> play() => _handler.play();

  Future<void> pause() => _handler.pause();

  Future<void> togglePlay() => _handler.togglePlay();

  Future<void> seek(Duration position) => _handler.seek(position);

  Future<void> next() => _handler.next();

  Future<void> previous() => _handler.previous();

  void setPlayMode(PlayMode mode, {bool persist = true}) {
    _handler.setPlayMode(mode, notify: persist);
  }

  void cyclePlayMode() => _handler.cyclePlayMode();

  Future<void> setVolume(double volume) => _handler.setVolume(volume);

  void setQuality(String? quality) => _handler.setQuality(quality);

  Future<void> setLoudnessNormalization(bool enabled) =>
      _handler.setLoudnessNormalization(enabled);

  void setBluetoothLyricsSettings({bool? enabled, bool? force}) =>
      _handler.setBluetoothLyricsSettings(enabled: enabled, force: force);

  Future<void> addToQueue(Song song) async => _handler.addToQueue(song);

  Future<void> removeFromQueue(int index) async =>
      _handler.removeFromQueue(index);

  Future<void> playQueue(List<Song> songs, {int startIndex = 0}) =>
      _handler.playQueue(songs, startIndex: startIndex);

  @override
  void dispose() {
    unawaited(_snapshotSub?.cancel());
    unawaited(_playModeSub?.cancel());
    super.dispose();
  }
}

/// Player provider.
final playerProvider = StateNotifierProvider<PlayerNotifier, PlayerState>((ref) {
  final handler = ref.watch(audioHandlerProvider);
  final settingsNotifier = ref.read(playbackSettingsProvider.notifier);
  final notifier = PlayerNotifier(
    handler,
    onPlayModeChanged: (mode) => settingsNotifier.setPlayMode(mode.name),
  );

  // Load persisted settings on startup
  final initialSettings = ref.read(playbackSettingsProvider);
  notifier.setPlayMode(
    PlayMode.values.firstWhere(
      (e) => e.name == initialSettings.playMode,
      orElse: () => PlayMode.sequential,
    ),
    persist: false,
  );
  notifier.setQuality(initialSettings.quality);
  notifier.setLoudnessNormalization(
    initialSettings.loudnessNormalizationEnabled,
  );
  notifier.setBluetoothLyricsSettings(
    enabled: initialSettings.bluetoothLyricsEnabled,
    force: initialSettings.bluetoothLyricsForce,
  );

  // Sync playback settings changes to handler and equalizer
  final eqService = EqualizerService();
  ref.listen<PlaybackSettings>(playbackSettingsProvider, (prev, next) {
    if (prev?.loudnessNormalizationEnabled !=
        next.loudnessNormalizationEnabled) {
      notifier.setLoudnessNormalization(next.loudnessNormalizationEnabled);
    }
    if (prev?.eqEnabled != next.eqEnabled) {
      eqService.setEnabled(next.eqEnabled);
    }
    if (prev?.eqPresetName != next.eqPresetName) {
      eqService.applyPreset(next.eqPresetName);
    }
    if (prev?.quality != next.quality) {
      notifier.setQuality(next.quality);
    }
    if (prev?.bluetoothLyricsEnabled != next.bluetoothLyricsEnabled ||
        prev?.bluetoothLyricsForce != next.bluetoothLyricsForce) {
      notifier.setBluetoothLyricsSettings(
        enabled: next.bluetoothLyricsEnabled,
        force: next.bluetoothLyricsForce,
      );
    }
  });

  // Apply persisted EQ settings on startup
  eqService.applyPreset(initialSettings.eqPresetName);
  if (initialSettings.eqEnabled) {
    eqService.setEnabled(true);
  }

  return notifier;
});
