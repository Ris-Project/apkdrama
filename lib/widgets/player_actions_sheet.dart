import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../app_state/playback_prefs.dart';
import '../app_state/tv_prefs.dart';
import '../theme/app_colors.dart';
import '../utils/copy_title.dart';

/// Overlay "Setelan Pemutar" halaman putar mobile.
///
/// Menerima dua pintu masuk: rail kanan dan tekan lama tengah: kualitas, setelan danmaku, autoplay, volume.
/// Item yang jarang dipakai tetapi perlu diatur cepat saat memutar dipusatkan di sini, menghindari bar kontrol bawah sesak.
Future<void> showPlayerActionsSheet(
  BuildContext context, {
  required bool autoPlay,
  required ValueChanged<bool> onAutoPlayChanged,
  required double volume,
  required bool muted,
  required ValueChanged<double> onVolumeChanged,
  required String qualityLabel,
  required VoidCallback onQuality,
  required VoidCallback onDanmakuSettings,
  required String downloadLabel,
  required bool downloadDone,
  VoidCallback? onDownload,
  bool showPortraitControls = false,
  String? dramaTitle,
  int? episodeNumber,
  String? episodeTitle,
}) {
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    builder: (BuildContext context) => PlayerActionsSheet(
      autoPlay: autoPlay,
      onAutoPlayChanged: onAutoPlayChanged,
      volume: volume,
      muted: muted,
      onVolumeChanged: onVolumeChanged,
      qualityLabel: qualityLabel,
      onQuality: onQuality,
      onDanmakuSettings: onDanmakuSettings,
      downloadLabel: downloadLabel,
      downloadDone: downloadDone,
      onDownload: onDownload,
      showPortraitControls: showPortraitControls,
      dramaTitle: dramaTitle,
      episodeNumber: episodeNumber,
      episodeTitle: episodeTitle,
    ),
  );
}

class PlayerActionsSheet extends StatefulWidget {
  const PlayerActionsSheet({
    super.key,
    required this.autoPlay,
    required this.onAutoPlayChanged,
    required this.volume,
    required this.muted,
    required this.onVolumeChanged,
    required this.qualityLabel,
    required this.onQuality,
    required this.onDanmakuSettings,
    required this.downloadLabel,
    required this.downloadDone,
    this.onDownload,
    this.showPortraitControls = false,
    this.dramaTitle,
    this.episodeNumber,
    this.episodeTitle,
  });

  final bool autoPlay;
  final ValueChanged<bool> onAutoPlayChanged;
  final double volume;
  final bool muted;
  final ValueChanged<double> onVolumeChanged;
  final String qualityLabel;
  final VoidCallback onQuality;
  final VoidCallback onDanmakuSettings;

  /// Teks status baris unduhan (unduh episode ini / Mengunduh... / Selesai diunduh); [downloadDone] adalah
  /// saat true, baris menjadi tidak dapat diklik.
  final String downloadLabel;
  final bool downloadDone;
  final VoidCallback? onDownload;

  /// Mode potret ponsel menampilkan 'bar kontrol mode potret' (issue #161), menggunakan preferensi yang sama dengan halaman pengaturan.
  final bool showPortraitControls;

  /// "Salin judul" global: ketuk baris = judul langsung masuk clipboard.
  /// [episodeNumber] terisi (dari pemutar) → salinan judul drama otomatis
  /// menyertakan episode yang sedang diputar: `Judul - Episode N`.
  final String? dramaTitle;
  final int? episodeNumber;
  final String? episodeTitle;

  @override
  State<PlayerActionsSheet> createState() => _PlayerActionsSheetState();
}

class _PlayerActionsSheetState extends State<PlayerActionsSheet> {
  late bool _autoPlay = widget.autoPlay;
  late double _volume = widget.volume;
  late bool _muted = widget.muted;

  void _dismissThen(VoidCallback action) {
    Navigator.of(context).pop();
    action();
  }

