import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

const String _kSearchHistoryKey = 'search.history.v1';

/// Berapa banyak kata pencarian yang dipertahankan maksimal. Cukup menutup pencarian terkini, tidak sampai sekali bersih harus menggeser setengah hari.
const int kSearchHistoryLimit = 10;

/// Riwayat pencarian (terbaru di depan); daftar kosong berarti belum pernah mencari.
///
/// Hanya menyimpan kata asli, tidak menyimpan timestamp atau info episode — riwayat menjawab "kata apa yang pernah saya cari",
/// Bukan "drama apa yang sudah saya tonton", yang itu milik `watch_store`.
final ValueNotifier<List<String>> searchHistory = ValueNotifier<List<String>>(
  const <String>[],
);

/// Memulihkan saat start (dipanggil sebelum runApp); saat SharedPreferences tidak tersedia tetap daftar kosong.
Future<void> loadSearchHistory() async {
  try {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    searchHistory.value = List<String>.unmodifiable(
      prefs.getStringList(_kSearchHistoryKey) ?? const <String>[],
    );
  } catch (_) {
    // Di lingkungan pengujian tidak ada plugin, lanjutkan dengan nilai di memori saja.
  }
}

/// Merekam satu pencarian: naik ke atas, dedup (tidak sensitif huruf besar-kecil), dipotong ke batas atas.
///
/// Saat identik persis dengan kepala antrean tidak menulis ulang ke disk, menghindari mengetik kata yang sama berulang kali pun menulis disk.
Future<void> recordSearchKeyword(String keyword) async {
  final String text = keyword.trim();
  if (text.isEmpty) {
    return;
  }
  final List<String> current = searchHistory.value;
  if (current.isNotEmpty && current.first == text) {
    return;
  }
  final String folded = text.toLowerCase();
  final List<String> next = <String>[
    text,
    ...current.where((String item) => item.toLowerCase() != folded),
  ];
  if (next.length > kSearchHistoryLimit) {
    next.removeRange(kSearchHistoryLimit, next.length);
  }
  searchHistory.value = List<String>.unmodifiable(next);
  await _persist();
}

/// Menghapus satu entri (tekan lama item riwayat). Kata yang tidak ada langsung diabaikan.
Future<void> removeSearchKeyword(String keyword) async {
  final List<String> current = searchHistory.value;
  final String folded = keyword.trim().toLowerCase();
  final List<String> next = current
      .where((String item) => item.toLowerCase() != folded)
      .toList(growable: false);
  if (next.length == current.length) {
    return;
  }
  searchHistory.value = List<String>.unmodifiable(next);
  await _persist();
}

/// Menghapus seluruh riwayat.
Future<void> clearSearchHistory() async {
  if (searchHistory.value.isEmpty) {
    return;
  }
  searchHistory.value = const <String>[];
  await _persist();
}

/// Menyimpan daftar saat ini; saat gagal nilai memori tetap berlaku.
Future<void> _persist() async {
  try {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_kSearchHistoryKey, searchHistory.value);
  } catch (_) {
    // Disk write failure doesn't affect display in current session.
  }
}
