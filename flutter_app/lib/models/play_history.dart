import 'package:json_annotation/json_annotation.dart';
import 'song.dart';

part 'play_history.g.dart';

@JsonSerializable()
class PlayHistory {
  final int id;
  @JsonKey(name: 'played_at')
  final String playedAt;
  @JsonKey(name: 'song_id')
  final int songId;
  final String title;
  @JsonKey(defaultValue: 'Unknown Artist')
  final String artist;
  @JsonKey(defaultValue: 'Unknown Album')
  final String album;
  @JsonKey(defaultValue: 0)
  final int duration;
  @JsonKey(defaultValue: '')
  final String quality;
  @JsonKey(defaultValue: '')
  final String format;
  @JsonKey(name: 'cover_image')
  final String? coverImage;

  const PlayHistory({
    required this.id,
    required this.playedAt,
    required this.songId,
    required this.title,
    required this.artist,
    required this.album,
    required this.duration,
    required this.quality,
    required this.format,
    this.coverImage,
  });

  factory PlayHistory.fromJson(Map<String, dynamic> json) =>
      _$PlayHistoryFromJson(json);
  Map<String, dynamic> toJson() => _$PlayHistoryToJson(this);

  /// Convert to [Song] for playback.
  Song toSong() => Song(
        id: songId,
        title: title,
        artist: artist,
        album: album,
        duration: duration,
        quality: quality,
        format: format,
        coverImage: coverImage,
      );
}
