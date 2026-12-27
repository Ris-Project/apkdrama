import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';

import '../app_state/danmaku_prefs.dart';
import '../theme/app_colors.dart';

/// Tingkat preset setelan danmaku dan widget kecil yang dipakai kedua sisi.
///
/// Mobile hanya mengambil sedikit tingkat dari itu, desktop memakai daftar ukuran font/kecepatan lebih halus.

/// Preset ukuran font / kecepatan / posisi mobile.
const List<DanmakuChoice<double>> kMobileDanmakuSizes = <DanmakuChoice<double>>[
  DanmakuChoice<double>('Kecil', 13),
  DanmakuChoice<double>('Tengah', kDefaultDanmakuFontSize),
  DanmakuChoice<double>('Besar', 19),
];
const List<DanmakuChoice<int>> kMobileDanmakuSpeeds = <DanmakuChoice<int>>[
  DanmakuChoice<int>('Lambat', 10000),
  DanmakuChoice<int>('Tengah', kDefaultDanmakuTravelMs),
  DanmakuChoice<int>('Cepat', 6000),
];

/// Desktop menyediakan tingkat ukuran font dan kecepatan lebih halus.
const List<double> kDesktopDanmakuSizes = <double>[11, 13, 15, 17, 19, 21, 24];
const List<DanmakuChoice<int>> kDesktopDanmakuSpeeds = <DanmakuChoice<int>>[
  DanmakuChoice<int>('Sangat Lambat', 12000),
  DanmakuChoice<int>('Lambat', 10000),
  DanmakuChoice<int>('Standar', kDefaultDanmakuTravelMs),
  DanmakuChoice<int>('Cepat', 6000),
  DanmakuChoice<int>('Sangat Cepat', 4500),
];

const List<DanmakuChoice<DanmakuArea>> kDanmakuAreas =
    <DanmakuChoice<DanmakuArea>>[
      DanmakuChoice<DanmakuArea>('Berjalan', DanmakuArea.scroll),
      DanmakuChoice<DanmakuArea>('Atas', DanmakuArea.top),
      DanmakuChoice<DanmakuArea>('Bawah', DanmakuArea.bottom),
    ];

/// Langsung efektif; penyimpanan ditangani internal prefs, gagal tidak memengaruhi pemutaran kali ini.
void applyDanmakuSettings(DanmakuSettings settings) {
  unawaited(saveDanmakuSettings(settings));
}

/// Tingkat lengkap dengan teks tampilan.
class DanmakuChoice<T> {
  const DanmakuChoice(this.label, this.value);

  final String label;
  final T value;
}

class DanmakuSectionLabel extends StatelessWidget {
  const DanmakuSectionLabel(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 12, bottom: 6),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: Colors.white.withValues(alpha: 0.62),
        ),
      ),
    );
  }
}

class DanmakuCloseButton extends StatelessWidget {
  const DanmakuCloseButton({super.key});

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: 'Tutup',
      onPressed: () => Navigator.of(context).pop(),
      icon: Icon(
        Icons.close_rounded,
        size: 20,
        color: Colors.white.withValues(alpha: 0.72),
      ),
      constraints: const BoxConstraints.tightFor(width: 40, height: 40),
    );
  }
}

/// Tombol item setelan: terpilih di-highlight, belum terpilih dasar semi-transparan.
class DanmakuOptionChip extends StatelessWidget {
  const DanmakuOptionChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.expand = false,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  /// Mengisi lebar penuh (untuk pemilihan segmen di perangkat seluler), jika tidak, gunakan lebar konten.
  final bool expand;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected
          ? AppTokens.immersiveAccent
          : Colors.white.withValues(alpha: 0.08),
      borderRadius: BorderRadius.circular(9),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Container(
          height: 34,
          padding: EdgeInsets.symmetric(horizontal: expand ? 0 : 13),
          // Tidak gunakan alignment: ia akan memenuhi seluruh lebar baris yang diberikan Wrap, menyebabkan setiap baris menempati satu baris sendiri.
          // widthFactor membuat tombol menyusut sesuai lebar teks, hanya desktop yang bisa diatur dalam grid horizontal.
          child: Center(
            widthFactor: 1,
            child: Text(
              label,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                color: selected
                    ? Colors.white
                    : Colors.white.withValues(alpha: 0.78),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Baris sakelar untuk fitur Bahasa Indonesia (subtitle / sulih suara TTS):
/// judul + penjelasan di kiri, Switch di kanan, warna mengikuti panel.
class DanmakuLanguageSwitchRow extends StatelessWidget {
  const DanmakuLanguageSwitchRow({
    super.key,
    required this.title,
    required this.subtitle,
    required this.valueListenable,
    required this.onChanged,
  });

  final String title;
  final String subtitle;
  final ValueListenable<bool> valueListenable;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: valueListenable,
      builder: (BuildContext context, bool value, _) {
        return Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Row(
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: TextStyle(
                        fontSize: 11.5,
                        color: Colors.white.withValues(alpha: 0.55),
                      ),
                    ),
                  ],
                ),
              ),
              Switch(
                value: value,
                activeThumbColor: AppTokens.immersiveAccent,
                onChanged: (bool next) => onChanged(next),
              ),
            ],
          ),
        );
      },
    );
  }
}
