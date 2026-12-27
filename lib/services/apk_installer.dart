import 'dart:io';

import 'package:flutter/services.dart';

/// Bridging otorisasi "instal aplikasi tidak dikenal" Android.
///
/// Instalasi APK dibatasi dua lapis: Manifest mendeklarasikan `REQUEST_INSTALL_PACKAGES` (sudah dideklarasikan)
/// dan pengguna membuka "instal aplikasi tidak dikenal" untuk aplikasi ini. Yang terakhir tidak punya popup runtime, hanya bisa lompat ke halaman sistem
/// Setelan mengharuskan pengguna mengaktifkan manual, karena itu di sini hanya query status dan lompat halaman.
class ApkInstaller {
  const ApkInstaller._();

  static const MethodChannel _channel = MethodChannel('apexduanju/install');

  /// apakah sudah diizinkan untuk menginstal aplikasi tidak dikenal; selalu true untuk non-Android.
  static Future<bool> canInstall() async {
    if (!Platform.isAndroid) {
      return true;
    }
    try {
      return await _channel.invokeMethod<bool>('canRequestPackageInstalls') ??
          false;
    } on PlatformException {
      // Saat terjadi anomali saluran, tangani sebagai tidak diizinkan, lebih baik arahkan pengguna ke pengaturan daripada gagal diam-diam.
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  /// Beralih ke halaman otorisasi sistem; kembali true jika berhasil.
  static Future<bool> openSettings() async {
    if (!Platform.isAndroid) {
      return false;
    }
    try {
      return await _channel.invokeMethod<bool>('openInstallSettings') ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }
}
