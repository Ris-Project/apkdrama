import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../app_state/boss_key_prefs.dart';
import '../app_state/danmaku_prefs.dart';
import '../app_state/playback_prefs.dart';
import '../services/device_profile.dart';
import '../theme/app_colors.dart';
import '../widgets/ambient_glow.dart';
import '../widgets/boss_key_capture_dialog.dart';
import '../widgets/danmaku_settings_common.dart';
import '../widgets/page_header.dart';
import '../widgets/page_layout.dart';
import '../widgets/setting_tile.dart';
import '../widgets/settings_group.dart';

/// 打开「播放设置」页（设置页入口）。
Future<void> openPlaybackSettings(BuildContext context) {
  return Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (BuildContext _) => const PlaybackSettingsScreen(),
    ),
  );
}

/// 播放设置：把播放页里分散的手势 / 弹层开关集中到设置页。
///
/// 全部走 `app_state` 的全局 notifier（与播放页同一份），改动即时生效
/// 并在下次启动沿用；不在这里复制播放页的运行时状态。
class PlaybackSettingsScreen extends StatefulWidget {
  const PlaybackSettingsScreen({super.key});

  @override
  State<PlaybackSettingsScreen> createState() => _PlaybackSettingsScreenState();
}

class _PlaybackSettingsScreenState extends State<PlaybackSettingsScreen> {
  /// 桌面预加载开关是普通全局布尔（播放页直接读），本地留一份用于重绘。
  bool _preloadEnabled = windowsPreloadEnabled;

