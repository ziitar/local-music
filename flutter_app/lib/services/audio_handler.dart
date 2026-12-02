import 'dart:async';
import 'dart:math';

import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';
import 'package:logger/logger.dart';

import '../models/lyrics.dart';
import '../models/play_mode.dart';
import '../models/song.dart';
import 'api_client.dart';
import 'bluetooth_lyrics_formatter.dart';
import 'cache_service.dart';
import 'loudness_service.dart';
import 'lyrics_service.dart';

/// Snapshot of player state owned by [AudioPlayerHandler].
class PlayerSnapshot {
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

  const PlayerSnapshot({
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

  double get effectiveVolume {
    final mult = loudnessNormalizationEnabled ? loudnessMultiplier : 1.0;
    return (volume * mult).clamp(0.0, 1.0);
  }

  PlayerSnapshot copyWith({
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
    bool clearQuality = false,
    String? error,
    bool clearError = false,
    bool? bluetoothConnected,
    bool? bluetoothLyricsEnabled,
    bool? bluetoothLyricsForce,
  }) {
    return PlayerSnapshot(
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
      quality: clearQuality ? null : (quality ?? this.quality),
      error: clearError ? null : (error ?? this.error),
      bluetoothConnected: bluetoothConnected ?? this.bluetoothConnected,
      bluetoothLyricsEnabled:
          bluetoothLyricsEnabled ?? this.bluetoothLyricsEnabled,
      bluetoothLyricsForce: bluetoothLyricsForce ?? this.bluetoothLyricsForce,
    );
  }
}

/// System audio handler owning playback, queue progression, audio focus,
/// media notification progress, shared lyrics, and Bluetooth AVRCP lyrics.
class AudioPlayerHandler extends BaseAudioHandler with QueueHandler, SeekHandler {
  static const double _duckVolumeMultiplier = 0.2;

  final AudioPlayer _player;
  final ApiClient? _api;
  final CacheService? _cache;
  final LoudnessService _loudness;
  final LyricsService? lyricsService;
  final Logger _logger = Logger();
  final Random _random = Random();

  final _snapshotController = StreamController<PlayerSnapshot>.broadcast();
  final _lyricsController = StreamController<LyricsState>.broadcast();
  final _playModeController = StreamController<PlayMode>.broadcast();
  final _historyRecordedController = StreamController<int>.broadcast();

  final List<StreamSubscription<dynamic>> _subscriptions = [];

  AudioSession? _audioSession;
  bool _sessionInitialized = false;

  PlayerSnapshot _snapshot = const PlayerSnapshot();
  LyricsState _lyricsState = const LyricsState.empty();

  // Playback lifecycle & CUE offset tracking
  Duration _seekOffset = Duration.zero;
  bool _playingFromCache = false;
  bool _isLoadingSource = false;
  bool _isLoadingToPlay = false;
  bool _shouldBePlaying = false;
  bool _resumeAfterInterruption = false;
  bool _isDucked = false;
  int _loadGeneration = 0;
  int? _completedGeneration;
  int _lyricsGeneration = 0;

  // Last emitted MediaItem fields to avoid redundant platform channel updates
  String? _lastMediaId;
  String? _lastMediaTitle;
  String? _lastMediaArtist;
  String? _lastMediaAlbum;
  Duration? _lastMediaDuration;
  Uri? _lastMediaArtUri;

  AudioPlayerHandler({
    AudioPipeline? pipeline,
    AudioPlayer? player,
    ApiClient? apiClient,
    CacheService? cacheService,
    LoudnessService? loudnessService,
    this.lyricsService,
  }) : _player =
           player ??
           AudioPlayer(
             audioPipeline: pipeline,
             handleInterruptions: false,
             handleAudioSessionActivation: false,
           ),
       _api = apiClient,
       _cache = cacheService,
       _loudness = loudnessService ?? LoudnessService() {
    _initPlayerListeners();
  }

  AudioPlayer get player => _player;
  PlayerSnapshot get currentSnapshot => _snapshot;
  Stream<PlayerSnapshot> get snapshotStream => _snapshotController.stream;
  LyricsState get currentLyricsState => _lyricsState;
  Stream<LyricsState> get lyricsStream => _lyricsController.stream;
  Stream<PlayMode> get playModeChangedStream => _playModeController.stream;
  Stream<int> get historyRecordedStream => _historyRecordedController.stream;

  void _initPlayerListeners() {
    _subscriptions.add(
      _player.playerStateStream.listen((playerState) {
        _emitSnapshot(_snapshot.copyWith(isPlaying: playerState.playing));
        _broadcastPlaybackState(playerState);

        if (playerState.processingState == ProcessingState.completed &&
            !_isLoadingSource &&
            _completedGeneration != _loadGeneration) {
          _completedGeneration = _loadGeneration;
          unawaited(_onSongComplete());
        }
      }),
    );

    _subscriptions.add(
      _player.positionStream.listen((pos) {
        if (_player.processingState == ProcessingState.completed) return;
        if (_shouldTriggerDurationFallback(pos)) {
          _completedGeneration = _loadGeneration;
          unawaited(_onSongComplete());
          return;
        }
        final effectivePos = _effectivePosition(pos);
        _emitSnapshot(_snapshot.copyWith(position: effectivePos));
        _broadcastPlaybackState(_player.playerState, positionOverride: effectivePos);
        _syncMediaItemMetadata();
      }),
    );

    _subscriptions.add(
      _player.durationStream.listen((dur) {
        if (dur == null || dur <= Duration.zero) return;
        final song = _snapshot.currentSong;
        final isLiveCueStream =
            !_playingFromCache && (song?.isCueTrack ?? false);
        if (isLiveCueStream && _snapshot.duration > Duration.zero) {
          return;
        }
        _emitSnapshot(_snapshot.copyWith(duration: dur));
        _syncMediaItemMetadata();
      }),
    );

    _subscriptions.add(
      _player.volumeStream.listen((_) {
        // Effective volume is controlled via _snapshot.volume & ducking;
        // avoid feeding ducked volume back into user volume state.
      }),
    );
  }

  /// Configures the platform [AudioSession] for music playback, interruption
  /// recovery, becoming-noisy pauses, and Bluetooth output detection.
  Future<void> initAudioSession() async {
    if (_sessionInitialized) return;
    _sessionInitialized = true;

    try {
      final session = await AudioSession.instance;
      _audioSession = session;
      await session.configure(const AudioSessionConfiguration.music());

      final devices = await session.getDevices(
        includeInputs: false,
        includeOutputs: true,
      );
      _updateBluetoothConnected(
        BluetoothLyricsFormatter.hasBluetoothAudioOutput(devices),
      );

      _subscriptions.add(
        session.devicesStream.listen((updatedDevices) {
          _updateBluetoothConnected(
            BluetoothLyricsFormatter.hasBluetoothAudioOutput(updatedDevices),
          );
        }),
      );

      _subscriptions.add(
        session.becomingNoisyEventStream.listen((_) {
          unawaited(pause());
        }),
      );

      _subscriptions.add(
        session.interruptionEventStream.listen(handleInterruption),
      );
    } catch (e) {
      _logger.w('Failed to initialize AudioSession: $e');
    }
  }

  /// Handles an [AudioInterruptionEvent] from the OS audio focus manager.
  @visibleForTesting
  void handleInterruption(AudioInterruptionEvent event) {
    if (event.begin) {
      switch (event.type) {
        case AudioInterruptionType.duck:
          _isDucked = true;
          unawaited(_applyEffectiveVolume());
          break;
        case AudioInterruptionType.pause:
          final wasActive =
              _shouldBePlaying || _player.playing || _isLoadingToPlay;
          if (wasActive) {
            _resumeAfterInterruption = true;
          }
          unawaited(_pauseFromInterruption());
          break;
        case AudioInterruptionType.unknown:
          _resumeAfterInterruption = false;
          _isDucked = false;
          unawaited(_pauseFromInterruption());
          break;
      }
      return;
    }

    switch (event.type) {
      case AudioInterruptionType.duck:
        _isDucked = false;
        unawaited(_applyEffectiveVolume());
        break;
      case AudioInterruptionType.pause:
        if (_resumeAfterInterruption) {
          _resumeAfterInterruption = false;
          unawaited(_resumeFromInterruption());
        }
        break;
      case AudioInterruptionType.unknown:
        _resumeAfterInterruption = false;
        break;
    }
  }

  Future<void> _pauseFromInterruption() async {
    try {
      await _player.pause();
    } catch (e) {
      _logger.w('Pause on interruption failed: $e');
    }
  }

  Future<void> _resumeFromInterruption() async {
    if (_snapshot.currentSong == null) return;
    if (_player.processingState == ProcessingState.completed) {
      _completedGeneration = _loadGeneration;
      await _onSongComplete();
      return;
    }
    await play();
  }

  Future<bool> _ensureAudioSessionActive() async {
    final session = _audioSession;
    if (session == null) return true;
    try {
      return await session.setActive(true);
    } catch (e) {
      _logger.w('AudioSession.setActive(true) failed: $e');
      return true;
    }
  }

  Future<void> _applyEffectiveVolume() async {
    final base = _snapshot.effectiveVolume;
    final target = _isDucked ? (base * _duckVolumeMultiplier).clamp(0.0, 1.0) : base;
    try {
      await _player.setVolume(target);
    } catch (e) {
      _logger.w('setVolume failed: $e');
    }
  }

  void _updateBluetoothConnected(bool connected) {
    if (_snapshot.bluetoothConnected == connected) return;
    _emitSnapshot(_snapshot.copyWith(bluetoothConnected: connected));
    _syncMediaItemMetadata();
  }

  /// Updates Bluetooth lyrics settings from user preferences.
  void setBluetoothLyricsSettings({bool? enabled, bool? force}) {
    final nextEnabled = enabled ?? _snapshot.bluetoothLyricsEnabled;
    final nextForce = force ?? _snapshot.bluetoothLyricsForce;
    if (nextEnabled == _snapshot.bluetoothLyricsEnabled &&
        nextForce == _snapshot.bluetoothLyricsForce) {
      return;
    }
    _emitSnapshot(
      _snapshot.copyWith(
        bluetoothLyricsEnabled: nextEnabled,
        bluetoothLyricsForce: nextForce,
      ),
    );
    _syncMediaItemMetadata();
  }

  /// Plays [song], optionally replacing the current playback queue.
  Future<void> playSong(
    Song song, {
    List<Song>? queue,
    int? index,
    bool recordHistory = true,
  }) async {
    final gen = ++_loadGeneration;
    _completedGeneration = null;
    _isLoadingSource = true;
    _isLoadingToPlay = true;
    _shouldBePlaying = true;
    _resumeAfterInterruption = false;
    _seekOffset = Duration.zero;

    final newQueue = queue ?? _snapshot.queue;
    final newIndex = index ?? newQueue.indexWhere((item) => item.id == song.id);
    final resolvedIndex = newIndex >= 0 ? newIndex : 0;
    final loudnessMult = _loudness.computeVolumeMultiplier(song);
    final dbDuration =
        song.duration > 0 ? Duration(seconds: song.duration) : Duration.zero;

    _emitSnapshot(
      _snapshot.copyWith(
        currentSong: song,
        queue: newQueue,
        currentIndex: resolvedIndex,
        loudnessMultiplier: loudnessMult,
        duration: dbDuration,
        position: Duration.zero,
        clearError: true,
      ),
    );

    if (queue != null) {
      this.queue.add(queue.map(_songToBaseMediaItem).toList());
    }

    unawaited(_loadLyricsForSong(song, gen));

    _syncMediaItemMetadata(force: true);
    _broadcastPlaybackState(
      PlayerState(false, ProcessingState.loading),
      positionOverride: Duration.zero,
    );

    try {
      final cachedPath = _cache?.getCachedPath(song.id);
      Duration? loadedDuration;

      if (cachedPath != null) {
        _playingFromCache = true;
        loadedDuration = await _player.setFilePath(cachedPath);
      } else {
        _playingFromCache = false;
        final url = _api?.getStreamUrl(
          song.id,
          isCueTrack: song.isCueTrack ?? false,
          bitrate: _snapshot.quality,
        );
        if (url == null || url.isEmpty) {
          throw StateError('Stream URL unavailable for song ${song.id}');
        }
        loadedDuration = await _player.setUrl(url);
      }

      if (gen != _loadGeneration) return;

      final isLiveCueStream =
          !_playingFromCache && (song.isCueTrack ?? false);
      if (!isLiveCueStream &&
          loadedDuration != null &&
          loadedDuration > Duration.zero) {
        _emitSnapshot(_snapshot.copyWith(duration: loadedDuration));
      } else if (dbDuration > Duration.zero &&
          _snapshot.duration <= Duration.zero) {
        _emitSnapshot(_snapshot.copyWith(duration: dbDuration));
      }

      _syncMediaItemMetadata();
      await _applyEffectiveVolume();

      if (gen != _loadGeneration || !_shouldBePlaying) return;

      final focusGranted = await _ensureAudioSessionActive();
      if (!focusGranted || gen != _loadGeneration || !_shouldBePlaying) {
        return;
      }

      // just_audio's play() Future resolves when playback ends/pauses, not when
      // it starts; clear loading flags before starting playback so track
      // completion is never ignored.
      _isLoadingSource = false;
      _isLoadingToPlay = false;
      if (recordHistory) {
        unawaited(_recordPlayHistory(song.id));
      }
      unawaited(
        _player.play().catchError((Object e) {
          if (gen == _loadGeneration) {
            _logger.w('play() error for song ${song.id}: $e');
          }
        }),
      );
    } catch (e) {
      if (gen == _loadGeneration) {
        _shouldBePlaying = false;
        _emitSnapshot(_snapshot.copyWith(error: e.toString()));
      }
    } finally {
      if (gen == _loadGeneration) {
        _isLoadingSource = false;
        _isLoadingToPlay = false;
      }
    }
  }

  Future<void> _recordPlayHistory(int songId) async {
    final api = _api;
    if (api == null) return;
    try {
      await api.addHistory(songId);
      if (!_historyRecordedController.isClosed) {
        _historyRecordedController.add(songId);
      }
    } catch (e) {
      _logger.w('Failed to record play history for song $songId: $e');
    }
  }

  Future<void> _loadLyricsForSong(Song song, int playbackGen) async {
    final service = lyricsService;
    if (service == null) {
      _emitLyricsState(LyricsState(songId: song.id, isLoading: false));
      return;
    }

    final cached = service.getCached(song);
    if (cached != null) {
      if (playbackGen != _loadGeneration) return;
      _emitLyricsState(
        LyricsState(songId: song.id, lines: cached, isLoading: false),
      );
      _syncMediaItemMetadata();
      return;
    }

    final lyricsGen = ++_lyricsGeneration;
    _emitLyricsState(LyricsState(songId: song.id, isLoading: true));

    final result = await service.loadLyrics(song);
    if (lyricsGen != _lyricsGeneration ||
        playbackGen != _loadGeneration ||
        _snapshot.currentSong?.id != song.id) {
      return;
    }

    _emitLyricsState(result);
    _syncMediaItemMetadata();
  }

  /// Ensures lyrics for [song] are loaded (e.g. when opening a detail page).
  Future<void> ensureLyricsForSong(Song song) async {
    if (_lyricsState.songId == song.id &&
        !_lyricsState.isLoading &&
        _lyricsState.error == null) {
      return;
    }
    await _loadLyricsForSong(song, _loadGeneration);
  }

  @override
  Future<void> play() async {
    _shouldBePlaying = true;
    _resumeAfterInterruption = false;

    if (_player.processingState == ProcessingState.completed) {
      if (_snapshot.playMode == PlayMode.loopOne &&
          _snapshot.currentSong != null) {
        _completedGeneration = null;
        await seek(Duration.zero);
        return;
      }
      await _onSongComplete();
      return;
    }

    final focusGranted = await _ensureAudioSessionActive();
    if (!focusGranted) {
      _shouldBePlaying = false;
      return;
    }

    await _applyEffectiveVolume();
    unawaited(
      _player.play().catchError((Object e) {
        _logger.w('play() resume error: $e');
      }),
    );
  }

  @override
  Future<void> pause() async {
    _shouldBePlaying = false;
    _resumeAfterInterruption = false;
    await _player.pause();
  }

  Future<void> togglePlay() async {
    if (_player.playing) {
      await pause();
    } else {
      await play();
    }
  }

  @override
  Future<void> stop() async {
    _shouldBePlaying = false;
    _resumeAfterInterruption = false;
    _isDucked = false;
    _loadGeneration++;
    _isLoadingSource = false;
    _isLoadingToPlay = false;
    await _player.stop();
    try {
      await _audioSession?.setActive(false);
    } catch (_) {}
    _broadcastPlaybackState(
      PlayerState(false, ProcessingState.idle),
      positionOverride: Duration.zero,
    );
  }

  @override
  Future<void> seek(Duration position) async {
    final song = _snapshot.currentSong;
    final maxDuration = _snapshot.duration;
    var target = position < Duration.zero ? Duration.zero : position;
    if (maxDuration > Duration.zero && target > maxDuration) {
      target = maxDuration;
    }

    if (!_playingFromCache && (song?.isCueTrack ?? false)) {
      if (song == null || _api == null) return;
      final gen = ++_loadGeneration;
      _completedGeneration = null;
      _isLoadingSource = true;
      _seekOffset = Duration(seconds: target.inSeconds);
      final wasPlaying = _shouldBePlaying || _player.playing;

      _emitSnapshot(_snapshot.copyWith(position: _seekOffset));
      _broadcastPlaybackState(
        PlayerState(wasPlaying, ProcessingState.buffering),
        positionOverride: _seekOffset,
      );
      _syncMediaItemMetadata();

      try {
        final url = _api.getStreamUrl(
          song.id,
          isCueTrack: true,
          bitrate: _snapshot.quality,
          seek: target.inSeconds,
        );
        await _player.setUrl(url);
        if (gen != _loadGeneration) return;

        await _applyEffectiveVolume();
        _isLoadingSource = false;
        if (wasPlaying && _shouldBePlaying) {
          final granted = await _ensureAudioSessionActive();
          if (granted && gen == _loadGeneration && _shouldBePlaying) {
            unawaited(
              _player.play().catchError((Object e) {
                if (gen == _loadGeneration) {
                  _logger.w('seek play() error: $e');
                }
              }),
            );
          }
        }
      } catch (e) {
        if (gen == _loadGeneration) {
          _emitSnapshot(_snapshot.copyWith(error: e.toString()));
        }
      } finally {
        if (gen == _loadGeneration) {
          _isLoadingSource = false;
        }
      }
      return;
    }

    if (_player.processingState == ProcessingState.completed) {
      _completedGeneration = null;
    }
    await _player.seek(target);
    _emitSnapshot(_snapshot.copyWith(position: target));
    _broadcastPlaybackState(_player.playerState, positionOverride: target);
    _syncMediaItemMetadata();
  }

  @override
  Future<void> fastForward() =>
      seek(_effectivePosition(_player.position) + const Duration(seconds: 10));

  @override
  Future<void> rewind() =>
      seek(_effectivePosition(_player.position) - const Duration(seconds: 10));

  @override
  Future<void> skipToNext() => next();

  @override
  Future<void> skipToPrevious() => previous();

  @override
  Future<void> skipToQueueItem(int index) async {
    if (index < 0 || index >= _snapshot.queue.length) return;
    await playSong(_snapshot.queue[index], index: index);
  }

  @override
  Future<void> setRepeatMode(AudioServiceRepeatMode repeatMode) async {
    switch (repeatMode) {
      case AudioServiceRepeatMode.one:
        setPlayMode(PlayMode.loopOne);
        break;
      case AudioServiceRepeatMode.all:
      case AudioServiceRepeatMode.group:
        setPlayMode(PlayMode.loopAll);
        break;
      case AudioServiceRepeatMode.none:
        setPlayMode(PlayMode.sequential);
        break;
    }
  }

  @override
  Future<void> setShuffleMode(AudioServiceShuffleMode shuffleMode) async {
    if (shuffleMode == AudioServiceShuffleMode.all ||
        shuffleMode == AudioServiceShuffleMode.group) {
      setPlayMode(PlayMode.shuffle);
    } else if (_snapshot.playMode == PlayMode.shuffle) {
      setPlayMode(PlayMode.sequential);
    }
  }

  Future<void> _onSongComplete() async {
    switch (_snapshot.playMode) {
      case PlayMode.loopOne:
        final currentIndex = _resolvedCurrentIndex();
        final currentSong = _snapshot.currentSong;
        if (currentSong != null) {
          await playSong(
            currentSong,
            index: currentIndex >= 0 ? currentIndex : null,
          );
        }
        break;
      case PlayMode.loopAll:
        await next();
        break;
      case PlayMode.shuffle:
        await _playRandom();
        break;
      case PlayMode.sequential:
        final currentIndex = _resolvedCurrentIndex();
        if (currentIndex >= 0 && currentIndex < _snapshot.queue.length - 1) {
          await next();
        } else {
          _shouldBePlaying = false;
          await _player.pause();
        }
        break;
    }
  }

  Future<void> next() async {
    if (_snapshot.queue.isEmpty) return;

    switch (_snapshot.playMode) {
      case PlayMode.loopOne:
        final currentIndex = _resolvedCurrentIndex();
        if (currentIndex < 0) return;
        await playSong(_snapshot.queue[currentIndex], index: currentIndex);
        break;
      case PlayMode.shuffle:
        await _playRandom();
        break;
      case PlayMode.sequential:
        final currentIndex = _resolvedCurrentIndex();
        if (currentIndex < 0 || currentIndex >= _snapshot.queue.length - 1) {
          return;
        }
        final nextIndex = currentIndex + 1;
        await playSong(_snapshot.queue[nextIndex], index: nextIndex);
        break;
      case PlayMode.loopAll:
        final currentIndex = _resolvedCurrentIndex();
        final nextIndex = currentIndex < 0
            ? 0
            : (currentIndex + 1) % _snapshot.queue.length;
        await playSong(_snapshot.queue[nextIndex], index: nextIndex);
        break;
    }
  }

  Future<void> previous() async {
    if (_snapshot.queue.isEmpty) return;
    final currentIndex = _resolvedCurrentIndex();
    final prevIndex =
        currentIndex > 0 ? currentIndex - 1 : _snapshot.queue.length - 1;
    await playSong(_snapshot.queue[prevIndex], index: prevIndex);
  }

  Future<void> _playRandom() async {
    if (_snapshot.queue.isEmpty) return;
    final currentIndex = _resolvedCurrentIndex();
    var nextIndex = currentIndex;
    while (nextIndex == currentIndex && _snapshot.queue.length > 1) {
      nextIndex = _random.nextInt(_snapshot.queue.length);
    }
    if (nextIndex < 0) nextIndex = 0;
    await playSong(_snapshot.queue[nextIndex], index: nextIndex);
  }

  int _resolvedCurrentIndex() {
    if (_snapshot.currentIndex >= 0 &&
        _snapshot.currentIndex < _snapshot.queue.length) {
      return _snapshot.currentIndex;
    }
    final currentSongId = _snapshot.currentSong?.id;
    if (currentSongId == null) return -1;
    return _snapshot.queue.indexWhere((song) => song.id == currentSongId);
  }

  void setPlayMode(PlayMode mode, {bool notify = true}) {
    if (_snapshot.playMode == mode) return;
    _emitSnapshot(_snapshot.copyWith(playMode: mode));
    _broadcastPlaybackState(_player.playerState);
    if (notify) {
      _playModeController.add(mode);
    }
  }

  void cyclePlayMode() {
    const modes = PlayMode.values;
    final nextIndex = (modes.indexOf(_snapshot.playMode) + 1) % modes.length;
    setPlayMode(modes[nextIndex]);
  }

  Future<void> setVolume(double volume) async {
    final clamped = volume.clamp(0.0, 1.0);
    _emitSnapshot(_snapshot.copyWith(volume: clamped));
    await _applyEffectiveVolume();
  }

  void setQuality(String? quality) {
    final oldQuality = _snapshot.quality;
    _emitSnapshot(
      quality == null
          ? _snapshot.copyWith(clearQuality: true)
          : _snapshot.copyWith(quality: quality),
    );
    if (oldQuality != quality &&
        _snapshot.currentSong != null &&
        (_snapshot.isPlaying || _shouldBePlaying)) {
      unawaited(
        playSong(
          _snapshot.currentSong!,
          queue: _snapshot.queue,
          index: _snapshot.currentIndex,
          recordHistory: false,
        ),
      );
    }
  }

  Future<void> setLoudnessNormalization(bool enabled) async {
    _emitSnapshot(_snapshot.copyWith(loudnessNormalizationEnabled: enabled));
    await _applyEffectiveVolume();
  }

  void addToQueue(Song song) {
    final updated = [..._snapshot.queue, song];
    _emitSnapshot(_snapshot.copyWith(queue: updated));
    queue.add(updated.map(_songToBaseMediaItem).toList());
  }

  void removeFromQueue(int index) {
    if (index < 0 || index >= _snapshot.queue.length) return;
    final newQueue = List<Song>.from(_snapshot.queue)..removeAt(index);
    var newIndex = _snapshot.currentIndex;
    if (index < newIndex) {
      newIndex--;
    } else if (index == newIndex) {
      newIndex = newQueue.isEmpty ? -1 : newIndex.clamp(0, newQueue.length - 1);
    }
    _emitSnapshot(_snapshot.copyWith(queue: newQueue, currentIndex: newIndex));
    queue.add(newQueue.map(_songToBaseMediaItem).toList());
  }

  Future<void> playQueue(List<Song> songs, {int startIndex = 0}) async {
    if (songs.isEmpty) return;
    final safeIndex = startIndex.clamp(0, songs.length - 1);
    await playSong(songs[safeIndex], queue: songs, index: safeIndex);
  }

  bool _shouldTriggerDurationFallback(Duration rawPlayerPos) {
    if (_isLoadingSource || _completedGeneration == _loadGeneration) {
      return false;
    }
    if (!_player.playing || _player.processingState != ProcessingState.ready) {
      return false;
    }
    final song = _snapshot.currentSong;
    final isLiveCueStream = !_playingFromCache && (song?.isCueTrack ?? false);
    final hasUnknownDuration = _player.duration == null;
    if (!isLiveCueStream && !hasUnknownDuration) return false;
    final dur = _snapshot.duration;
    if (dur <= Duration.zero) return false;
    final rawTrackPos = _seekOffset + rawPlayerPos;
    return rawTrackPos >= dur + const Duration(seconds: 1);
  }

  Duration _effectivePosition(Duration playerPosition) {
    final raw = _seekOffset + playerPosition;
    if (raw < Duration.zero) return Duration.zero;
    final dur = _snapshot.duration;
    if (dur > Duration.zero && raw > dur) return dur;
    return raw;
  }

  String? _artUriForSong(Song song) {
    final cover = song.coverImage;
    final baseUrl = _api?.baseUrl ?? '';
    if (cover == null || cover.isEmpty || baseUrl.isEmpty) return null;
    return '$baseUrl$cover';
  }

  MediaItem _songToBaseMediaItem(Song song) {
    final art = _artUriForSong(song);
    return MediaItem(
      id: 'song:${song.id}',
      title: song.title,
      artist: song.artist,
      album: song.album,
      duration: song.duration > 0 ? Duration(seconds: song.duration) : null,
      artUri: art != null ? Uri.tryParse(art) : null,
      extras: {'songId': song.id},
    );
  }

  void _syncMediaItemMetadata({bool force = false}) {
    final song = _snapshot.currentSong;
    if (song == null) return;

    final btActive =
        _snapshot.bluetoothLyricsEnabled &&
        (_snapshot.bluetoothConnected || _snapshot.bluetoothLyricsForce);

    final lines =
        _lyricsState.songId == song.id ? _lyricsState.lines : const <LyricLine>[];
    final position = _effectivePosition(_player.position);

    final formatted = BluetoothLyricsFormatter.format(
      song: song,
      lines: lines,
      position: position,
      active: btActive,
    );

    final id = 'song:${song.id}';
    final duration =
        _snapshot.duration > Duration.zero ? _snapshot.duration : null;
    final artStr = _artUriForSong(song);
    final artUri = artStr != null ? Uri.tryParse(artStr) : null;

    if (!force &&
        _lastMediaId == id &&
        _lastMediaTitle == formatted.title &&
        _lastMediaArtist == formatted.artist &&
        _lastMediaAlbum == formatted.album &&
        _lastMediaDuration == duration &&
        _lastMediaArtUri == artUri) {
      return;
    }

    _lastMediaId = id;
    _lastMediaTitle = formatted.title;
    _lastMediaArtist = formatted.artist;
    _lastMediaAlbum = formatted.album;
    _lastMediaDuration = duration;
    _lastMediaArtUri = artUri;

    mediaItem.add(
      MediaItem(
        id: id,
        title: formatted.title,
        artist: formatted.artist,
        album: formatted.album,
        duration: duration,
        artUri: artUri,
        extras: {'songId': song.id},
      ),
    );
  }

  void _broadcastPlaybackState(
    PlayerState playerState, {
    Duration? positionOverride,
  }) {
    final playing = playerState.playing;
    final position = positionOverride ?? _effectivePosition(_player.position);
    final buffered = _effectivePosition(_player.bufferedPosition);
    final queueIndex =
        _snapshot.currentIndex >= 0 &&
            _snapshot.currentIndex < _snapshot.queue.length
        ? _snapshot.currentIndex
        : null;

    playbackState.add(
      playbackState.value.copyWith(
        controls: _getControls(playing),
        systemActions: const {
          MediaAction.seek,
          MediaAction.seekForward,
          MediaAction.seekBackward,
        },
        androidCompactActionIndices: const [0, 1, 2],
        processingState: _mapProcessingState(playerState.processingState),
        playing: playing,
        updatePosition: position,
        bufferedPosition: buffered,
        speed: playing ? _player.speed : 0.0,
        queueIndex: queueIndex,
        repeatMode: _mapRepeatMode(_snapshot.playMode),
        shuffleMode: _snapshot.playMode == PlayMode.shuffle
            ? AudioServiceShuffleMode.all
            : AudioServiceShuffleMode.none,
      ),
    );
  }

  AudioServiceRepeatMode _mapRepeatMode(PlayMode mode) {
    switch (mode) {
      case PlayMode.loopOne:
        return AudioServiceRepeatMode.one;
      case PlayMode.loopAll:
        return AudioServiceRepeatMode.all;
      case PlayMode.sequential:
      case PlayMode.shuffle:
        return AudioServiceRepeatMode.none;
    }
  }

  List<MediaControl> _getControls(bool playing) {
    return [
      MediaControl.skipToPrevious,
      if (playing) MediaControl.pause else MediaControl.play,
      MediaControl.skipToNext,
    ];
  }

  AudioProcessingState _mapProcessingState(ProcessingState state) {
    switch (state) {
      case ProcessingState.idle:
        return AudioProcessingState.idle;
      case ProcessingState.loading:
        return AudioProcessingState.loading;
      case ProcessingState.buffering:
        return AudioProcessingState.buffering;
      case ProcessingState.ready:
        return AudioProcessingState.ready;
      case ProcessingState.completed:
        return AudioProcessingState.completed;
    }
  }

  void _emitSnapshot(PlayerSnapshot next) {
    _snapshot = next;
    if (!_snapshotController.isClosed) {
      _snapshotController.add(next);
    }
  }

  void _emitLyricsState(LyricsState next) {
    _lyricsState = next;
    if (!_lyricsController.isClosed) {
      _lyricsController.add(next);
    }
  }

  @override
  Future<void> onTaskRemoved() async {
    await stop();
  }

  Future<void> dispose() async {
    for (final sub in _subscriptions) {
      await sub.cancel();
    }
    _subscriptions.clear();
    await _snapshotController.close();
    await _lyricsController.close();
    await _playModeController.close();
    await _historyRecordedController.close();
    await _player.dispose();
  }
}
