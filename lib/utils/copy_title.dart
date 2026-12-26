import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/gallery_export.dart' show galleryMessengerKey;
import '../services/translate/translate_service.dart';

/// Salin judul ke clipboard beserta umpan balik SnackBar.
///
/// Dipakai global supaya setiap judul mudah disalin sekali tap:
/// - kartu drama (tekan lama),
/// - halaman detail (ketuk judul),
/// - menu aksi pemutar (judul drama / judul episode),
/// - daftar episode (tekan lama sel episode).
///
/// Judul server masih berbahasa Tionghoa? Tidak — teks yang disalin SELALU
/// versi Bahasa Indonesia: sebelum masuk clipboard, teks dengan karakter
/// CJK diterjemahkan dulu lewat [TranslateService] (cache disk membuat
/// judul yang pernah tampil diterjemahkan instan, tanpa jaringan). Kalau
/// terjemahan gagal (offline), teks asli tetap disalin supaya pengguna
/// tidak kehilangan apa-apa.
///
/// Umpan balik lewat messenger global milik MaterialApp (galleryMessengerKey):
/// aman dipanggil dari mana saja, termasuk setelah bottom sheet ditutup
/// (BuildContext pemanggil sudah tidak terpasang).
Future<void> copyTitle(String title) async {
  final String clean = title.trim();
  if (clean.isEmpty) {
    return;
  }
  String copied = clean;
  try {
    // Hasil terjemahan dulu (teks CJK); teks Latin lolos apa adanya.
    copied = (await TranslateService.instance.translate(clean)).trim();
    if (copied.isEmpty) {
      copied = clean;
    }
  } catch (_) {
    // Terjemahan gagal: salin teks asli saja.
    copied = clean;
  }
  await Clipboard.setData(ClipboardData(text: copied));
  galleryMessengerKey.currentState
    ?..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text('Judul disalin: $copied')));
}
