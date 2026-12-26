import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrint, kIsWeb, visibleForTesting;
import 'package:flutter/material.dart' show GlobalKey, ScaffoldMessengerState, SnackBar, Text;
import 'package:flutter/services.dart';

import '../download/download_paths.dart';
import 'download/download_store.dart';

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

  /// Ekspor satu episode terunduh (dengan penanda anti-duplikat):
  /// return true bila ekspor baru saja berhasil.
  static Future<bool> exportDownloadedEpisode({
    required String filePath,
    required String dramaTitle,
    required int episodeNumber,
  }) async {
    if (await isExported(filePath)) {
      return false;
    }
    final bool ok = await saveVideo(
      filePath: filePath,
      album: 'ApexDrama/${safeAlbumName(dramaTitle)}',
      displayName: displayNameFor(dramaTitle, episodeNumber),
    );
    if (ok) {
      await _writeMarker(filePath);
    }
    return ok;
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
