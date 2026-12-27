import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Genre yang diingat halaman kategori: `short_play` / `comic_series` / `ai_series`, string kosong berarti "Semua".
///
/// Hanya mengingat genre: ia menentukan scene seluruh panel filter (drama animasi punya gaya gambar, id tema juga berbeda),
/// Tiap start selalu kembali ke "Semua" membuat pengguna drama animasi berulang kali mengetik dua kali; tag tema, setting, urutan dll
/// Memilih ulang tiap sesi lebih sesuai harapan.
final ValueNotifier<String> categoryGenreNotifier = ValueNotifier<String>('');

const String _kGenreKey = 'category.genre.v1';

/// Saat start memulihkan genre halaman kategori (dipanggil sebelum runApp).
Future<void> loadCategoryPrefs() async {
  try {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    categoryGenreNotifier.value = prefs.getString(_kGenreKey) ?? '';
  } catch (_) {
    // Jika preferensi tidak dapat dibaca, tidak masalah: gunakan 'Semua'.
  }
}

/// Mengingat genre pilihan pengguna; string kosong berarti kembali ke "Semua".
Future<void> saveCategoryGenre(String genre) async {
  if (categoryGenreNotifier.value == genre) {
    return;
  }
  categoryGenreNotifier.value = genre;
  try {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kGenreKey, genre);
  } catch (_) {
    // Disk write failure doesn't affect current session state.
  }
}
