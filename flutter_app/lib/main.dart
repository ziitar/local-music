import 'package:audio_service/audio_service.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'app.dart';
import 'providers/providers.dart';
import 'services/api_client.dart';
import 'services/audio_handler.dart';
import 'services/cache_service.dart';
import 'services/equalizer_service.dart';
import 'services/loudness_service.dart';
import 'services/lyrics_service.dart';
import 'services/storage_service.dart';

late AudioPlayerHandler audioHandler;

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Initialize storage and API client
  final storage = StorageService();
  await storage.init();

  final apiClient = ApiClient(storage);
  final serverUrl = storage.serverUrl;
  if (serverUrl != null && serverUrl.isNotEmpty) {
    apiClient.updateBaseUrl(serverUrl);
  }

  // Initialize equalizer (must be before audio handler for Android pipeline)
  final eqService = EqualizerService();
  await eqService.init();
  final pipeline = eqService.getAudioPipeline();

  // Initialize cache, loudness, and shared lyrics service
  final cache = CacheService(storage, Dio());
  await cache.init();
  final loudness = LoudnessService();
  final lyricsService = LyricsService(apiClient);

  // Initialize audio handler with equalizer pipeline and playback services
  audioHandler = await AudioService.init<AudioPlayerHandler>(
    builder: () => AudioPlayerHandler(
      pipeline: pipeline,
      apiClient: apiClient,
      cacheService: cache,
      loudnessService: loudness,
      lyricsService: lyricsService,
    ),
    config: const AudioServiceConfig(
      androidNotificationChannelId: 'com.localmusic.audio',
      androidNotificationChannelName: 'Local Music',
      androidNotificationOngoing: false,
      androidStopForegroundOnPause: false,
    ),
  );
  await audioHandler.initAudioSession();

  runApp(
    ProviderScope(
      overrides: [
        storageServiceProvider.overrideWithValue(storage),
        apiClientProvider.overrideWithValue(apiClient),
        audioHandlerProvider.overrideWithValue(audioHandler),
        cacheServiceProvider.overrideWithValue(cache),
        loudnessServiceProvider.overrideWithValue(loudness),
        lyricsServiceProvider.overrideWithValue(lyricsService),
      ],
      child: const LocalMusicApp(),
    ),
  );
}
