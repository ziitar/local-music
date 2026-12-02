import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:local_music/models/lyrics.dart';
import 'package:local_music/models/play_mode.dart';
import 'package:local_music/models/song.dart';
import 'package:local_music/services/api_client.dart';
import 'package:local_music/services/audio_handler.dart';
import 'package:local_music/services/lyrics_service.dart';
import 'package:local_music/services/storage_service.dart';

class _FakeStorageService extends StorageService {
  @override
  String? get accessToken => null;

  @override
  String? get refreshToken => null;

  @override
  String? get serverUrl => 'https://example.com';
}

class _FakeApiClient extends ApiClient {
  final Map<int, String> lyricsBySongTitle = {};
  final List<String> requestedStreamUrls = [];
  final List<int> recordedHistorySongIds = [];
  bool failAddHistory = false;

  _FakeApiClient() : super(_FakeStorageService());

  @override
  Future<void> addHistory(int songId) async {
    if (failAddHistory) {
      throw Exception('history failure');
    }
    recordedHistorySongIds.add(songId);
  }

  @override
  String getStreamUrl(int id,
      {bool isCueTrack = false, String? bitrate, int? seek}) {
    final url = super.getStreamUrl(
      id,
      isCueTrack: isCueTrack,
      bitrate: bitrate,
      seek: seek,
    );
    requestedStreamUrls.add(url);
    return url;
  }

  @override
  Future<LyricsResponse> getLyrics(String title, String artist) async {
    return LyricsResponse(
      lrc: lyricsBySongTitle[title.hashCode] ??
          (title == 'Track 1'
              ? '[00:05.00]第一句歌词\n[00:15.00]第二句歌词'
              : '[00:02.00]下一首歌词'),
    );
  }
}

class _FakeAudioPlayer implements AudioPlayer {
  final _playerStateController = StreamController<PlayerState>.broadcast();
  final _positionController = StreamController<Duration>.broadcast();
  final _durationController = StreamController<Duration?>.broadcast();
  final _volumeController = StreamController<double>.broadcast();

  PlayerState _playerState = PlayerState(false, ProcessingState.idle);
  Duration _position = Duration.zero;
  Duration _bufferedPosition = Duration.zero;
  Duration? _duration;
  double _volume = 1.0;
  final double _speed = 1.0;

  bool blockPlayUntilCompletion = false;
  Completer<void>? _playCompleter;
  Duration? nextSetUrlDuration;
  int playCallCount = 0;
  int pauseCallCount = 0;
  final List<String> setUrls = [];

  @override
  PlayerState get playerState => _playerState;

  @override
  bool get playing => _playerState.playing;

  @override
  ProcessingState get processingState => _playerState.processingState;

  @override
  Duration get position => _position;

  @override
  Duration get bufferedPosition => _bufferedPosition;

  @override
  Duration? get duration => _duration;

  @override
  double get volume => _volume;

  @override
  double get speed => _speed;

  @override
  Stream<PlayerState> get playerStateStream => _playerStateController.stream;

  @override
  Stream<Duration> get positionStream => _positionController.stream;

  @override
  Stream<Duration?> get durationStream => _durationController.stream;

  @override
  Stream<double> get volumeStream => _volumeController.stream;

  @override
  Future<Duration?> setUrl(
    String url, {
    Map<String, String>? headers,
    Duration? initialPosition,
    bool preload = true,
    dynamic tag,
  }) async {
    setUrls.add(url);
    _position = initialPosition ?? Duration.zero;
    _duration = nextSetUrlDuration;
    _playerState = PlayerState(false, ProcessingState.ready);
    _playerStateController.add(_playerState);
    _durationController.add(_duration);
    _positionController.add(_position);
    return _duration;
  }

  @override
  Future<void> play() async {
    playCallCount++;
    _playerState = PlayerState(true, ProcessingState.ready);
    _playerStateController.add(_playerState);
    if (blockPlayUntilCompletion) {
      _playCompleter = Completer<void>();
      return _playCompleter!.future;
    }
  }

  @override
  Future<void> pause() async {
    pauseCallCount++;
    _playerState = PlayerState(false, _playerState.processingState);
    _playerStateController.add(_playerState);
  }

  @override
  Future<void> stop() async {
    _playerState = PlayerState(false, ProcessingState.idle);
    _playerStateController.add(_playerState);
  }

  @override
  Future<void> seek(Duration? position, {int? index}) async {
    _position = position ?? Duration.zero;
    _positionController.add(_position);
  }

  @override
  Future<void> setVolume(double volume) async {
    _volume = volume;
    _volumeController.add(volume);
  }

