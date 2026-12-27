import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Preferensi unduhan: direktori unduhan kustom.
///
/// String kosong berarti memakai posisi default tiap platform (lihat `download/download_paths.dart`).
/// Ganti direktori tidak memindahkan konten lama: halaman unduhan memindai dua root yang dikenal "default + kustom" dan menggabungkannya.
final ValueNotifier<String> customDownloadDirNotifier =
    ValueNotifier<String>('');

const String _kCustomDirKey = 'download.customDir.v1';

/// Saat start memulihkan preferensi unduhan (dipanggil sebelum runApp).
Future<void> loadDownloadPrefs() async {
  try {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    customDownloadDirNotifier.value =
        prefs.getString(_kCustomDirKey) ?? '';
  } catch (_) {
    // Jika preferensi tidak dapat dibaca, tidak masalah: gunakan nilai default.
  }
}

Future<void> saveCustomDownloadDir(String dir) async {
  customDownloadDirNotifier.value = dir;
  try {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kCustomDirKey, dir);
  } catch (_) {
    // Disk write failure doesn't affect current session state.
  }
}
