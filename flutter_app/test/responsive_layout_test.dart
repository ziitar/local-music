import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:just_audio/just_audio.dart';
import 'package:local_music/models/lyrics.dart';
import 'package:local_music/models/play_history.dart';
import 'package:local_music/models/song.dart';
import 'package:local_music/pages/home_page.dart';
import 'package:local_music/pages/settings_page.dart';
import 'package:local_music/pages/song_detail_page.dart';
import 'package:local_music/providers/providers.dart';
import 'package:local_music/services/api_client.dart';
import 'package:local_music/services/audio_handler.dart';
import 'package:local_music/services/lyrics_service.dart';
import 'package:local_music/services/storage_service.dart';
import 'package:local_music/theme/app_theme.dart';
import 'package:local_music/utils/responsive.dart';
import 'package:local_music/widgets/equalizer/equalizer_page.dart';
import 'package:local_music/widgets/layout/app_shell.dart';
import 'package:local_music/widgets/player/now_playing_panel.dart';
import 'package:local_music/widgets/player/player_bar.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeApiClient extends ApiClient {
  _FakeApiClient(super.storage);

  @override
  Future<List<PlayHistory>> listHistory({int limit = 50}) async {
    return const [
      PlayHistory(
        id: 1,
        playedAt: '2026-12-02T10:00:00Z',
        songId: 1,
        title: 'Test Track',
        artist: 'Test Artist',
        album: 'Test Album',
        duration: 200,
        quality: 'lossless',
        format: '.flac',
      ),
    ];
  }

  @override
  Future<void> addHistory(int songId) async {}

  @override
  Future<Song> getSong(int id) async => const Song(
        id: 1,
        title: 'Test Track',
        artist: 'Test Artist',
        album: 'Test Album',
        duration: 200,
        quality: 'lossless',
        format: '.flac',
      );

  @override
  Future<LyricsResponse> getLyrics(String title, String artist) async =>
      const LyricsResponse(lrc: '[00:01.00]Line 1\n[00:05.00]Line 2');
}

class _SimpleFakeAudioPlayer implements AudioPlayer {
  final _playerStateController = StreamController<PlayerState>.broadcast();
  final _positionController = StreamController<Duration>.broadcast();
  final _durationController = StreamController<Duration?>.broadcast();
  final _volumeController = StreamController<double>.broadcast();

  PlayerState _state = PlayerState(false, ProcessingState.idle);

  @override
  PlayerState get playerState => _state;

  @override
  bool get playing => _state.playing;

  @override
  ProcessingState get processingState => _state.processingState;

  @override
  Duration get position => Duration.zero;

  @override
  Duration get bufferedPosition => Duration.zero;

  @override
  Duration? get duration => const Duration(seconds: 200);

  @override
  double get volume => 1.0;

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
  Future<void> setVolume(double volume) async {}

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
  test('AppResponsive computes auto UI scaling for car screens and 1.0 for narrow split screens', () {
    const compactSplit = AppResponsive(width: 420, height: 708);
    expect(compactSplit.isCompact, isTrue);
    expect(compactSplit.uiScale, 1.0);
    expect(compactSplit.textScale, 1.0);

    const shortSplit = AppResponsive(width: 900, height: 420);
    expect(shortSplit.isShort, isTrue);
    expect(shortSplit.uiScale, 1.0);

    const carWide = AppResponsive(width: 1402, height: 708);
    expect(carWide.isExpanded, isTrue);
    expect(carWide.uiScale, greaterThan(1.10));
    expect(carWide.textScale, greaterThan(1.05));

    const car15Inch = AppResponsive(width: 1920, height: 1080);
    expect(car15Inch.isExpanded, isTrue);
    expect(car15Inch.uiScale, closeTo(1.22, 0.01));
  });

  testWidgets('AppShell adapts from ultra-wide car screen to medium and narrow split screen without overflow', (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    final storage = StorageService();
    await storage.init();
    storage.serverUrl = 'https://example.com';

    final api = _FakeApiClient(storage);
    final lyricsService = LyricsService(api);
    final handler = AudioPlayerHandler(
      player: _SimpleFakeAudioPlayer(),
      apiClient: api,
      lyricsService: lyricsService,
    );
    addTearDown(handler.dispose);

    const song = Song(
      id: 1,
      title: 'Test Track',
      artist: 'Test Artist',
      album: 'Test Album',
      duration: 200,
      quality: 'lossless',
      format: '.flac',
    );
    await handler.playSong(song, queue: [song], index: 0);

    Future<void> pumpAtSize(Size size) async {
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final router = GoRouter(
        initialLocation: '/',
        routes: [
          ShellRoute(
            builder: (context, state, child) => AppShell(child: child),
            routes: [
              GoRoute(
                path: '/',
                builder: (context, state) => const HomePage(),
              ),
            ],
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            storageServiceProvider.overrideWithValue(storage),
            apiClientProvider.overrideWithValue(api),
            audioHandlerProvider.overrideWithValue(handler),
            lyricsServiceProvider.overrideWithValue(lyricsService),
          ],
          child: MaterialApp.router(
            theme: AppTheme.darkTheme,
            routerConfig: router,
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(tester.takeException(), isNull);
    }

    // 1. Ultra-wide 16:9 car display (1402x708): extended NavigationRail + NowPlayingPanel
    await pumpAtSize(const Size(1402, 708));
    expect(find.byType(NavigationRail), findsOneWidget);
    expect(find.byType(NowPlayingPanel), findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);

    // 2. Half split-screen (700x708): compact NavigationRail + wide PlayerBar
    await pumpAtSize(const Size(700, 708));
    expect(find.byType(NavigationRail), findsOneWidget);
    expect(find.byType(NowPlayingPanel), findsNothing);
    expect(find.byType(PlayerBar), findsOneWidget);

    // 3. Narrow 1/3 split-screen (420x708): bottom NavigationBar + compact PlayerBar
    await pumpAtSize(const Size(420, 708));
    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.byType(NavigationRail), findsNothing);
    expect(find.byType(PlayerBar), findsOneWidget);

    // 4. Tiny split window (340x480): no overflow
    await pumpAtSize(const Size(340, 480));
    expect(find.byType(NavigationBar), findsOneWidget);

    // 5. Extreme narrow split window (240x500): no overflow
    await pumpAtSize(const Size(240, 500));
    expect(find.byType(NavigationBar), findsOneWidget);
  });

  testWidgets('SongDetailPage, EqualizerPage, and SettingsPage render cleanly across wide and split sizes', (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    final storage = StorageService();
    await storage.init();
    storage.serverUrl = 'https://example.com';

    final api = _FakeApiClient(storage);
    final lyricsService = LyricsService(api);
    final handler = AudioPlayerHandler(
      player: _SimpleFakeAudioPlayer(),
      apiClient: api,
      lyricsService: lyricsService,
    );
    addTearDown(handler.dispose);

    const song = Song(
      id: 1,
      title: 'Test Track',
      artist: 'Test Artist',
      album: 'Test Album',
      duration: 200,
      quality: 'lossless',
      format: '.flac',
    );
    await handler.playSong(song, queue: [song], index: 0);

    for (final size in const [
      Size(1402, 708),
      Size(760, 400),
      Size(340, 480),
    ]) {
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));

      for (final page in const [
        SongDetailPage(id: 1),
        EqualizerPage(),
        SettingsPage(),
      ]) {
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
              home: page,
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        expect(tester.takeException(), isNull, reason: 'Overflow/error for $page at $size');
      }
    }
  });
}