  void emitPosition(Duration pos) {
    _position = pos;
    _bufferedPosition = pos;
    _positionController.add(pos);
  }

  void emitCompleted({bool stillPlaying = false}) {
    _playerState = PlayerState(stillPlaying, ProcessingState.completed);
    _playerStateController.add(_playerState);
    if (_playCompleter != null && !_playCompleter!.isCompleted) {
      _playCompleter!.complete();
    }
  }

  @override
  Future<void> dispose() async {
    await _playerStateController.close();
    await _positionController.close();
    await _durationController.close();
    await _volumeController.close();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  const song1 = Song(
    id: 1,
    title: 'Track 1',
    artist: 'Artist 1',
    album: 'Album 1',
    duration: 180,
    quality: 'lossless',
    format: '.flac',
  );
  const song2 = Song(
    id: 2,
    title: 'Track 2',
    artist: 'Artist 2',
    album: 'Album 2',
    duration: 210,
    quality: 'lossless',
    format: '.flac',
  );
  const cueSong = Song(
    id: 3,
    title: 'Cue Track',
    artist: 'Artist 3',
    album: 'Cue Album',
    duration: 240,
    quality: 'lossless',
    format: '.flac',
    isCueTrack: true,
  );

  late _FakeAudioPlayer fakePlayer;
  late _FakeApiClient fakeApi;
  late LyricsService lyricsService;
  late AudioPlayerHandler handler;

  setUp(() {
    fakePlayer = _FakeAudioPlayer();
    fakeApi = _FakeApiClient();
    lyricsService = LyricsService(fakeApi);
    handler = AudioPlayerHandler(
      player: fakePlayer,
      apiClient: fakeApi,
      lyricsService: lyricsService,
    );
  });

  tearDown(() async {
    await handler.dispose();
  });

  test('notification playbackState enables seekbar and preserves DB duration when stream returns null', () async {
    fakePlayer.nextSetUrlDuration = null;

    await handler.playSong(song1, queue: [song1, song2], index: 0);
    await Future<void>.delayed(Duration.zero);

    expect(
      handler.playbackState.value.systemActions,
      contains(MediaAction.seek),
    );
    expect(handler.mediaItem.value?.duration, const Duration(seconds: 180));
    expect(handler.playbackState.value.speed, 1.0);

    fakePlayer.emitPosition(const Duration(seconds: 42));
    await Future<void>.delayed(Duration.zero);

    expect(
      handler.playbackState.value.updatePosition,
      const Duration(seconds: 42),
    );
  });

  test('CUE track seek preserves offset in notification updatePosition', () async {
    fakePlayer.nextSetUrlDuration = null;
    await handler.playSong(cueSong, queue: [cueSong], index: 0);

    await handler.seek(const Duration(seconds: 60));
    fakePlayer.emitPosition(const Duration(seconds: 5));
    await Future<void>.delayed(Duration.zero);

    expect(
      handler.currentSnapshot.position,
      const Duration(seconds: 65),
    );
    expect(
      handler.playbackState.value.updatePosition,
      const Duration(seconds: 65),
    );
    expect(handler.mediaItem.value?.duration, const Duration(seconds: 240));
  });

  test('recovers playback after transient interruption and auto-advances on completion', () async {
    handler.setPlayMode(PlayMode.sequential);
    await handler.playSong(song1, queue: [song1, song2], index: 0);
    expect(fakePlayer.playing, isTrue);

    // Transient interruption (e.g. navigation or WeChat voice)
    handler.handleInterruption(
      AudioInterruptionEvent(true, AudioInterruptionType.pause),
    );
    await Future<void>.delayed(Duration.zero);
    expect(fakePlayer.playing, isFalse);

    // Interruption ends -> playback automatically resumes
    handler.handleInterruption(
      AudioInterruptionEvent(false, AudioInterruptionType.pause),
    );
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(fakePlayer.playing, isTrue);

    // Song finishes -> automatically advances to Track 2 (even if completed fires twice)
    fakePlayer.emitCompleted(stillPlaying: true);
    fakePlayer.emitCompleted(stillPlaying: false);
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(handler.currentSnapshot.currentSong?.id, 2);
    expect(fakePlayer.playing, isTrue);
  });

  test('duck interruption lowers and restores volume; permanent loss stays paused', () async {
    await handler.playSong(song1, queue: [song1, song2], index: 0);
    expect(fakePlayer.volume, 1.0);

    handler.handleInterruption(
      AudioInterruptionEvent(true, AudioInterruptionType.duck),
    );
    await Future<void>.delayed(Duration.zero);
    expect(fakePlayer.volume, closeTo(0.2, 0.001));

    handler.handleInterruption(
      AudioInterruptionEvent(false, AudioInterruptionType.duck),
    );
    await Future<void>.delayed(Duration.zero);
    expect(fakePlayer.volume, closeTo(1.0, 0.001));

    // Permanent focus loss (e.g. user starts another media app)
    handler.handleInterruption(
      AudioInterruptionEvent(true, AudioInterruptionType.unknown),
    );
    await Future<void>.delayed(Duration.zero);
    expect(fakePlayer.playing, isFalse);

    handler.handleInterruption(
      AudioInterruptionEvent(false, AudioInterruptionType.unknown),
    );
    await Future<void>.delayed(Duration.zero);
    expect(fakePlayer.playing, isFalse);
  });

  test('pushes Bluetooth AVRCP lyrics dynamically and reverts when disabled', () async {
    handler.setBluetoothLyricsSettings(enabled: true, force: true);
    await handler.playSong(song1, queue: [song1, song2], index: 0);
    await Future<void>.delayed(const Duration(milliseconds: 10));

    fakePlayer.emitPosition(const Duration(seconds: 6));
    await Future<void>.delayed(Duration.zero);

    expect(handler.mediaItem.value?.title, '第一句歌词');
    expect(handler.mediaItem.value?.artist, 'Track 1 - Artist 1');

    fakePlayer.emitPosition(const Duration(seconds: 16));
    await Future<void>.delayed(Duration.zero);

    expect(handler.mediaItem.value?.title, '第二句歌词');

    handler.setBluetoothLyricsSettings(enabled: true, force: false);
    expect(handler.mediaItem.value?.title, 'Track 1');
    expect(handler.mediaItem.value?.artist, 'Artist 1');
  });

  test('advances to next song when play() future stays pending until completion', () async {
    fakePlayer.blockPlayUntilCompletion = true;
    handler.setPlayMode(PlayMode.sequential);

    await handler.playSong(song1, queue: [song1, song2], index: 0);
    expect(fakePlayer.playing, isTrue);

    fakePlayer.emitCompleted(stillPlaying: true);
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(handler.currentSnapshot.currentSong?.id, 2);
  });

  test('falls back to completion when streamed CUE WAV reports bogus 0xFFFFFFFF duration', () async {
    fakePlayer.nextSetUrlDuration = const Duration(milliseconds: 24347887);
    handler.setPlayMode(PlayMode.sequential);

    await handler.playSong(cueSong, queue: [cueSong, song2], index: 0);
    await Future<void>.delayed(Duration.zero);

    await handler.seek(const Duration(seconds: 230));
    await Future<void>.delayed(Duration.zero);

    // Buffered/duration report ~6h45m (0xFFFFFFFF WAV header); position hits 240s
    fakePlayer._bufferedPosition = const Duration(milliseconds: 24347887);
    fakePlayer.emitPosition(const Duration(seconds: 10));
    await Future<void>.delayed(Duration.zero);
    expect(handler.currentSnapshot.currentSong?.id, cueSong.id);

    // Next tick goes to 11s (230 + 11 = 241s >= 240s + 1s) -> advances to song2
    fakePlayer._position = const Duration(seconds: 11);
    fakePlayer._positionController.add(const Duration(seconds: 11));
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(handler.currentSnapshot.currentSong?.id, song2.id);
  });

  test('records play history on playSong, emits event, and skips duplicate on quality change', () async {
    final recordedEvents = <int>[];
    final sub = handler.historyRecordedStream.listen(recordedEvents.add);
    addTearDown(sub.cancel);

    await handler.playSong(song1, queue: [song1, song2], index: 0);
    await Future<void>.delayed(Duration.zero);

    expect(fakeApi.recordedHistorySongIds, [song1.id]);
    expect(recordedEvents, [song1.id]);

    // Changing quality reloads the stream without duplicating history
    handler.setQuality('320');
    await Future<void>.delayed(Duration.zero);

    expect(fakeApi.recordedHistorySongIds, [song1.id]);

    // Even if addHistory fails, playback still proceeds without setting an error
    fakeApi.failAddHistory = true;
    await handler.playSong(song2, queue: [song1, song2], index: 1);
    await Future<void>.delayed(Duration.zero);

    expect(handler.currentSnapshot.currentSong?.id, song2.id);
    expect(handler.currentSnapshot.error, isNull);
    expect(fakePlayer.playing, isTrue);
  });
}
