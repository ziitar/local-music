// ignore_for_file: experimental_member_use

import 'dart:async';

import 'package:audio_session/audio_session.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_music/models/lyrics.dart';
import 'package:local_music/models/song.dart';
import 'package:local_music/services/api_client.dart';
import 'package:local_music/services/bluetooth_lyrics_formatter.dart';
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
  int getLyricsCalls = 0;
  final Map<String, Future<LyricsResponse> Function()> handlers;

  _FakeApiClient(this.handlers) : super(_FakeStorageService());

  @override
  Future<LyricsResponse> getLyrics(String title, String artist) {
    getLyricsCalls++;
    final key = '$title|$artist';
    final handler = handlers[key];
    if (handler != null) {
      return handler();
    }
    return Future.value(const LyricsResponse());
  }
}

void main() {
  const sampleSong = Song(
    id: 1,
    title: '夜曲',
    artist: '周杰伦',
    album: '十一月的萧邦',
    duration: 226,
    quality: 'lossless',
    format: '.flac',
  );

  const sampleLyrics = [
    LyricLine(timestamp: Duration(seconds: 5), text: '一群嗜血的蚂蚁'),
    LyricLine(timestamp: Duration(seconds: 12), text: '被腐肉所吸引'),
    LyricLine(timestamp: Duration(seconds: 18), text: '   '),
  ];

  group('BluetoothLyricsFormatter', () {
    test('detects Bluetooth and car audio output devices only', () {
      final speakerOnly = [
        AudioDevice(
          id: '1',
          name: 'Phone Speaker',
          isInput: false,
          isOutput: true,
          type: AudioDeviceType.builtInSpeaker,
        ),
        AudioDevice(
          id: '2',
          name: 'BT Mic',
          isInput: true,
          isOutput: false,
          type: AudioDeviceType.bluetoothSco,
        ),
      ];
      expect(
        BluetoothLyricsFormatter.hasBluetoothAudioOutput(speakerOnly),
        isFalse,
      );

      final withA2dp = [
        ...speakerOnly,
        AudioDevice(
          id: '3',
          name: 'Car Audio',
          isInput: false,
          isOutput: true,
          type: AudioDeviceType.bluetoothA2dp,
        ),
      ];
      expect(
        BluetoothLyricsFormatter.hasBluetoothAudioOutput(withA2dp),
        isTrue,
      );
    });

    test('formats active lyric line into title and song info into artist', () {
      final meta = BluetoothLyricsFormatter.format(
        song: sampleSong,
        lines: sampleLyrics,
        position: const Duration(seconds: 13),
        active: true,
      );

      expect(meta.title, '被腐肉所吸引');
      expect(meta.artist, '夜曲 - 周杰伦');
      expect(meta.album, '十一月的萧邦');
    });

    test('falls back to original song metadata before first lyric or when empty', () {
      final beforeFirst = BluetoothLyricsFormatter.format(
        song: sampleSong,
        lines: sampleLyrics,
        position: const Duration(seconds: 2),
        active: true,
      );
      expect(beforeFirst.title, '夜曲');
      expect(beforeFirst.artist, '周杰伦');

      final emptyLine = BluetoothLyricsFormatter.format(
        song: sampleSong,
        lines: sampleLyrics,
        position: const Duration(seconds: 20),
        active: true,
      );
      expect(emptyLine.title, '夜曲');
      expect(emptyLine.artist, '周杰伦');

      final disabled = BluetoothLyricsFormatter.format(
        song: sampleSong,
        lines: sampleLyrics,
        position: const Duration(seconds: 13),
        active: false,
      );
      expect(disabled.title, '夜曲');
      expect(disabled.artist, '周杰伦');
    });
  });

  group('LyricsService', () {
    test('caches results and deduplicates concurrent fetches', () async {
      final completer = Completer<LyricsResponse>();
      final api = _FakeApiClient({
        '夜曲|周杰伦': () => completer.future,
      });
      final service = LyricsService(api);

      final future1 = service.loadLyrics(sampleSong);
      final future2 = service.loadLyrics(sampleSong);

      expect(api.getLyricsCalls, 1);

      completer.complete(
        const LyricsResponse(lrc: '[00:05.00]一群嗜血的蚂蚁\n[00:12.00]被腐肉所吸引'),
      );

      final res1 = await future1;
      final res2 = await future2;
      expect(res1.lines.length, 2);
      expect(res2.lines.length, 2);

      // Subsequent call hits cache without extra API request.
      final res3 = await service.loadLyrics(sampleSong);
      expect(res3.lines.length, 2);
      expect(api.getLyricsCalls, 1);
    });

    test('finds active lyric index with binary search', () {
      expect(
        LyricsService.findActiveLyricIndex(sampleLyrics, const Duration(seconds: 4)),
        -1,
      );
      expect(
        LyricsService.findActiveLyricIndex(sampleLyrics, const Duration(seconds: 5)),
        0,
      );
      expect(
        LyricsService.findActiveLyricIndex(sampleLyrics, const Duration(seconds: 11)),
        0,
      );
      expect(
        LyricsService.findActiveLyricIndex(sampleLyrics, const Duration(seconds: 12)),
        1,
      );
      expect(
        LyricsService.findActiveLyricIndex(sampleLyrics, const Duration(seconds: 30)),
        2,
      );
    });
  });
}
