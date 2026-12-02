import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../config.dart';
import '../services/storage_service.dart';
import 'providers.dart';

/// Playback settings state with SharedPreferences persistence.
class PlaybackSettings {
  final bool eqEnabled;
  final String eqPresetName;
  final bool loudnessNormalizationEnabled;
  final String playMode;
  final String? quality;
  final bool bluetoothLyricsEnabled;
  final bool bluetoothLyricsForce;

  const PlaybackSettings({
    this.eqEnabled = false,
    this.eqPresetName = 'flat',
    this.loudnessNormalizationEnabled = true,
    this.playMode = 'sequential',
    this.quality,
    this.bluetoothLyricsEnabled = true,
    this.bluetoothLyricsForce = false,
  });

  PlaybackSettings copyWith({
    bool? eqEnabled,
    String? eqPresetName,
    bool? loudnessNormalizationEnabled,
    String? playMode,
    String? quality,
    bool clearQuality = false,
    bool? bluetoothLyricsEnabled,
    bool? bluetoothLyricsForce,
  }) {
    return PlaybackSettings(
      eqEnabled: eqEnabled ?? this.eqEnabled,
      eqPresetName: eqPresetName ?? this.eqPresetName,
      loudnessNormalizationEnabled:
          loudnessNormalizationEnabled ?? this.loudnessNormalizationEnabled,
      playMode: playMode ?? this.playMode,
      quality: clearQuality ? null : (quality ?? this.quality),
      bluetoothLyricsEnabled:
          bluetoothLyricsEnabled ?? this.bluetoothLyricsEnabled,
      bluetoothLyricsForce: bluetoothLyricsForce ?? this.bluetoothLyricsForce,
    );
  }
}

/// Notifier that persists playback settings to SharedPreferences.
class PlaybackSettingsNotifier extends StateNotifier<PlaybackSettings> {
  final StorageService _storage;

  PlaybackSettingsNotifier(this._storage) : super(const PlaybackSettings()) {
    _load();
  }

  void _load() {
    state = PlaybackSettings(
      eqEnabled: _storage.prefs.getBool(AppConfig.storageKeyEqEnabled) ?? false,
      eqPresetName:
          _storage.prefs.getString(AppConfig.storageKeyEqPreset) ?? 'flat',
      loudnessNormalizationEnabled:
          _storage.prefs.getBool(AppConfig.storageKeyLoudnessNormEnabled) ??
              true,
      playMode:
          _storage.prefs.getString(AppConfig.storageKeyPlayMode) ?? 'sequential',
      quality: _storage.prefs.getString(AppConfig.storageKeyQuality),
      bluetoothLyricsEnabled:
          _storage.prefs.getBool(AppConfig.storageKeyBluetoothLyricsEnabled) ??
              true,
      bluetoothLyricsForce:
          _storage.prefs.getBool(AppConfig.storageKeyBluetoothLyricsForce) ??
              false,
    );
  }

  void setEqEnabled(bool value) {
    state = state.copyWith(eqEnabled: value);
    _storage.prefs.setBool(AppConfig.storageKeyEqEnabled, value);
  }

  void setEqPreset(String presetName) {
    state = state.copyWith(eqPresetName: presetName);
    _storage.prefs.setString(AppConfig.storageKeyEqPreset, presetName);
  }

  void setLoudnessNormalization(bool value) {
    state = state.copyWith(loudnessNormalizationEnabled: value);
    _storage.prefs.setBool(AppConfig.storageKeyLoudnessNormEnabled, value);
  }

  void setPlayMode(String mode) {
    state = state.copyWith(playMode: mode);
    _storage.prefs.setString(AppConfig.storageKeyPlayMode, mode);
  }

  void setQuality(String? quality) {
    state = quality == null
        ? state.copyWith(clearQuality: true)
        : state.copyWith(quality: quality);
    if (quality != null) {
      _storage.prefs.setString(AppConfig.storageKeyQuality, quality);
    } else {
      _storage.prefs.remove(AppConfig.storageKeyQuality);
    }
  }

  void setBluetoothLyricsEnabled(bool value) {
    state = state.copyWith(bluetoothLyricsEnabled: value);
    _storage.prefs.setBool(AppConfig.storageKeyBluetoothLyricsEnabled, value);
  }

  void setBluetoothLyricsForce(bool value) {
    state = state.copyWith(bluetoothLyricsForce: value);
    _storage.prefs.setBool(AppConfig.storageKeyBluetoothLyricsForce, value);
  }
}

/// Playback settings provider.
final playbackSettingsProvider =
    StateNotifierProvider<PlaybackSettingsNotifier, PlaybackSettings>((ref) {
  final storage = ref.watch(storageServiceProvider);
  return PlaybackSettingsNotifier(storage);
});

/// Theme mode state with SharedPreferences persistence.
class ThemeModeNotifier extends StateNotifier<ThemeMode> {
  final StorageService _storage;

  ThemeModeNotifier(this._storage) : super(ThemeMode.system) {
    _load();
  }

  void _load() {
    final saved = _storage.prefs.getString(AppConfig.storageKeyThemeMode);
    switch (saved) {
      case 'light':
        state = ThemeMode.light;
        break;
      case 'dark':
        state = ThemeMode.dark;
        break;
      default:
        state = ThemeMode.system;
        break;
    }
  }

  void setThemeMode(ThemeMode mode) {
    state = mode;
    String value;
    switch (mode) {
      case ThemeMode.light:
        value = 'light';
        break;
      case ThemeMode.dark:
        value = 'dark';
        break;
      case ThemeMode.system:
        value = 'system';
        break;
    }
    _storage.prefs.setString(AppConfig.storageKeyThemeMode, value);
  }
}

/// Theme mode provider.
final themeModeProvider =
    StateNotifierProvider<ThemeModeNotifier, ThemeMode>((ref) {
  final storage = ref.watch(storageServiceProvider);
  return ThemeModeNotifier(storage);
});
