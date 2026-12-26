import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrint, visibleForTesting;
import 'package:flutter/services.dart';

/// Ekspor file video hasil unduhan ke galeri sistem (Android 10+ via
/// MediaStore): muncul di app Galeri / File Manager di folder
/// `Movies/ApexDrama/<judul drama>`.
///
/// Catatan desain:
/// - File asli TETAP di folder unduhan milik app (butuh untuk menonton
///   offline dari halaman Unduhan, karena playback membaca file langsung).
/// - Android < 10 tidak mendukung tanpa izin penyimpanan lama: native
///   mengembalikan false dan exporter berhenti mencoba untuk sesi ini.
/// - Gagal sesaat (storage penuh, uri hilang) tidak memengaruhi status
///   unduhan; percobaan episode berikutnya tetap berjalan.
class GalleryExporter {
  GalleryExporter._();

  static const MethodChannel _channel = MethodChannel('apexduanju/gallery');

  /// Nonaktif setelah platform jelas tidak mendukung (Android < 10 /
  /// channel tidak terdaftar) agar tidak mengulang percobaan sia-sia.
  static bool _disabled = false;

  /// Pengujian: paksa aktif/nonaktif.
  @visibleForTesting
  static set disabledForTesting(bool value) => _disabled = value;

  /// Karakter yang tidak boleh ada di nama file MediaStore.
  static final RegExp _unsafeChars = RegExp(r'[\\/:*?"<>|\x00-\x1F]');

  /// Nama file galeri: `ApexDrama - <judul> - EP<n>.mp4`.
  static String displayNameFor(String dramaTitle, int episodeNumber) {
    final String safe = dramaTitle.replaceAll(_unsafeChars, '_').trim();
    // Judul yang hanya berisi karakter tidak aman (mis. "///" → "___")
    // dianggap kosong: pakai fallback generik.
    final bool meaningful = safe.replaceAll('_', '').trim().isNotEmpty;
    final String clean = meaningful ? safe : 'Drama';
    return 'ApexDrama - $clean - EP$episodeNumber.mp4';
  }

  /// Salin [filePath] ke galeri. Selesai tanpa melempar; sukses/gagal tidak
  /// mengubah status unduhan di UI.
  static Future<void> saveVideo({
    required String filePath,
    required String album,
    required String displayName,
  }) async {
    if (_disabled || !Platform.isAndroid) {
      return;
    }
    try {
      if (!await File(filePath).exists()) {
        return;
      }
    } catch (_) {
      return;
    }
    try {
      final bool ok = await _channel
              .invokeMethod<bool>('saveVideo', <String, String>{
            'path': filePath,
            'album': album,
            'displayName': displayName,
          }) ??
          false;
      if (ok != true) {
        // Native hanya mengembalikan false untuk platform tak didukung.
        _disabled = true;
      }
    } on MissingPluginException {
      _disabled = true;
    } on PlatformException catch (error) {
      // Gagal sesaat (storage penuh dsb.): episode berikutnya mencoba lagi.
      debugPrint('GalleryExporter gagal: ${error.code} ${error.message}');
    } catch (error) {
      debugPrint('GalleryExporter gagal: $error');
    }
  }
}
