import 'package:flutter/material.dart';

import '../utils/zh_ui.dart';

@immutable
class Drama {
  const Drama({
    required this.id,
    required this.title,
    required this.kind,
    required this.category,
    required this.tags,
    required this.episodes,
    required this.rating,
    required this.viewers,
    required this.description,
    required this.coverColors,
    required this.episodeTitles,
    this.coverUrl = '',
    this.badge,
    this.seasonCount = 0,
    this.isMultiSeason = false,
  });

  final String id;
  final String title;

  /// Drama pendek / Serial TV / Film
  final String kind;
  final String category;
  final List<String> tags;
  final int episodes;
  final double rating;

  /// Human readable viewer count, e.g. "1,0 jt".
  final String viewers;
  final String description;

  /// Used by the cover placeholder instead of a network image.
  final List<Color> coverColors;

  /// URL gambar cover yang sebenarnya (disediakan oleh SDK, dengan tanda tangan CDN akan kedaluwarsa);
  /// mock data adalah string kosong, saat ini hanya menampilkan placeholder gradien.
  final String coverUrl;
  final List<String> episodeTitles;
  final String? badge;

  /// Total musim untuk koleksi ini; 0/1 berarti musim tunggal, tidak menampilkan ikon musim di kartu.
  final int seasonCount;

  /// Koleksi musim bertanda dari batch detail; dapat juga digunakan jika jumlah musim tidak terdeteksi dalam hasil pencarian
  /// Tampilkan badge judul drama dan nomor musim (tidak perlu permintaan seasons() tambahan).
  final bool isMultiSeason;

  String get ratingLabel => rating.toStringAsFixed(1);

  /// Jumlah episode tidak ada (0) tidak menampilkan 'N episode', hindari 'Kategori · 0 episode'.
  String get metaLabel => episodes > 0 ? '${zhUi(category)} · $episodes episode' : zhUi(category);

  String get viewersLabel => '$viewers pengikut';

  String episodeTitle(int number) {
    if (episodeTitles.isEmpty) {
      return title;
    }
    final int index = (number - 1) % episodeTitles.length;
    return episodeTitles[index];
  }
}
