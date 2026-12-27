import 'package:flutter/material.dart';

import 'drama.dart';

/// Satu halaman feed discovery (kanal beranda): entri + cursor halaman berikutnya.
///
/// [cursor] kosong berarti tidak ada halaman berikutnya; pemanggil mengembalikannya apa adanya ke repository untuk lanjut paging.
@immutable
class DramaPage {
  const DramaPage({
    required this.items,
    this.cursor = '',
    this.hasMore = false,
  });

  final List<Drama> items;
  final String cursor;
  final bool hasMore;
}

/// Data halaman papan: Tab konten/papan di atas + daftar entri.
///
/// Direktori server berlapis dua: di bawah konten (Semua / Drama / Aktor...) menggantung papan peringkat
/// (papan rekomendasi / papan tren...), di bawah konten berbeda bisa muncul papan bernama sama. Di sini tetap dipertahankan
/// [tabs], tapi tiap item membawa [contentLabel] / [contentSelected], UI dulu menurut konten
/// difilter baru menampilkan papan, menghindari Tab bernama sama duplikat di atas.
@immutable
class RankTab {
  const RankTab({
    required this.label,
    this.contentLabel = 'Semua',
    this.contentId = '',
    this.boardId = '',
    this.selected = false,
    this.contentSelected = false,
  });

  /// Nama papan peringkat, seperti 'Daftar Tren'.
  final String label;

  /// Nama tampilan konten, seperti 'Semua', 'drama', 'aktor'.
  final String contentLabel;
  final String contentId;
  final String boardId;

  /// Konten saat ini dan peringkat saat ini **harus** dipilih bersamaan untuk dianggap sebagai Tab saat ini;
  /// Tidak bisa menggunakan "konten terpilih atau daftar terpilih", jika tidak semua daftar dalam konten yang sama akan menyala.
  final bool selected;

  /// Apakah konten itu sendiri dipilih (digunakan untuk Tab utama).
  final bool contentSelected;
}

@immutable
class RankEntry {
  const RankEntry({
    required this.rank,
    this.drama,
    this.score = '',
    this.actor = '',
    this.actorId = '',
    this.avatarUrl = '',
    this.intro = '',
    this.details = const <String>[],
  });

  final int rank;

  /// Item episode; jika tidak ada drama pendek yang sesuai untuk baris aktor, biarkan sebagai null, jangan buat drama palsu.
  final Drama? drama;

  /// Tampilkan popularitas, seperti "25,5 jt trending"; baris aktor adalah popularitas, seperti "7,0 jt populer".
  final String score;
  final String actor;

  /// ID dan foto profil aktor di baris aktor; [actor] di baris aktor adalah nama aktor.
  /// (SDK memiliki ID akun userId terpisah, bukan sama dengan identifikasi aktor di sini.).
  final String actorId;
  final String avatarUrl;

  /// Baris karya representatif aktor ("Drama") dan baris catatan ("10 karya").
  final String intro;
  final List<String> details;

  /// apakah ini baris daftar aktor: memiliki ID aktor, atau tidak memiliki episode tetapi memiliki nama aktor.
  bool get isActor => actorId.isNotEmpty || (drama == null && actor.isNotEmpty);
}

@immutable
class RankPage {
  const RankPage({
    required this.tabs,
    required this.entries,
    this.contentId = '',
    this.boardId = '',
  });

  final List<RankTab> tabs;
  final List<RankEntry> entries;

  /// ID konten / papan peringkat yang sesuai dengan halaman ini (dibalik oleh server); default papan peringkat adalah string kosong.
  final String contentId;
  final String boardId;
}

/// Kandidat pencarian: kata saran atau entri pencarian populer.
@immutable
class SearchCandidate {
  const SearchCandidate({
    required this.text,
    this.seriesId = '',
    this.coverUrl = '',
    this.episodeCount = 0,
    this.score = '',
  });

  final String text;

  /// Entri pencarian populer membawa informasi episode; kata kunci saran murni adalah kosong.
  final String seriesId;
  final String coverUrl;
  final int episodeCount;
  final String score;
}

/// Beranda pencarian (belum mengetik): rekomendasi pencarian + daftar pencarian populer.
@immutable
class SearchHome {
  const SearchHome({required this.guesses, required this.hotBoard});

  final List<SearchCandidate> guesses;

  /// Daftar pencarian populer utama (HotSearch.boards yang pertama).
  final List<SearchCandidate> hotBoard;
}

/// Panel filter kategori: beberapa item filter (genre/status/urutan...), tiap item satu set nilai pilihan.
@immutable
class FilterGroupData {
  const FilterGroupData({
    required this.key,
    required this.name,
    required this.options,
  });

  final String key;
  final String name;
  final List<(String label, String value)> options;
}
