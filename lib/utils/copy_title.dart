import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/gallery_export.dart' show galleryMessengerKey;

/// Salin judul ke clipboard beserta umpan balik SnackBar.
///
/// Dipakai global supaya setiap judul mudah disalin sekali tap:
/// - kartu drama (tekan lama),
/// - halaman detail (ketuk judul),
/// - menu aksi pemutar (judul drama / judul episode),
/// - daftar episode (tekan lama sel episode).
///
/// Umpan balik lewat messenger global milik MaterialApp (galleryMessengerKey):
/// aman dipanggil dari mana saja, termasuk setelah bottom sheet ditutup
/// (BuildContext pemanggil sudah tidak terpasang).
Future<void> copyTitle(String title) async {
  final String clean = title.trim();
  if (clean.isEmpty) {
    return;
  }
  await Clipboard.setData(ClipboardData(text: clean));
  galleryMessengerKey.currentState
    ?..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text('Judul disalin: $clean')));
}
