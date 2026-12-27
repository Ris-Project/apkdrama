import 'package:flutter/material.dart';

import 'drama.dart';

/// Info multi-musim.
@immutable
class SeasonInfo {
  const SeasonInfo({
    required this.seriesId,
    required this.title,
    required this.index,
    required this.episodeCount,
  });

  final String seriesId;
  final String title;
  final int index;
  final int episodeCount;
}

/// Data agregat halaman detail: data lengkap getSeries + multi-musim + rekomendasi terkait.
///
/// API musim tunggal SDK (episodes/resolve) dan API agregat keduanya mengalamatkan menurut seriesId utama;
/// Saat drama multi-musim ganti musim memakai SeasonInfo.seriesId yang sesuai.
@immutable
class SeriesDetailData {
  const SeriesDetailData({
    required this.drama,
    this.seasons = const <SeasonInfo>[],
    this.recommend = const <Drama>[],
    this.recommendTitle = 'Rekomendasi Terkait',
    this.isMultiSeason = false,
    this.relatedAlbumId = '',
    this.payType = 0,
  });

  /// Episode yang telah dilengkapi (info aktual tentang musim yang sedang diikuti/deskripsi/genre, jika field rating tidak disediakan oleh SDK maka 0).
  final Drama drama;
  final List<SeasonInfo> seasons;
  final List<Drama> recommend;

  /// Judul area rekomendasi. Rekomendasi anonim adalah 'drama lainnya' yang umum, tidak boleh lagi disebut 'rekomendasi terkait';
  /// Ganti konten dengan 'drama animasi lainnya / film lainnya' saat mengganti berdasarkan tipe.
  final String recommendTitle;
  final bool isMultiSeason;

  /// ID koleksi multi-musim (untuk navigasi koleksi, belum diimplementasikan).
  final String relatedAlbumId;

  /// Tipe paywall: 0 gratis, 1 membership, 2 pembelian sekali (SDK PayType).
  /// Hanya digunakan untuk petunjuk UI, bukan untuk pengecekan akses——akses anonim seringkali memiliki beberapa episode pertama gratis.
  final int payType;

  SeasonInfo? get currentSeason => seasons.isEmpty
      ? null
      : seasons.where((SeasonInfo s) => s.index == 1).firstOrNull ??
          seasons.first;
}

extension _FirstOrNull<T> on Iterable<T> {
  T? get firstOrNull => isEmpty ? null : first;
}

/// Membuat Drama untuk pemutaran dan pembukuan menurut musim: id, judul, jumlah episode dari musim itu, sisanya mengikuti seluruh drama.
///
/// Progres pemutaran dan koleksi sama-sama berkunci seriesId, tiap musim secara alami jadi entri independen; halaman detail dan halaman putar
/// Saat ganti musim selalu memakai konversi ini, menghindari dua tempat menulis dua set.
Drama dramaForSeason(Drama drama, SeasonInfo? season) {
  if (season == null) {
    return drama;
  }
  return Drama(
    id: season.seriesId,
    title: season.title,
    kind: drama.kind,
    category: drama.category,
    tags: drama.tags,
    episodes: season.episodeCount,
    rating: drama.rating,
    viewers: drama.viewers,
    description: drama.description,
    coverColors: drama.coverColors,
    episodeTitles: drama.episodeTitles,
    coverUrl: drama.coverUrl,
    badge: drama.badge,
  );
}