  @override
  Widget build(BuildContext context) {
    final double horizontal = horizontalFormPadding(context);
    return Scaffold(
      backgroundColor: context.colors.page,
      body: AmbientGlow(
        child: Column(
          children: <Widget>[
            const PageHeader(title: 'Setelan Pemutaran'),
            Expanded(
              child: ListView(
                padding: EdgeInsets.fromLTRB(horizontal, 10, horizontal, 28),
                children: <Widget>[
                  const SettingsSectionTitle(text: 'Kebiasaan Pemutaran'),
                  SettingsGroup(
                    children: <Widget>[
                      ValueListenableBuilder<double>(
                        valueListenable: playbackRateNotifier,
                        builder:
                            (
                              BuildContext context,
                              double rate,
                              Widget? child,
                            ) {
                              return SettingTile(
                                icon: Icons.speed_rounded,
                                title: 'Kecepatan bawaan',
                                value: _rateText(rate),
                                onTap: () => _pickRate(context, rate),
                              );
                            },
                      ),
                      ValueListenableBuilder<String>(
                        valueListenable: preferredDefinitionNotifier,
                        builder:
                            (
                              BuildContext context,
                              String definition,
                              Widget? child,
                            ) {
                              return SettingTile(
                                icon: Icons.hd_outlined,
                                title: 'Kualitas bawaan',
                                value: playbackDefinitionLabel(definition),
                                onTap: () =>
                                    _pickDefinition(context, definition),
                              );
                            },
                      ),
                      // 竖屏单击行为只在手机端生效，桌面展示会误导
                      // （与下一集预加载的 Windows-only 同一约定）。
                      if (Platform.isAndroid || Platform.isIOS)
                        ValueListenableBuilder<PortraitControlsMode>(
                          valueListenable: portraitControlsModeNotifier,
                          builder:
                              (
                                BuildContext context,
                                PortraitControlsMode mode,
                                Widget? child,
                              ) {
                                return SettingTile(
                                  icon: Icons.touch_app_rounded,
                                  title: 'Bilah kontrol portrait',
                                  value: mode.label,
                                  onTap: () =>
                                      _pickPortraitControls(context, mode),
                                );
                              },
                        ),
                      ValueListenableBuilder<bool>(
                        valueListenable: autoPlayNotifier,
                        builder:
                            (
                              BuildContext context,
                              bool enabled,
                              Widget? child,
                            ) {
                              return SettingTile(
                                icon: Icons.playlist_play_rounded,
                                title: 'Lanjut otomatis ke episode berikutnya',
                                showDivider: false,
                                trailing: Switch(
                                  value: enabled,
                                  onChanged: (bool value) =>
                                      saveAutoPlay(value),
                                  materialTapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                ),
                              );
                            },
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  // 下一集预加载只在桌面播放链路生效，移动端展示会误导。
                  if (Platform.isWindows) ...<Widget>[
                    const SizedBox(height: 16),
                    const SettingsSectionTitle(text: 'Gambar & Performa'),
                    SettingsGroup(
                      children: <Widget>[
                        SettingTile(
                          icon: Icons.bolt_rounded,
                          title: 'Siapkan episode berikutnya lebih awal',
                          showDivider: false,
                          trailing: Switch(
                            value: _preloadEnabled,
                            onChanged: (bool value) {
                              setState(() => _preloadEnabled = value);
                              saveWindowsPreload(value);
                            },
                            materialTapTargetSize:
                                MaterialTapTargetSize.shrinkWrap,
                          ),
                        ),
                      ],
                    ),
                  ],
                  // 老板键只在桌面窗口体系成立（全局热键 + 隐藏窗口），
                  // 移动端没有窗口可藏，展示会误导。用 defaultTargetPlatform
                  // 与播放页判定一致，widget 测试可覆盖为桌面。
                  if (defaultTargetPlatform == TargetPlatform.windows ||
                      defaultTargetPlatform == TargetPlatform.macOS ||
                      defaultTargetPlatform == TargetPlatform.linux) ...<Widget>[
                    const SizedBox(height: 16),
                    const SettingsSectionTitle(text: 'Tombol Boss'),
                    SettingsGroup(
                      children: <Widget>[
                        ValueListenableBuilder<bool>(
                          valueListenable: bossKeyEnabledNotifier,
                          builder:
                              (
                                BuildContext context,
                                bool enabled,
                                Widget? child,
                              ) {
                                return SettingTile(
                                  icon: Icons.visibility_off_rounded,
                                  title: 'Tombol Boss',
                                  trailing: Switch(
                                    value: enabled,
                                    onChanged: (bool value) =>
                                        saveBossKeyEnabled(value),
                                    materialTapTargetSize:
                                        MaterialTapTargetSize.shrinkWrap,
                                  ),
                                );
                              },
                        ),
                        ValueListenableBuilder<BossKeyCombo>(
                          valueListenable: bossKeyComboNotifier,
                          builder:
                              (
                                BuildContext context,
                                BossKeyCombo combo,
                                Widget? child,
                              ) {
                                return SettingTile(
                                  icon: Icons.keyboard_rounded,
                                  title: 'Kombinasi tombol',
                                  value: combo.label,
                                  onTap: () async {
                                    final BossKeyCombo? picked =
                                        await showBossKeyCaptureDialog(context);
                                    if (picked != null) {
                                      await saveBossKeyCombo(picked);
                                    }
                                  },
                                );
                              },
                        ),
                        ValueListenableBuilder<bool>(
                          valueListenable: bossAutoStopNotifier,
                          builder:
                              (
                                BuildContext context,
                                bool enabled,
                                Widget? child,
                              ) {
                                return SettingTile(
                                  icon: Icons.pause_circle_outline_rounded,
                                  title: 'Jeda otomatis saat disembunyikan',
                                  showDivider: false,
                                  trailing: Switch(
                                    value: enabled,
                                    onChanged: (bool value) =>
                                        saveBossAutoStop(value),
                                    materialTapTargetSize:
                                        MaterialTapTargetSize.shrinkWrap,
                                  ),
                                );
                              },
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'Saat memutar, tekan kombinasi tombol di atas untuk menyembunyikan jendela seketika; tekan lagi untuk memulihkan dan melanjutkan; juga berlaku di mode jendela kecil.',
                      style: TextStyle(
                        fontSize: 11,
                        height: 1.5,
                        color: context.colors.textTertiary,
                      ),
                    ),
                  ],
                  // 视频兼容输出只在 Android 上有意义（issue #150）：
                  // 桌面与 iOS 没有该引擎分支的适用场景，展示只会误导。
                  // 用 defaultTargetPlatform 与视频输出层口径一致；
                  // widget 测试默认报 Android，开关交互可测。
                  if (defaultTargetPlatform == TargetPlatform.android) ...<
                    Widget
                  >[
                    const SizedBox(height: 16),
                    const SettingsSectionTitle(text: 'Gambar & Performa'),
                    SettingsGroup(
                      children: <Widget>[
                        ValueListenableBuilder<bool>(
                          valueListenable: surfaceTextureCompatNotifier,
                          builder:
                              (
                                BuildContext context,
                                bool enabled,
                                Widget? child,
                              ) {
                                return SettingTile(
                                  icon: Icons.video_settings_rounded,
                                  title: 'Output video kompatibel',
                                  showDivider: false,
                                  trailing: Switch(
                                    value: enabled,
                                    onChanged: (bool value) {
                                      unawaited(
                                        saveSurfaceTextureCompat(value),
                                      );
                                      unawaited(applySurfaceCompat(value));
                                    },
                                    materialTapTargetSize:
                                        MaterialTapTargetSize.shrinkWrap,
                                  ),
                                );
                              },
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'Aktifkan jika TV box tertentu patah-patah memutar video HD; model bermasalah yang sudah terverifikasi akan aktif otomatis. Berlaku pada pemutar berikutnya setelah diubah.',
                      style: TextStyle(
                        fontSize: 11,
                        height: 1.5,
                        color: context.colors.textTertiary,
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                  const SettingsSectionTitle(text: 'Danmaku'),
                  const _DanmakuPrefsGroup(),
                  const SizedBox(height: 12),
                  Text(
                    'Saklar bernama sama di halaman pemutar memakai setelan yang sama; mengubah di mana pun akan tersinkron.',
                    style: TextStyle(
                      fontSize: 11,
                      height: 1.5,
                      color: context.colors.textTertiary,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _pickRate(BuildContext context, double current) {
    return _pickOption<double>(
      context,
      title: 'Kecepatan bawaan',
      options: kPlaybackRateOptions,
      selected: current,
      labelOf: _rateText,
      onPick: (double rate) => savePlaybackRate(rate),
    );
  }

  Future<void> _pickPortraitControls(
    BuildContext context,
    PortraitControlsMode current,
  ) {
    return _pickOption<PortraitControlsMode>(
      context,
      title: 'Bilah kontrol portrait',
      options: kPortraitControlsModeOptions,
      selected: current,
      labelOf: (PortraitControlsMode mode) => mode.label,
      onPick: (PortraitControlsMode mode) =>
          savePortraitControlsMode(mode),
    );
  }

  Future<void> _pickDefinition(BuildContext context, String current) {
    return _pickOption<String>(
      context,
      title: 'Kualitas bawaan',
      options: kPlaybackDefinitionOptions,
      selected: current,
      labelOf: playbackDefinitionLabel,
      onPick: (String definition) =>
          savePreferredDefinition(definition),
    );
  }
}

/// 倍速文案：整数档显示 `1x`，半档显示 `0.75x`。
String _rateText(double rate) {
  final String text = rate == rate.roundToDouble()
      ? rate.toStringAsFixed(0)
      : '$rate';
  return '${text}x';
}

/// 弹幕偏好：开关 + 字号 / 速度 / 位置（与播放页面板同一份数据）。
class _DanmakuPrefsGroup extends StatelessWidget {
  const _DanmakuPrefsGroup();

  @override
  Widget build(BuildContext context) {
    final AppColors colors = context.colors;
    return SettingsGroup(
      children: <Widget>[
        ValueListenableBuilder<bool>(
          valueListenable: danmakuEnabledNotifier,
          builder: (BuildContext context, bool enabled, Widget? child) {
            return SettingTile(
              icon: Icons.subtitles_outlined,
              title: 'Tampilkan danmaku',
              showDivider: false,
              trailing: Switch(
                value: enabled,
                onChanged: (bool value) => saveDanmakuEnabled(value),
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
            );
          },
        ),
        ValueListenableBuilder<DanmakuSettings>(
          valueListenable: danmakuSettingsNotifier,
          builder: (BuildContext context, DanmakuSettings settings, _) {
            return Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  _PrefLabel(text: 'Ukuran huruf', colors: colors),
                  _ChoiceRow<double>(
                    choices: kMobileDanmakuSizes,
                    selected: settings.fontSize,
                    onSelected: (double value) => applyDanmakuSettings(
                      settings.copyWith(fontSize: value),
                    ),
                  ),
                  _PrefLabel(text: 'Kecepatan bergulir', colors: colors),
                  _ChoiceRow<int>(
                    choices: kMobileDanmakuSpeeds,
                    selected: settings.travel.inMilliseconds,
                    onSelected: (int value) => applyDanmakuSettings(
                      settings.copyWith(travel: Duration(milliseconds: value)),
                    ),
                  ),
                  _PrefLabel(text: 'Posisi tampil', colors: colors),
                  _ChoiceRow<DanmakuArea>(
                    choices: kDanmakuAreas,
                    selected: settings.area,
                    onSelected: (DanmakuArea value) => applyDanmakuSettings(
                      settings.copyWith(area: value),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ],
    );
  }
}

class _PrefLabel extends StatelessWidget {
  const _PrefLabel({required this.text, required this.colors});

  final String text;
  final AppColors colors;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 7),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 12,
          height: 1.2,
          color: colors.textSecondary,
        ),
      ),
    );
  }
}

/// 等宽档位行：设置页用主题色，不复用播放页的深色档位样式。
class _ChoiceRow<T> extends StatelessWidget {
  const _ChoiceRow({
    required this.choices,
    required this.selected,
    required this.onSelected,
  });

  final List<DanmakuChoice<T>> choices;
  final T selected;
  final ValueChanged<T> onSelected;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        children: <Widget>[
          for (int i = 0; i < choices.length; i++)
            Expanded(
              child: Padding(
                padding: EdgeInsets.only(left: i == 0 ? 0 : 8),
                child: _ChoiceButton(
                  label: choices[i].label,
                  selected: choices[i].value == selected,
                  onTap: () => onSelected(choices[i].value),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _ChoiceButton extends StatelessWidget {
  const _ChoiceButton({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final AppColors colors = context.colors;
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: selected ? colors.accentSoft : colors.surfaceMuted,
        borderRadius: BorderRadius.circular(9),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Container(
            height: 34,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(9),
              border: Border.all(
                color: selected ? colors.accentSoftBorder : Colors.transparent,
                width: 0.8,
              ),
            ),
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12.5,
                height: 1.2,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                color: selected ? colors.accentText : colors.textSecondary,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 单选弹层：点选即回调并关闭。
Future<void> _pickOption<T>(
  BuildContext context, {
  required String title,
  required List<T> options,
  required T selected,
  required String Function(T) labelOf,
  required ValueChanged<T> onPick,
}) async {
  final T? picked = await showModalBottomSheet<T>(
    context: context,
    backgroundColor: context.colors.surface,
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
    ),
    builder: (BuildContext context) => _OptionSheet<T>(
      title: title,
      options: options,
      selected: selected,
      labelOf: labelOf,
    ),
  );
  if (picked != null) {
    onPick(picked);
  }
}

class _OptionSheet<T> extends StatelessWidget {
  const _OptionSheet({
    required this.title,
    required this.options,
    required this.selected,
    required this.labelOf,
  });

  final String title;
  final List<T> options;
  final T selected;
  final String Function(T) labelOf;

  @override
  Widget build(BuildContext context) {
    final AppColors colors = context.colors;
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.only(left: 4, bottom: 12),
              child: Text(
                title,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: colors.textPrimary,
                ),
              ),
            ),
            for (final T option in options)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: _ChoiceButton(
                  label: labelOf(option),
                  selected: option == selected,
                  onTap: () => Navigator.of(context).pop(option),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
