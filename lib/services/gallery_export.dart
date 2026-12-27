import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrint, kIsWeb, visibleForTesting;
import 'package:flutter/material.dart' show GlobalKey, ScaffoldMessengerState, SnackBar, Text;
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../download/download_paths.dart';
import 'download/download_store.dart';
import 'download/watermark_burn.dart';

/// Kunci messenger global: memungkinkan pemberitahuan "tersimpan di galeri"
/// dari lapisan layanan (tanpa BuildContext). Dipasang di ApexApp.
final GlobalKey<ScaffoldMessengerState> galleryMessengerKey =
    GlobalKey<ScaffoldMessengerState>();

/// Ekspor file video hasil unduhan ke galeri sistem: muncul di app Galeri /
/// File Manager di folder `Movies/ApexDrama/<judul drama>`.
///
/// - Android 10+ lewat MediaStore (koleksi Movies) tanpa izin tambahan:
///   item media dimiliki aplikasi penulisnya.
/// - Android 9 ke bawah menulis langsung ke folder Movies publik lalu
///   memicu MediaScanner; butuh izin WRITE_EXTERNAL_STORAGE yang diminta
///   sekali lewat channel native.
///
/// Catatan desain:
/// - File asli TETAP di folder unduhan milik app (butuh untuk menonton
///   offline dari halaman Unduhan, karena playback membaca file langsung).
/// - SEBELUM disalin ke galeri, episode unduhan baru dirender ulang sekali
///   dengan watermark dibakar ke gambar ([WatermarkBurn], Media3
///   Transformer): banner "Episode `<n>` © RiswanTSM" bergaya (mahkota,
///   sayap, glow biru neon) di bawah-tengah gambar video + watermark TikTok
///   "@RiswanTSM" di kanan-bawah — posisi & format
///   sama dengan overlay pemutar. Overlay pemutar tidak ikut tersimpan di
///   file, jadi tanpa langkah ini video di galeri tidak berwatermark. Gagal
///   membakar (codec tidak didukung, storage penuh) TIDAK menggagalkan
///   ekspor — file asli
///   tetap dikirim ke galeri.
/// - Gagal sesaat (storage penuh, uri hilang) tidak memengaruhi status
///   unduhan; percobaan episode berikutnya tetap berjalan.
/// - Penanda `<episodeId>.mp4.gallery` di samping file dipakai agar
///   [GalleryExporter.syncDownloadsToGallery] tidak menggandakan ekspor.
class GalleryExporter {
  GalleryExporter._();

  static const MethodChannel _channel = MethodChannel('apexduanju/gallery');

  /// Nonaktif setelah platform jelas tidak mendukung (channel tidak
  /// terdaftar) agar tidak mengulang percobaan sia-sia. Android < 10 TIDAK
  /// lagi menonaktifkan: jalur legacy menunggu izin pengguna.
  static bool _disabled = false;

  /// Sinkronisasi galeri sedang berjalan (migrasi episode lama).
  static bool _syncRunning = false;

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

  /// Nama sub-album galeri: judul drama dibersihkan dari pemisah jalur.
  static String safeAlbumName(String title) =>
      title.replaceAll(RegExp(r'[\\/]'), '_').trim();

  /// Path file penanda ekspor untuk episode terunduh.
  @visibleForTesting
  static String markerPathFor(String episodeFilePath) =>
      '$episodeFilePath.gallery';

  /// True bila file episode ini sudah pernah diekspor sukses.
  static Future<bool> isExported(String episodeFilePath) async {
    try {
      return await File(markerPathFor(episodeFilePath)).exists();
    } catch (_) {
      return false;
    }
  }

  /// Tandai episode sebagai sudah diekspor (dipanggil setelah sukses).
  static Future<void> _writeMarker(String episodeFilePath) async {
    try {
      await File(markerPathFor(episodeFilePath)).writeAsString(
        DateTime.now().millisecondsSinceEpoch.toString(),
      );
    } catch (_) {
      // Gagal tulis penanda: episode bisa diekspor ulang nanti (duplikat
      // di galeri diberi nama unik oleh MediaStore / penamaan legacy).
    }
  }

