import 'package:flutter/foundation.dart';

import 'drama.dart';

/// Pengelompokan hasil pencarian: API resmi mencampur "kata kunci cocok langsung" dan "rekomendasi untukmu" dalam satu halaman.
///
/// Penilaian kecocokan hanya pencocokan mengandung judul — satu-satunya sinyal yang bisa didapat client secara stabil (versi resmi
/// field `search_high_light` SDK belum meneruskannya). Lebih baik menghitung kecocokan lebih banyak, daripada yang sebenarnya
/// drama hasil pencarian tersembunyi ke posisi rekomendasi.
@immutable
class SearchResultGroups {
  const SearchResultGroups({
    required this.matched,
    required this.suggested,
  });

  /// Hasil yang berisi kata kunci langsung di judul, mempertahankan urutan asli dari server.
  final List<Drama> matched;

  /// Tidak ada kata kunci yang cocok, konten serupa disarankan oleh server berdasarkan semantik.
  final List<Drama> suggested;

  bool get isEmpty => matched.isEmpty && suggested.isEmpty;

  bool get hasSuggested => suggested.isNotEmpty;
}

/// Memecah hasil menjadi kecocokan presisi dan rekomendasi menurut apakah judul mengandung [query].
///
/// Pencocokan mengabaikan huruf besar-kecil dan spasi, kompatibel dengan input berspasi seperti "chi mo ru Song".
SearchResultGroups groupSearchResults(Iterable<Drama> items, String query) {
  final List<Drama> matched = <Drama>[];
  final List<Drama> suggested = <Drama>[];
  for (final Drama drama in items) {
    if (titleMatchesQuery(drama.title, query)) {
      matched.add(drama);
    } else {
      suggested.add(drama);
    }
  }
  return SearchResultGroups(matched: matched, suggested: suggested);
}

/// Apakah judul langsung mengenai kata kunci; mengabaikan huruf besar-kecil dan spasi.
bool titleMatchesQuery(String title, String query) {
  final String needle = _normalize(query);
  return needle.isEmpty || _normalize(title).contains(needle);
}

String _normalize(String value) =>
    value.toLowerCase().replaceAll(RegExp(r'\s+'), '');
