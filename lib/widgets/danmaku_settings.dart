import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/material.dart';

import '../app_state/danmaku_prefs.dart';
import '../theme/app_colors.dart';
import 'danmaku_settings_common.dart';
import 'danmaku_settings_panel.dart';

/// Membuka setelan danmaku: desktop panel mengambang, mobile overlay bawah.
///
/// Kedua sisi memakai [danmakuSettingsNotifier] yang sama, perubahan langsung memberi tahu halaman putar repaint;
/// Mobile hanya memberi beberapa tingkat preset, desktop memberi tingkat lebih halus beserta penjelasan posisi.
Future<void> showDanmakuSettings(BuildContext context) {
  if (Platform.isWindows || Platform.isMacOS || Platform.isLinux) {
    return showDialog<void>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.55),
      builder: (BuildContext context) => const DanmakuSettingsPanel(),
    );
  }
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: AppTokens.immersiveSurface,
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
    ),
    builder: (BuildContext context) => const DanmakuSettingsSheet(),
  );
}

/// Overlay bawah mobile: hanya menyisakan tingkat preset, memilih langsung efektif.
class DanmakuSettingsSheet extends StatelessWidget {
  const DanmakuSettingsSheet({super.key});

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: ValueListenableBuilder<DanmakuSettings>(
        valueListenable: danmakuSettingsNotifier,
        builder: (BuildContext context, DanmakuSettings settings, _) {
          return Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const _SheetTitle(title: 'Setelan Danmaku', subtitle: 'Berlaku seketika saat dipilih'),
                const DanmakuSectionLabel('Ukuran huruf'),
                _Segmented<double>(
                  choices: kMobileDanmakuSizes,
                  selected: settings.fontSize,
                  onSelected: (double value) =>
                      applyDanmakuSettings(settings.copyWith(fontSize: value)),
                ),
                const DanmakuSectionLabel('Kecepatan'),
                _Segmented<int>(
                  choices: kMobileDanmakuSpeeds,
                  selected: settings.travel.inMilliseconds,
                  onSelected: (int value) => applyDanmakuSettings(
                    settings.copyWith(travel: Duration(milliseconds: value)),
                  ),
                ),
                const DanmakuSectionLabel('Posisi tampil'),
                _Segmented<DanmakuArea>(
                  choices: kDanmakuAreas,
                  selected: settings.area,
                  onSelected: (DanmakuArea value) =>
                      applyDanmakuSettings(settings.copyWith(area: value)),
                ),
                const DanmakuSectionLabel('Bahasa Indonesia'),
                DanmakuLanguageSwitchRow(
                  title: 'Teks terjemahan (subtitle)',
                  subtitle: 'Tampilkan terjemahan Indonesia di bawah gambar',
                  valueListenable: indonesianSubtitleNotifier,
                  onChanged: (bool value) =>
                      unawaited(saveIndonesianSubtitle(value)),
                ),
                DanmakuLanguageSwitchRow(
                  title: 'Sulih suara Indonesia (TTS)',
                  subtitle: 'Suara TTS membacakan terjemahan; volume video diturunkan sementara',
                  valueListenable: indonesianTtsNotifier,
                  onChanged: (bool value) =>
                      unawaited(saveIndonesianTts(value)),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// Pemilihan segmen mobile: baris tombol selebar sama.
class _Segmented<T> extends StatelessWidget {
  const _Segmented({
    required this.choices,
    required this.selected,
    required this.onSelected,
  });

  final List<DanmakuChoice<T>> choices;
  final T selected;
  final ValueChanged<T> onSelected;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: <Widget>[
        for (int i = 0; i < choices.length; i++)
          Expanded(
            child: Padding(
              padding: EdgeInsets.only(left: i == 0 ? 0 : 8),
              child: DanmakuOptionChip(
                label: choices[i].label,
                selected: choices[i].value == selected,
                onTap: () => onSelected(choices[i].value),
                expand: true,
              ),
            ),
          ),
      ],
    );
  }
}

class _SheetTitle extends StatelessWidget {
  const _SheetTitle({required this.title, required this.subtitle});

  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        children: <Widget>[
          Text(
            title,
            style: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: Colors.white,
            ),
          ),
          const SizedBox(width: 8),
          Text(
            subtitle,
            style: TextStyle(
              fontSize: 11.5,
              color: Colors.white.withValues(alpha: 0.48),
            ),
          ),
          const Spacer(),
          const DanmakuCloseButton(),
        ],
      ),
    );
  }
}
