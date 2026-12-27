import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Toggle "mode remote TV": setelah aktif, saat beroperasi dengan remote / tombol arah pada kontrol yang sedang fokus
/// Menggambar outline highlight ([FocusRingOverlay]), menyelesaikan "Menekan remote tapi fokus tidak terlihat".
///
/// Strategi nilai default (issue #88): desktop keyboard-mouse punya hover dan kursor, default mati; sisi Android pertama kali
/// Saat start mendeteksi lingkungan TV (Leanback / UiModeManager), default aktif hanya bila memang TV.
/// Setelah pengguna beralih manual, pilihan manual yang berlaku, deteksi tidak lagi menimpa.
final ValueNotifier<bool> tvControlModeNotifier = ValueNotifier<bool>(false);

/// Apakah pengguna sudah pernah punya pilihan tegas (pernah mengubah toggle manual): menentukan deteksi boleh auto-enable atau tidak.
bool _tvControlConfigured = false;

const String _kTvControlModeKey = 'tv.controlMode.v1';

/// Saat start memulihkan preferensi remote TV (dipanggil sebelum runApp).
Future<void> loadTvPrefs() async {
  try {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    final Object? stored = prefs.get(_kTvControlModeKey);
    if (stored is bool) {
      _tvControlConfigured = true;
      tvControlModeNotifier.value = stored;
    }
  } catch (_) {
    // Jika preferensi tidak dapat dibaca, tidak masalah: gunakan nilai default.
  }
}

/// Ganti mode remote TV: langsung efektif, dan mengingat pilihan pengguna.
Future<void> saveTvControlMode(bool enabled) async {
  tvControlModeNotifier.value = enabled;
  _tvControlConfigured = true;
  try {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kTvControlModeKey, enabled);
  } catch (_) {
    // Disk write failure doesn't affect current session state.
  }
}

/// Auto-enable pertama kali di lingkungan Android TV; deteksi desktop tidak lolos, tidak akan sampai sini.
///
/// Hanya efektif saat pengguna belum pernah memilih manual, menghindari tiap startup menimpa toggle yang dimatikan pengguna secara manual
/// dibuka lagi.
Future<void> autoEnableTvControlOnTv() async {
  if (_tvControlConfigured) {
    return;
  }
  await saveTvControlMode(true);
}
