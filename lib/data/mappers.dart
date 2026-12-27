import 'package:flutter/material.dart';
import 'package:openhongguo/openhongguo.dart';

import '../models/drama.dart';
import '../models/playback.dart';
import '../utils/zh_ui.dart';

/// Pemetaan model SDK → model domain App. Tipe SDK tidak boleh melewati layer ini.

/// Kanal beranda → nilai discover channel (lihat SDK internal/protocol/channel.go).
///
/// Kesimpulan teruji (B4): SDK discover tidak punya kanal "Serial TV" (koleksi lengkap kanal bookstore: Rekomendasi/Drama Animasi/Drama/
/// Cari drama/Film/Buku Audio/Novel/Komunitas/Komik/Daguanxin/Klasik/Pengetahuan), kanal ke-2 beranda memakai "Drama Animasi".
const Map<String, String> kDiscoverChannels = <String, String>{
  'Rekomendasi': '',
  'Drama Animasi': '漫剧',
  'Drama': '真人剧',
  'Film': '电影',
  // Alias kind dari data API (nilai data tetap China): dipakai
  // _recommendPool memetakan kind detail → channel discover.
  '短剧': '真人剧',
  '漫剧': '漫剧',
  '电影': '电影',
};

/// Menghasilkan satu set tiga warna gradasi sampul yang stabil untuk sebuah string (skema placeholder saat drama nyata tidak punya warna sampul bawaan).
List<Color> paletteFor(String seed) {
  int hash = 0x811c9dc5;
  for (final int code in seed.codeUnits) {
    hash ^= code;
    hash = (hash * 0x01000193) & 0x7fffffff;
  }
  final double hueBase = (hash % 360).toDouble();
  final double hueMid = (hueBase + 28) % 360;
  final double hueDeep = (hueBase + 312) % 360;
  return <Color>[
    HSLColor.fromAHSL(1, hueMid, 0.62, 0.58).toColor(),
    HSLColor.fromAHSL(1, hueBase, 0.66, 0.44).toColor(),
    HSLColor.fromAHSL(1, hueDeep, 0.58, 0.30).toColor(),
  ];
}

/// content_type SDK → nama tipe UI milik App.
///
/// Bila drama dari API detail hanya dipetakan default "drama pendek", drama animasi/film akan salah kelas,
/// area rekomendasi ikut bergeser salah.
String kindForContentType(int value) {
  switch (value) {
    case 1004:
      return '漫剧';
    case 5:
      return '电影';
    case 6:
      return '电视剧';
    default:
      return '短剧';
  }
}

/// SeriesSummary (entri hasil discovery/pencarian) → Drama.
Drama dramaFromSummary(
  SeriesSummary summary, {
  String kind = '短剧',
  String? coverUrl,
  int seasonCount = 0,
  bool isMultiSeason = false,
}) {
  final String category = summary.category.trim();
  return Drama(
    id: summary.id,
    title: summary.title,
    kind: kind,
    category: category.isEmpty ? kind : category,
    tags: <String>[category.isEmpty ? kind : category],
    episodes: summary.episodeCount,
    rating: 0,
    viewers: '',
    description: summary.description,
    coverColors: paletteFor(summary.id + summary.title),
    // API pencarian tidak menyertakan sampul, pemanggil dapat mengirimkan alamat yang telah ditambahkan.
    coverUrl: coverUrl ?? summary.coverUrl,
    episodeTitles: const <String>[],
    seasonCount: seasonCount,
    isMultiSeason: isMultiSeason,
  );
}

/// Format penghitung tingkat puluhan ribu: 12345 → "12 rb", 123456789 → "123 jt".
String formatCount(int value) {
  if (value >= 1000000) {
    final double jt = value / 1000000;
    return '${jt.toStringAsFixed(jt >= 100 ? 0 : 1)} jt';
  }
  if (value >= 10000) {
    final double rb = value / 1000;
    return '${rb.toStringAsFixed(rb >= 100 ? 0 : 1)} rb';
  }
  return '$value';
}

/// Series (detail lengkap getSeries) → Drama, melengkapi field yang tidak ada di versi ringkas.
Drama dramaFromSeries(Series series, {String kind = '短剧'}) {
  final Drama base = dramaFromSummary(
    SeriesSummary(
      id: series.id,
      title: series.title,
      description: series.description,
      coverUrl: series.coverUrl,
      episodeCount: series.episodeCount,
      author: series.author,
      category: series.category,
    ),
    kind: kind,
  );
  return Drama(
    id: base.id,
    title: base.title,
    kind: base.kind,
    category: base.category,
    tags: series.subtitles.isNotEmpty ? series.subtitles : base.tags,
    episodes: base.episodes,
    rating: 0, // SDK tidak menyediakan peringkat numerik; ketika rating=0 UI otomatis menyembunyikan peringkat
    viewers: series.followCount > 0 ? formatCount(series.followCount) : '',
    description: base.description,
    coverColors: base.coverColors,
    coverUrl: base.coverUrl,
    episodeTitles: const <String>[],
  );
}

/// publish_at upstream adalah string ISO (misal 2026-11-10T16:04:04), badge sampul hanya menampilkan
/// "MM-DD" yang terbaca (waktu spesifik tidak bermakna, dan lebar badge terbatas).
/// String kosong mengembalikan null, tidak bisa di-parse dikembalikan apa adanya.
String? publishBadge(String raw) {
  if (raw.isEmpty) {
    return null;
  }
  final DateTime? time = DateTime.tryParse(raw)?.toLocal();
  if (time == null) {
    return raw;
  }
  String two(int value) => value.toString().padLeft(2, '0');
  return '${two(time.month)}-${two(time.day)}';
}

/// Episode (pembagian episode SDK) → EpisodeInfo. Judul bawaan server (第N集) langsung
/// dikonversi lokal ke `Episode N` tanpa jaringan.
EpisodeInfo episodeInfoFrom(Episode episode) {
  final String fallback = 'Episode ${episode.number}';
  return EpisodeInfo(
    id: episode.id,
    seriesId: episode.seriesId,
    number: episode.number,
    title: episode.title.isEmpty
        ? fallback
        : episodeUi(episode.title),
    playable: episode.playable,
  );
}

/// PlaybackResult (resolve pemutar SDK) → PlaybackBundle.
PlaybackBundle bundleFrom(PlaybackResult result) {
  final Playback playback = result.playback;
  return PlaybackBundle(
    episodeId: playback.episodeId,
    streams: <StreamInfo>[
      for (final VideoStream s in playback.streams)
        StreamInfo(
          definition: s.definition,
          url: s.url,
          backupUrl: s.backupUrl,
          codec: s.codec,
          width: s.width,
          height: s.height,
          hls: s.hls,
          dash: s.dash,
          protected: s.protected,
          encryption: s.encryption,
        ),
    ],
    contentKeyHex: result.contentKey?.key ?? '',
    expiresAt: playback.expiresAt,
    durationSeconds: playback.durationSeconds,
  );
}
