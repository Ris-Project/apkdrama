import 'package:flutter/foundation.dart';

/// Satu danmaku yang menunggu dirender.
///
/// Hanya menyimpan dua field yang dibutuhkan render: teks dan waktu kemunculannya dalam episode (milidetik).
/// Danmaku milik SDK masih punya field like, waktu kirim dll, halaman putar untuk saat ini belum memakainya.
@immutable
class DanmakuCue {
  const DanmakuCue({required this.text, required this.offsetMs});

  final String text;

  /// Waktu yang muncul dalam episode, dalam milidetik.
  final int offsetMs;

  Duration get offset => Duration(milliseconds: offsetMs);
}
