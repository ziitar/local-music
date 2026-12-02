import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:local_music/models/lyrics.dart';
import 'package:local_music/models/song.dart';
import 'package:local_music/pages/song_detail_page.dart';
import 'package:local_music/providers/providers.dart';
import 'package:local_music/services/api_client.dart';
import 'package:local_music/services/audio_handler.dart';
import 'package:local_music/services/lyrics_service.dart';
import 'package:local_music/services/storage_service.dart';
import 'package:local_music/theme/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeApiClient extends ApiClient {
  final Map<int, Song> songs;
  final Map<String, Future<LyricsResponse> Function()> lyricsHandlers;

  _FakeApiClient({
    required StorageService storage,
    required this.songs,
    required this.lyricsHandlers,
  }) : super(storage);

  @override
  Future<Song> getSong(int id) async => songs[id]!;

  @override
  Future<void> addHistory(int songId) async {}

  @override
  Future<LyricsResponse> getLyrics(String title, String artist) {
    final handler = lyricsHandlers['$title|$artist'];
    if (handler != null) return handler();
    return Future.value(const LyricsResponse());
  }
}

class _SimpleFakeAudioPlayer implements AudioPlayer {
  final _playerStateController = StreamController<PlayerState>.broadcast();
  final _positionController = StreamController<Duration>.broadcast();
  final _durationController = StreamController<Duration?>.broadcast();
  final _volumeController = StreamController<double>.broadcast();

  PlayerState _state = PlayerState(false, ProcessingState.idle);
  Duration _position = Duration.zero;
  double _volume = 1.0;

  @override
  PlayerState get playerState => _state;

  @override
  bool get playing => _state.playing;

  @override
  ProcessingState get processingState => _state.processingState;

  @override
  Duration get position => _position;

  @override
  Duration get bufferedPosition => _position;

  @override
  Duration? get duration => const Duration(seconds: 200);

  @override
  double get volume => _volume;

  @override
  double get speed => 1.0;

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
    _position = initialPosition ?? Duration.zero;
    _state = PlayerState(false, ProcessingState.ready);
    _playerStateController.add(_state);
    return const Duration(seconds: 200);
  }

  @override
  Future<void> play() async {
    _state = PlayerState(true, ProcessingState.ready);
    _playerStateController.add(_state);
  }

  @override
  Future<void> pause() async {
    _state = PlayerState(false, _state.processingState);
    _playerStateController.add(_state);
  }

  @override
  Future<void> setVolume(double volume) async {
    _volume = volume;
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
  testWidgets(
    'SongDetailPage updates lyrics reliably when skipping songs while on lyrics view',
    (WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({});
      final storage = StorageService();
      await storage.init();
      storage.serverUrl = 'https://example.com';

      const song1 = Song(
        id: 1,
        title: '第一首歌',
        artist: '歌手A',
        album: '专辑1',
        duration: 180,
        quality: 'lossless',
        format: '.flac',
      );
      const song2 = Song(
        id: 2,
        title: '第二首歌',
        artist: '歌手B',
        album: '专辑2',
        duration: 200,
        quality: 'lossless',
        format: '.flac',
      );
      const song3 = Song(
        id: 3,
        title: '纯音乐',
        artist: '歌手C',
        album: '专辑3',
        duration: 150,
        quality: 'lossless',
        format: '.flac',
      );

      final song2LyricsCompleter = Completer<LyricsResponse>();
      final api = _FakeApiClient(
        storage: storage,
        songs: {1: song1, 2: song2, 3: song3},
        lyricsHandlers: {
          '第一首歌|歌手A': () async =>
              const LyricsResponse(lrc: '[00:01.00]第一首第一行歌词'),
          '第二首歌|歌手B': () => song2LyricsCompleter.future,
          '纯音乐|歌手C': () async => const LyricsResponse(lrc: null),
        },
      );
      final lyricsService = LyricsService(api);
      final handler = AudioPlayerHandler(
        player: _SimpleFakeAudioPlayer(),
        apiClient: api,
        lyricsService: lyricsService,
      );
      addTearDown(handler.dispose);

      await handler.playQueue([song1, song2, song3], startIndex: 0);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            storageServiceProvider.overrideWithValue(storage),
            apiClientProvider.overrideWithValue(api),
            audioHandlerProvider.overrideWithValue(handler),
            lyricsServiceProvider.overrideWithValue(lyricsService),
          ],
          child: MaterialApp(
            theme: AppTheme.darkTheme,
            home: const SongDetailPage(id: 1),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      // Switch to lyrics view
      await tester.tap(find.byIcon(Icons.lyrics));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('第一首第一行歌词'), findsOneWidget);

      // Tap next song while remaining on lyrics view
      await tester.tap(find.byIcon(Icons.skip_next));
      await tester.pump();
      expect(find.text('歌词加载中...'), findsOneWidget);

      // Complete async lyrics fetch for Song 2
      song2LyricsCompleter.complete(
        const LyricsResponse(lrc: '[00:01.00]第二首新歌词出现啦'),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.text('歌词加载中...'), findsNothing);
      expect(find.text('第二首新歌词出现啦'), findsOneWidget);

      // Advance to Song 3 which has no lyrics -> shows "暂无歌词", not stuck loading
      await tester.tap(find.byIcon(Icons.skip_next));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.text('歌词加载中...'), findsNothing);
      expect(find.text('暂无歌词'), findsOneWidget);
    },
    timeout: const Timeout(Duration(seconds: 15)),
  );
}