  /// Tampilkan pemberitahuan "tersimpan ke galeri" di atas halaman aktif.
  /// Aman dipanggil dari mana saja; tanpa Scaffold terpasang → diabaikan.
  static void notifyGallerySaved(String message) {
    galleryMessengerKey.currentState?.showSnackBar(
      SnackBar(content: Text(message), duration: const Duration(seconds: 3)),
    );
  }

  /// Salin [filePath] ke galeri. Selesai tanpa melempar; mengembalikan true
  /// bila file benar-benar tersalin ke galeri sistem.
  static Future<bool> saveVideo({
    required String filePath,
    required String album,
    required String displayName,
  }) async {
    if (_disabled || kIsWeb || !Platform.isAndroid) {
      return false;
    }
    try {
      if (!await File(filePath).exists()) {
        return false;
      }
    } catch (_) {
      return false;
    }
    try {
      // Android 9- menangani izin + penyalinan dalam satu panggilan native:
      // bila izin belum ada, dialog diminta dan salinan lanjut otomatis
      // setelah user mengizinkan (balikan method call diselesaikan native).
      final bool ok = await _channel
              .invokeMethod<bool>('saveVideo', <String, String>{
            'path': filePath,
            'album': album,
            'displayName': displayName,
          }) ??
          false;
      return ok;
    } on MissingPluginException {
      _disabled = true;
      return false;
    } on PlatformException catch (error) {
      // Gagal sesaat (storage penuh dsb.): episode berikutnya mencoba lagi.
      debugPrint('GalleryExporter gagal: ${error.code} ${error.message}');
      return false;
    } catch (error) {
      debugPrint('GalleryExporter gagal: $error');
      return false;
    }
  }

  /// File yang sedang diproses ekspor (bakar watermark + simpan galeri).
  ///
  /// Penjaga race antara DUA jalur ekspor: unduhan baru (bakar watermark,
  /// berlangsung detik–menit di antrean native) dan sinkronisasi migrasi di
  /// halaman Unduhan. Dulu: selama bakar masih berjalan file belum
  /// ditandai, lalu sinkronisasi memindai file itu dan langsung mengekspor
  /// file ASLI TANPA watermark + menulis penanda — hasilnya video galeri
  /// tanpa "Episode N © RiswanTSM" (keluhan pengguna). Kini file yang sedang
  /// diproses tidak akan diambil alih jalur lain.
  static final Set<String> _inFlight = <String>{};

  /// Ekspor satu episode terunduh (dengan penanda anti-duplikat):
  /// return true bila ekspor baru saja berhasil.
  ///
  /// [burnWatermark] true (default) untuk episode unduhan baru: file dirender
  /// ulang sekali dengan watermark dibakar ke gambar sebelum masuk galeri —
  /// banner "Episode `<n>` © RiswanTSM" bergaya di bawah-tengah gambar video
  /// plus watermark TikTok di kanan-bawah (posisi sama dengan overlay
  /// pemutar, ikut [episodeNumber]). false hanya bila pemanggil sengaja mau file asli.
  ///
  /// Bila [filePath] sedang diproses jalur lain (lihat [_inFlight]),
  /// langsung false — ekspor ganda/duplikat tidak pernah terjadi.
  static Future<bool> exportDownloadedEpisode({
    required String filePath,
    required String dramaTitle,
    required int episodeNumber,
    bool burnWatermark = true,
  }) async {
    if (_inFlight.contains(filePath)) {
      // Jalur lain (unduhan baru / sinkronisasi) sedang memproses file ini:
      // biarkan jalur itu yang mengekspor, jangan gandakan.
      return false;
    }
    _inFlight.add(filePath);
    try {
      return await _exportDownloadedEpisodeLocked(
        filePath: filePath,
        dramaTitle: dramaTitle,
        episodeNumber: episodeNumber,
        burnWatermark: burnWatermark,
      );
    } finally {
      _inFlight.remove(filePath);
    }
  }