  /// Tiga pilihan di kontrol bar mode potret: tumpang tindih di lapisan saat ini, setelah pilih hanya tutup lapisan pilihan,
  /// Nilai baris ini diperbarui secara otomatis oleh [portraitControlsModeNotifier].
  void _pickPortraitControls(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (BuildContext context) {
        return SafeArea(
          top: false,
          child: Container(
            decoration: const BoxDecoration(
              color: AppTokens.immersiveSurface,
              borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                const _SheetHandle(),
                for (final PortraitControlsMode mode
                    in kPortraitControlsModeOptions)
                  ValueListenableBuilder<PortraitControlsMode>(
                    valueListenable: portraitControlsModeNotifier,
                    builder:
                        (
                          BuildContext context,
                          PortraitControlsMode selected,
                          Widget? child,
                        ) => _SheetRow(
                          icon: Icons.touch_app_rounded,
                          label: mode.label,
                          trailing: mode == selected
                              ? const Icon(
                                  Icons.check_rounded,
                                  size: 20,
                                  color: Colors.white,
                                )
                              : null,
                          onTap: () {
                            unawaited(savePortraitControlsMode(mode));
                            Navigator.of(context).pop();
                          },
                        ),
                  ),
                const SizedBox(height: 8),
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final String quality = widget.qualityLabel.isEmpty
        ? 'Otomatis'
        : widget.qualityLabel;
    return SafeArea(
      top: false,
      child: Container(
        decoration: const BoxDecoration(
          color: AppTokens.immersiveSurface,
          borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const _SheetHandle(),
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 4, 8, 4),
              child: Row(
                children: <Widget>[
                  const Expanded(
                    child: Text(
                      'Setelan Pemutaran',
                      style: TextStyle(
                        fontSize: 15,
                        height: 1.2,
                        fontWeight: FontWeight.w600,
                        color: Colors.white,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Tutup',
                    onPressed: () => Navigator.of(context).maybePop(),
                    icon: Icon(
                      Icons.close_rounded,
                      size: 20,
                      color: Colors.white.withValues(alpha: 0.72),
                    ),
                    constraints: const BoxConstraints.tightFor(
                      width: 40,
                      height: 40,
                    ),
                  ),
                ],
              ),
            ),
            _SheetRow(
              icon: Icons.high_quality_rounded,
              label: 'Kualitas',
              value: quality,
              onTap: () => _dismissThen(widget.onQuality),
            ),
            _SheetRow(
              icon: Icons.subtitles_rounded,
              label: 'Setelan Danmaku',
              onTap: () => _dismissThen(widget.onDanmakuSettings),
            ),
            _SheetRow(
              icon: widget.downloadDone
                  ? Icons.download_done_rounded
                  : Icons.download_rounded,
              label: 'Unduh Episode Ini',
              value: widget.downloadLabel,
              onTap: widget.downloadDone || widget.onDownload == null
                  ? null
                  : () => _dismissThen(widget.onDownload!),
            ),
            if (widget.dramaTitle != null && widget.dramaTitle!.isNotEmpty)
              _SheetRow(
                icon: Icons.copy_rounded,
                label: widget.episodeNumber == null
                    ? 'Salin judul drama'
                    : 'Salin judul drama + episode',
                onTap: () => _dismissThen(
                  () => copyTitle(
                    widget.episodeNumber == null
                        ? widget.dramaTitle!
                        : '${widget.dramaTitle} - '
                            'Episode ${widget.episodeNumber}',
                  ),
                ),
              ),
            if (widget.episodeTitle != null && widget.episodeTitle!.isNotEmpty)
              _SheetRow(
                icon: Icons.copy_rounded,
                label: 'Salin judul episode',
                onTap: () => _dismissThen(
                  () => copyTitle(widget.episodeTitle!),
                ),
              ),
            _SheetRow(
              icon: Icons.play_circle_outline_rounded,
              label: 'Putar otomatis',
              trailing: _SheetSwitch(
                value: _autoPlay,
                onChanged: (bool value) {
                  setState(() => _autoPlay = value);
                  widget.onAutoPlayChanged(value);
                },
              ),
            ),
            // "Bilah Kontrol Potret": preferensi sama dengan halaman pengaturan, langsung berlaku saat pemutaran.
            if (widget.showPortraitControls)
              ValueListenableBuilder<PortraitControlsMode>(
                valueListenable: portraitControlsModeNotifier,
                builder: (BuildContext context, PortraitControlsMode mode, _) =>
                    _SheetRow(
                      icon: Icons.touch_app_rounded,
                      label: 'Bilah kontrol portrait',
                      value: mode.label,
                      onTap: () => _pickPortraitControls(context),
                    ),
              ),
            // "Mode Remote TV": saklar sama dengan halaman pengaturan, bisa ganti cepat saat pemutaran
            // (issue #88). iOS adalah layar sentuh tanpa remote, tidak ditampilkan.
            if (!kIsWeb && defaultTargetPlatform != TargetPlatform.iOS)
              ValueListenableBuilder<bool>(
                valueListenable: tvControlModeNotifier,
                builder: (BuildContext context, bool enabled, _) => _SheetRow(
                  icon: Icons.tv_rounded,
                  label: 'Mode Remote TV',
                  trailing: _SheetSwitch(
                    value: enabled,
                    onChanged: (bool value) =>
                        unawaited(saveTvControlMode(value)),
                  ),
                ),
              ),
            _VolumeRow(
              volume: _muted ? 0 : _volume,
              muted: _muted,
              onChanged: (double value) {
                setState(() {
                  _volume = value;
                  _muted = value <= 0.01;
                });
                widget.onVolumeChanged(value);
              },
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }
}

class _SheetHandle extends StatelessWidget {
  const _SheetHandle();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 2),
      child: Container(
        width: 34,
        height: 4,
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.18),
          borderRadius: BorderRadius.circular(2),
        ),
      ),
    );
  }
}

class _SheetRow extends StatelessWidget {
  const _SheetRow({
    required this.icon,
    required this.label,
    this.value,
    this.trailing,
    this.onTap,
  });

  final IconData icon;
  final String label;
  final String? value;
  final Widget? trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final Widget row = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
      child: Row(
        children: <Widget>[
          Icon(icon, size: 20, color: Colors.white.withValues(alpha: 0.78)),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              label,
              style: TextStyle(
                fontSize: 14,
                height: 1.2,
                color: Colors.white.withValues(alpha: 0.90),
              ),
            ),
          ),
          if (value != null)
            Text(
              value!,
              style: TextStyle(
                fontSize: 12.5,
                height: 1.2,
                color: Colors.white.withValues(alpha: 0.52),
              ),
            ),
          ?trailing,
          if (onTap != null)
            Icon(
              Icons.chevron_right_rounded,
              size: 20,
              color: Colors.white.withValues(alpha: 0.34),
            ),
        ],
      ),
    );
    if (onTap == null) {
      return row;
    }
    return InkWell(onTap: onTap, child: row);
  }
}

