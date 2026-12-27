import 'package:shared_preferences/shared_preferences.dart';

/// Drama terakhir tempat berhenti di halaman "Nonton Drama" (feed geser layar penuh).
///
/// Stream ini langsung memakan halaman pertama kanal "Rekomendasi" beranda, kalau setiap kali mulai dari entri pertama, kesannya
/// "setiap masuk selalu kelompok yang sama, urutan yang sama". Setelah posisi diingat, berikutnya lanjut dari drama setelahnya
/// memutar ke bawah, baru terasa seperti satu feed rekomendasi yang kontinu.
const String _kLastSeriesKey = 'watchFeed.lastSeriesId.v1';

/// id drama terakhir tempat berhenti; string kosong berarti belum ada catatan.
String feedLastSeriesId = '';

/// Memulihkan saat start (dipanggil sebelum runApp); saat SharedPreferences tidak tersedia tetap string kosong.
Future<void> loadFeedPrefs() async {
  try {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    feedLastSeriesId = prefs.getString(_kLastSeriesKey) ?? '';
  } catch (_) {
    // Di lingkungan pengujian tidak ada plugin, lanjutkan dengan nilai di memori saja.
  }
}

/// Merekam posisi berhenti; menulis ke drama yang sama tidak menulis ulang disk.
Future<void> saveFeedLastSeriesId(String seriesId) async {
  if (seriesId.isEmpty || seriesId == feedLastSeriesId) {
    return;
  }
  feedLastSeriesId = seriesId;
  try {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kLastSeriesKey, seriesId);
  } catch (_) {
    // When disk write fails, in-memory value remains valid.
  }
}
