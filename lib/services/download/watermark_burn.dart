import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb, visibleForTesting;
import 'package:flutter/services.dart';

/// Bakar watermark SEJAJAR satu baris "Wartamax Episode N • RiswanTSM"
/// (tengah-atas, ikut nomor episode) ke dalam file video (Android, Media3
/// Transformer di sisi native — lihat android/.../WatermarkBurner.kt).
///
/// Overlay watermark pemutar hanya lapisan tampilan: TIDAK ikut tersimpan
/// di file. Supaya video unduhan (yang diekspor ke galeri) juga membawa
/// SEMUA watermark, file dirender ulang sekali dengan satu baris teks
/// gabungan di tengah-atas (dulu dua teks terpisah di dua sudut, sekarang
/// dirapikan berdampingan sesuai permintaan pengguna).
///
/// Permintaan bakar saat masih ada render berjalan TIDAK lagi ditolak di
/// sisi native — masuk antrean — sehingga "Wartamax Episode N" TIDAK PERNAH
/// hilang sambil ada Wartamax lain yang sedang diproses.
///
/// Jalur gagal tidak pernah melempar: bila platform bukan Android, plugin
/// belum terpasang, atau encoding bermasalah — semuanya mengembalikan
/// `false` dan pemanggil memakai file asli tanpa watermark. File asli
/// TIDAK PERNAH diubah; hasil selalu ditulis ke file output terpisah.
class WatermarkBurn {
  WatermarkBurn._();

  static const MethodChannel _channel = MethodChannel('apexduanju/wm');

  /// Teks watermark brand yang dibakar ke video unduhan (bagian akhir
  /// baris gabungan, sejajar dengan Wartamax Episode N).
  static const String watermarkText = 'RiswanTSM';

  /// Brand watermark yang selalu ikut di tengah-atas, berpasangan
  /// dengan nomor episode (permintaan pengguna: "Wartamax Episode 1").
  static const String wartamaxBrand = 'Wartamax';

  /// Teks watermark tengah-atas untuk episode [episodeNumber]:
  /// `Wartamax Episode <n>` — format sama dipakai overlay pemutar dan
  /// bakar unduhan supaya tampilan konsisten.
  static String episodeText(int episodeNumber) =>
      '$wartamaxBrand Episode $episodeNumber';

  /// Satu baris watermark gabungan SEJAJAR (permintaan pengguna: rapihkan
  /// sejajar): `Wartamax Episode <n> • RiswanTSM`. Dipakai overlay pemutar;
  /// sisi native menggabungkan `episodeText(n) + watermarkText` menjadi
  /// baris yang sama persis saat membakar unduhan.
  static String combinedLine(int episodeNumber) =>
      '${episodeText(episodeNumber)} • $watermarkText';

  /// Pengujian: memaksa perilaku platform. Null = ikut [Platform.isAndroid]
  /// sungguhan; true/false menimpanya (host test bukan Android).
  @visibleForTesting
  static bool? androidPlatformOverride;

  /// Bakar watermark: [input] dirender ulang menjadi [output].
  ///
  /// Bila [topText] tidak kosong, native menggabungkan [topText] dan [text]
  /// menjadi SATU baris sejajar di tengah-atas (`topText • text`) — dipakai
  /// untuk `Wartamax Episode N • RiswanTSM` mengikuti episode yang diunduh.
  /// [topText] kosong → hanya [text] yang dirender (perilaku lama).
  ///
  /// Mengembalikan true bila [output] siap dipakai. [onProgress] memberi
  /// nilai 0.0–1.0 selama render berjalan (poll tiap 400 ms; boleh null).
  static Future<bool> burn(
    String input,
    String output, {
    String text = watermarkText,
    String topText = '',
    void Function(double progress)? onProgress,
  }) async {
    final bool android = androidPlatformOverride ?? (!kIsWeb && Platform.isAndroid);
    if (!android) {
      return false;
    }
    Timer? poller;
    try {
      if (onProgress != null) {
        poller = Timer.periodic(const Duration(milliseconds: 400), (_) {
          _reportProgress(output, onProgress);
        });
      }
      final bool ok =
          await _channel.invokeMethod<bool>('wmBurn', <String, String>{
            'jobId': output,
            'input': input,
            'output': output,
            'text': text,
            'topText': topText,
          }) ??
          false;
      if (ok && onProgress != null) {
        onProgress(1.0);
      }
      return ok;
    } on MissingPluginException {
      // Platform desktop / web / build tanpa channel: lanjut tanpa bakar.
      return false;
    } on PlatformException {
      // Argumen salah / encoder gagal: pemanggil memakai file asli.
      return false;
    } catch (_) {
      return false;
    } finally {
      poller?.cancel();
    }
  }

  /// Batalkan proses bakar untuk file output [output] (bila sedang jalan).
  static Future<void> cancel(String output) async {
    try {
      await _channel.invokeMethod<void>('wmCancel', <String, String>{
        'jobId': output,
      });
    } catch (_) {
      // Sudah selesai / channel hilang: tidak apa-apa.
    }
  }

  static Future<void> _reportProgress(
    String jobId,
    void Function(double) onProgress,
  ) async {
    try {
      final double? progress = await _channel.invokeMethod<double>(
        'wmProgress',
        <String, String>{'jobId': jobId},
      );
      if (progress != null && progress >= 0 && progress <= 1) {
        onProgress(progress);
      }
    } catch (_) {
      // Poll hanya pelengkap; kegagalan diabaikan.
    }
  }
}