  /// Isi [exportDownloadedEpisode] — dipanggil dengan penjaga [_inFlight]
  /// sudah terpasang untuk [filePath].
  static Future<bool> _exportDownloadedEpisodeLocked({
    required String filePath,
    required String dramaTitle,
    required int episodeNumber,
    required bool burnWatermark,
  }) async {
    if (await isExported(filePath)) {
      return false;
    }
    // Bakar watermark ke file sementara: banner "Episode N
    // © RiswanTSM" di bawah-tengah + watermark TikTok di kanan-bawah; bila
    // gagal (platform lain, codec,
    // storage) galeri tetap menerima file asli — ekspor tidak pernah gagal
    // hanya karena watermark.
    String pathToExport = filePath;
    File? burnedTemp;
    if (burnWatermark) {
      try {
        final File temp = await burnedTempFileFor(episodeNumber);
        final bool burned = await WatermarkBurn.burn(
          filePath,
          temp.path,
          text: WatermarkBurn.watermarkLine(episodeNumber),
        );
        if (burned && await temp.exists() && await temp.length() > 0) {
          burnedTemp = temp;
          pathToExport = temp.path;
        }
      } catch (_) {
        // Apa pun gagal di sini: lanjut pakai file asli.
        pathToExport = filePath;
      }
    }
    final bool ok = await saveVideo(
      filePath: pathToExport,
      album: 'ApexDrama/${safeAlbumName(dramaTitle)}',
      displayName: displayNameFor(dramaTitle, episodeNumber),
    );
    if (burnedTemp != null) {
      try {
        await burnedTemp.delete();
      } catch (_) {
        // Sisa file sementara dibersihkan Android sendiri (cache dir).
      }
    }
    if (ok) {
      await _writeMarker(filePath);
    }
    return ok;
  }

  /// Penghitung unik untuk nama file sementara hasil bakar watermark.
  static int _burnTempSeq = 0;

  /// File sementara hasil bakar watermark, di cache dir (bukan folder
  /// unduhan) supaya tidak pernah ikut terpindai sebagai episode.
  @visibleForTesting
  static Future<File> burnedTempFileFor(int episodeNumber) async {
    final Directory base = await getTemporaryDirectory();
    final int seq = _burnTempSeq++;
    return File(
      '${base.path}${Platform.pathSeparator}'
      'wm_export_${DateTime.now().millisecondsSinceEpoch}_${seq}_ep$episodeNumber.mp4',
    );
  }

  /// Migrasi: ekspor SEMUA episode terunduh yang belum tertandai ke galeri.
  /// Dipanggil sekali per sesi dari halaman Unduhan — menutup episode yang
  /// diunduh sebelum fitur galeri ada, tanpa perlu unduh ulang.
  /// Mengembalikan jumlah episode yang berhasil diekspor sekarang.
  static Future<int> syncDownloadsToGallery() async {
    if (_syncRunning || kIsWeb || !Platform.isAndroid || _disabled) {
      return 0;
    }
    _syncRunning = true;
    int exported = 0;
    try {
      final List<String> roots = await DownloadPaths.knownRoots();
      for (final String root in roots) {
        final DownloadSnapshot snapshot =
            await DownloadStore(<String>[root]).scan();
        for (final DownloadedDrama drama in snapshot.dramas) {
          for (final DownloadedEpisode episode in drama.episodes.values) {
            final String filePath = DownloadStore.episodePath(
              root,
              drama.id,
              episode.episodeId,
            );
            try {
              // Jalur migrasi pun MEMBAKAR watermark: semua video di galeri
              // wajib membawa "Episode N © RiswanTSM" (keluhan pengguna saat
              // ada video galeri tanpa watermark). Berat (render ulang per
              // episode) tapi hanya sekali per episode — setelah ditandai
              // tidak diulang; antrean bakar native memproses bergantian.
              final bool done = await exportDownloadedEpisode(
                filePath: filePath,
                dramaTitle: drama.title,
                episodeNumber: episode.number,
              );
              if (done) {
                exported++;
              }
            } catch (_) {
              // Satu episode gagal tidak menghentikan sisanya.
            }
          }
        }
      }
    } catch (_) {
      // Gagal menyeluruh (mis. root tidak bisa dibaca): biarkan dicoba lagi
      // sesi berikutnya.
      exported = 0;
    } finally {
      _syncRunning = false;
    }
    return exported;
  }
}
