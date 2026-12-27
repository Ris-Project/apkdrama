import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb, visibleForTesting;
import 'package:flutter/services.dart';

/// Bakar DUA watermark ke video hasil unduhan (siap upload TikTok):
/// banner "Episode N © RiswanTSM" bergaya ber-glow biru neon di
/// BAWAH-TENGAH (pusat banner ±88,5% dari tepi atas, ikut nomor episode)
/// dan watermark TikTok "TikTok @RiswanTSM" putih di POJOK KANAN-BAWAH
/// (pusat blok ±94,3% tinggi — di bawah kolom tombol TikTok dan di atas
/// caption paling bawah). Pemangasan ke file (Android, Media3 Transformer
/// di sisi native — lihat android/.../WatermarkBurner.kt).
///
/// Posisi & format SAMA PERSIS dengan overlay pemutar: banner bergaya
/// (mahkota biru di atas teks, garis sayap biru di kiri-kanan, isi putih
/// + merek biru neon, garis glow biru di bawah) plus blok TikTok — sesuai
/// gambar referensi (permintaan pengguna: "Episode 1 © RiswanTSM" di bawah
/// gaya banner, TikTok @RiswanTSM kanan-bawah, rapih, sama di APK dan di
/// galeri).
///
/// Permintaan bakar saat masih ada render berjalan TIDAK ditolak di sisi
/// native — masuk antrean — sehingga watermark TIDAK PERNAH hilang sambil
/// ada render lain yang sedang diproses.
///
/// Jalur gagal tidak pernah melempar: bila platform bukan Android, plugin
/// belum terpasang, atau encoding bermasalah — semuanya mengembalikan
/// `false` dan pemanggil memakai file asli tanpa watermark. File asli
/// TIDAK PERNAH diubah; hasil selalu ditulis ke file output terpisah.
class WatermarkBurn {
  WatermarkBurn._();

  static const MethodChannel _channel = MethodChannel('apexduanju/wm');

  /// Brand watermark (bagian akhir baris, setelah simbol ©).
  static const String watermarkText = 'RiswanTSM';

  /// Simbol hak cipta di antara nomor episode dan merek.
  static const String watermarkSeparator = '©';

  /// Satu baris watermark untuk episode [episodeNumber]:
  /// `Episode <n> © RiswanTSM` (permintaan pengguna — ada simbol ©
  /// sebelum merek). Format sama dipakai overlay pemutar dan bakar unduhan
  /// supaya tampilan konsisten di APK dan di galeri.
  static String watermarkLine(int episodeNumber) =>
      'Episode $episodeNumber $watermarkSeparator $watermarkText';

  /// Pengujian: memaksa perilaku platform. Null = ikut [Platform.isAndroid]
  /// sungguhan; true/false menimpanya (host test bukan Android).
  @visibleForTesting
  static bool? androidPlatformOverride;

  /// Bakar watermark: [input] dirender ulang menjadi [output].
  ///
  /// [text] adalah SATU baris watermark (mis. `WatermarkBurn.watermarkLine`
  /// atau `watermarkLine(n)`) yang dirender native di TENGAH ATAS frame.
  /// Kosong → tidak ada watermark untuk dibakar: langsung `false`.
  ///
  /// Mengembalikan true bila [output] siap dipakai. [onProgress] memberi
  /// nilai 0.0–1.0 selama render berjalan (poll tiap 400 ms; boleh null).
  static Future<bool> burn(
    String input,
    String output, {
    String text = '',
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
