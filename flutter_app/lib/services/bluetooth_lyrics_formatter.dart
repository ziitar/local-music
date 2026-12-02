// ignore_for_file: experimental_member_use

import 'package:audio_session/audio_session.dart';
import '../models/lyrics.dart';
import '../models/song.dart';
import 'lyrics_service.dart';

/// Formatted metadata strings pushed to the platform media session.
class BluetoothMetadata {
  final String title;
  final String artist;
  final String album;

  const BluetoothMetadata({
    required this.title,
    required this.artist,
    required this.album,
  });

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is BluetoothMetadata &&
            other.title == title &&
            other.artist == artist &&
            other.album == album);
  }

  @override
  int get hashCode => Object.hash(title, artist, album);
}

/// Helper for Bluetooth audio device detection and AVRCP lyric metadata formatting.
class BluetoothLyricsFormatter {
  static const Set<AudioDeviceType> _bluetoothOutputTypes = {
    AudioDeviceType.bluetoothA2dp,
    AudioDeviceType.bluetoothSco,
    AudioDeviceType.bluetoothLe,
    AudioDeviceType.carAudio,
    AudioDeviceType.hearingAid,
  };

  /// Returns true if any connected output audio device is a Bluetooth/car device.
  static bool hasBluetoothAudioOutput(Iterable<AudioDevice> devices) {
    for (final device in devices) {
      if (device.isOutput && _bluetoothOutputTypes.contains(device.type)) {
        return true;
      }
    }
    return false;
  }

  /// Formats metadata for the active media item.
  ///
  /// When [active] is true and a non-empty lyric line is active at [position],
  /// [title] becomes the lyric line and [artist] becomes `"${song.title} - ${song.artist}"`.
  /// Otherwise it falls back to the song's original title and artist.
  static BluetoothMetadata format({
    required Song song,
    required List<LyricLine> lines,
    required Duration position,
    required bool active,
  }) {
    if (active && lines.isNotEmpty) {
      final index = LyricsService.findActiveLyricIndex(lines, position);
      if (index >= 0) {
        final lyricText = lines[index].text.trim();
        if (lyricText.isNotEmpty) {
          return BluetoothMetadata(
            title: lyricText,
            artist: '${song.title} - ${song.artist}',
            album: song.album,
          );
        }
      }
    }

    return BluetoothMetadata(
      title: song.title,
      artist: song.artist,
      album: song.album,
    );
  }
}