class _VolumeRow extends StatelessWidget {
  const _VolumeRow({
    required this.volume,
    required this.muted,
    required this.onChanged,
  });

  final double volume;
  final bool muted;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 4, 18, 8),
      child: Row(
        children: <Widget>[
          Icon(
            muted || volume <= 0.01
                ? Icons.volume_off_rounded
                : Icons.volume_up_rounded,
            size: 20,
            color: Colors.white.withValues(alpha: 0.78),
          ),
          const SizedBox(width: 12),
          Text(
            'Volume',
            style: TextStyle(
              fontSize: 14,
              height: 1.2,
              color: Colors.white.withValues(alpha: 0.90),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: SliderTheme(
              data: SliderThemeData(
                trackHeight: 3,
                overlayShape: SliderComponentShape.noOverlay,
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
                activeTrackColor: AppTokens.immersiveAccent,
                inactiveTrackColor: Colors.white.withValues(alpha: 0.24),
                thumbColor: Colors.white,
              ),
              child: Slider(
                value: volume.clamp(0.0, 1.0),
                onChanged: onChanged,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SheetSwitch extends StatelessWidget {
  const _SheetSwitch({required this.value, required this.onChanged});

  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      toggled: value,
      label: 'Putar otomatis',
      child: GestureDetector(
        onTap: () => onChanged(!value),
        behavior: HitTestBehavior.opaque,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          width: 38,
          height: 22,
          padding: const EdgeInsets.all(2),
          decoration: BoxDecoration(
            color: value
                ? AppTokens.immersiveAccent
                : Colors.white.withValues(alpha: 0.20),
            borderRadius: BorderRadius.circular(11),
          ),
          child: AnimatedAlign(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            alignment: value ? Alignment.centerRight : Alignment.centerLeft,
            child: Container(
              width: 18,
              height: 18,
              decoration: const BoxDecoration(
                color: Colors.white,
                shape: BoxShape.circle,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
