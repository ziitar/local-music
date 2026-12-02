import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../theme/colors.dart';
import '../theme/text_styles.dart';
import '../models/eq_preset.dart';
import '../providers/auth_provider.dart';
import '../providers/player_provider.dart';
import '../providers/providers.dart';
import '../providers/settings_provider.dart';
import '../utils/responsive.dart';

class SettingsPage extends ConsumerWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final auth = ref.watch(authProvider);
    final storage = ref.watch(storageServiceProvider);
    final settings = ref.watch(playbackSettingsProvider);
    final bluetoothConnected = ref.watch(
      playerProvider.select((p) => p.bluetoothConnected),
    );
    final colors = AppColors.of(context);

    return Scaffold(
      appBar: AppBar(title: const Text('设置')),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final responsive = AppResponsive.fromConstraints(constraints);
          return Center(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: responsive.readableMaxWidth),
              child: ListView(
                padding: EdgeInsets.symmetric(
                  horizontal: responsive.isWide ? 16 : 0,
                  vertical: 8,
                ),
                children: [
          // User info
          if (auth.user != null)
            ListTile(
              leading: CircleAvatar(
                backgroundColor: colors.primary,
                child: const Icon(Icons.person, color: Colors.white),
              ),
              title: Text(auth.user!.username, style: AppTextStyles.titleMedium(context)),
              subtitle: Text(auth.user!.role, style: AppTextStyles.bodySmall(context)),
            ),
          Divider(color: colors.divider),

          // Server
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
            child: Text('服务器', style: AppTextStyles.labelLarge(context)),
          ),
          ListTile(
            leading: const Icon(Icons.dns),
            title: const Text('服务器地址'),
            subtitle: Text(storage.serverUrl ?? '未配置'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () {
              // TODO: show server config dialog
            },
          ),

          // Appearance
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
            child: Text('外观', style: AppTextStyles.labelLarge(context)),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: SegmentedButton<ThemeMode>(
              showSelectedIcon: !responsive.isVeryNarrow,
              segments: [
                ButtonSegment(
                  value: ThemeMode.system,
                  label: const Text('跟随系统', maxLines: 1, overflow: TextOverflow.ellipsis),
                  icon: responsive.isVeryNarrow ? null : const Icon(Icons.brightness_auto),
                ),
                ButtonSegment(
                  value: ThemeMode.light,
                  label: const Text('浅色', maxLines: 1),
                  icon: responsive.isVeryNarrow ? null : const Icon(Icons.light_mode),
                ),
                ButtonSegment(
                  value: ThemeMode.dark,
                  label: const Text('深色', maxLines: 1),
                  icon: responsive.isVeryNarrow ? null : const Icon(Icons.dark_mode),
                ),
              ],
              selected: {ref.watch(themeModeProvider)},
              onSelectionChanged: (modes) {
                ref.read(themeModeProvider.notifier).setThemeMode(modes.first);
              },
            ),
          ),

          // Playback
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
            child: Text('播放', style: AppTextStyles.labelLarge(context)),
          ),
          ListTile(
            leading: const Icon(Icons.high_quality),
            title: const Text('音质'),
            subtitle: Text(settings.quality ?? '原始'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _showQualityPicker(context, ref),
          ),

          // Equalizer toggle
          SwitchListTile(
            secondary: const Icon(Icons.equalizer),
            title: const Text('均衡器'),
            subtitle: const Text('关闭时音频不经过均衡器处理'),
            value: settings.eqEnabled,
            activeThumbColor: colors.primary,
            onChanged: (value) {
              ref.read(playbackSettingsProvider.notifier).setEqEnabled(value);
            },
          ),

          // Equalizer preset selector (visible when EQ enabled)
          if (settings.eqEnabled) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
              child: SizedBox(
                height: 42,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  children: EqPresets.all.map((preset) {
                    final isSelected = settings.eqPresetName == preset.name;
                    return Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        label: Text(preset.label),
                        selected: isSelected,
                        selectedColor: colors.primary,
                        onSelected: (_) {
                          ref.read(playbackSettingsProvider.notifier)
                              .setEqPreset(preset.name);
                        },
                      ),
                    );
                  }).toList(),
                ),
              ),
            ),
            ListTile(
              leading: const SizedBox(width: 24),
              title: const Text('详细均衡器'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => context.push('/equalizer'),
            ),
          ],

          // Loudness normalization toggle
          SwitchListTile(
            secondary: const Icon(Icons.volume_up),
            title: const Text('响度归一化'),
            subtitle: const Text('自动调整音量，使不同歌曲响度一致'),
            value: settings.loudnessNormalizationEnabled,
            activeThumbColor: colors.primary,
            onChanged: (value) {
              ref.read(playbackSettingsProvider.notifier)
                  .setLoudnessNormalization(value);
            },
          ),

          // Bluetooth / car lyrics toggle
          SwitchListTile(
            secondary: const Icon(Icons.bluetooth_audio),
            title: const Text('蓝牙/车载歌词'),
            subtitle: Text(
              bluetoothConnected
                  ? '已检测到蓝牙音频设备，播放时将推送歌词'
                  : '未检测到蓝牙音频设备，连接后自动生效',
            ),
            value: settings.bluetoothLyricsEnabled,
            activeThumbColor: colors.primary,
            onChanged: (value) {
              ref
                  .read(playbackSettingsProvider.notifier)
                  .setBluetoothLyricsEnabled(value);
            },
          ),
          if (settings.bluetoothLyricsEnabled)
            SwitchListTile(
              secondary: const SizedBox(width: 24),
              title: const Text('始终推送歌词（预览/调试）'),
              subtitle: const Text('未连接蓝牙时也在媒体通知栏同步显示歌词'),
              value: settings.bluetoothLyricsForce,
              activeThumbColor: colors.primary,
              onChanged: (value) {
                ref
                    .read(playbackSettingsProvider.notifier)
                    .setBluetoothLyricsForce(value);
              },
            ),

          // About
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
            child: Text('关于', style: AppTextStyles.labelLarge(context)),
          ),
          const ListTile(
            leading: Icon(Icons.info_outline),
            title: Text('版本'),
            subtitle: Text('1.0.0'),
          ),

          // Logout
          Divider(color: colors.divider),
          Padding(
            padding: const EdgeInsets.all(16),
            child: OutlinedButton.icon(
              onPressed: () async {
                await ref.read(authProvider.notifier).logout();
                if (context.mounted) context.go('/login');
              },
              icon: Icon(Icons.logout, color: colors.error),
              label: Text('退出登录', style: TextStyle(color: colors.error)),
            ),
          ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  void _showQualityPicker(BuildContext context, WidgetRef ref) {
    showModalBottomSheet(
      context: context,
      builder: (context) => _QualitySheet(),
    );
  }
}

class _QualitySheet extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final current = ref.watch(playbackSettingsProvider).quality;
    final colors = AppColors.of(context);

    return SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text('选择音质', style: AppTextStyles.titleLarge(context)),
          ),
          _buildOption(context, ref, '原始', null, current, colors),
          _buildOption(context, ref, '无损', 'lossless', current, colors),
          _buildOption(context, ref, '320K', '320', current, colors),
          _buildOption(context, ref, '192K', '192', current, colors),
          _buildOption(context, ref, '128K', '128', current, colors),
          const SizedBox(height: 16),
        ],
      ),
    );
  }

  Widget _buildOption(BuildContext context, WidgetRef ref, String label,
      String? value, String? current, AppColors colors) {
    final isSelected = current == value;
    return ListTile(
      title: Text(label),
      trailing: isSelected ? Icon(Icons.check, color: colors.primary) : null,
      onTap: () {
        ref.read(playbackSettingsProvider.notifier).setQuality(value);
        Navigator.pop(context);
      },
    );
  }
}
