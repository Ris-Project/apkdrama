import 'dart:io';

import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb, TargetPlatform, visibleForTesting;
import 'package:path_provider/path_provider.dart';

import '../app_state/download_prefs.dart';

/// Resolusi root unduhan: direktori kustom diprioritaskan, fallback ke lokasi default tiap platform.
///
/// Struktur direktori:
/// ```
/// <root>/ApexDrama/downloads/<dramaId>/meta.json
/// <root>/ApexDrama/downloads/<dramaId>/<episodeId>.mp4
/// ```
/// Android memakai direktori eksternal privat aplikasi (bebas izin); desktop ditaruh di direktori "Video", terlihat pengguna dan mudah dihapus.
class DownloadPaths {
  DownloadPaths._();

  /// Sisipan pengujian: jika tidak kosom, lewati sistem file nyata.
  @visibleForTesting
  static String? Function()? platformRootForTesting;

  /// resolveRoot successfully parsed default root directory cache: lets the playback page's 'is downloaded'
  /// Deteksi apakah dapat menggunakan path sinkronisasi murni (tidak dapat melakukan IO file asinkron di fake async widget test).
  static String? _cachedDefaultRoot;

  /// Root directory yang tersinkronisasi (default directory sudah di-cache + custom directory). Default belum di-cache
  /// daftar yang dikembalikan saat direktori diakses tidak berisi direktori default -- pada saat ini tidak mungkin ada konten yang sudah diunduh.
  static List<String> knownRootsSync() {
    final List<String> roots = <String>[];
    final String? def = _cachedDefaultRoot;
    if (def != null) {
      roots.add(def);
    }
    final String? custom = _customRootSync();
    if (custom != null && !roots.contains(custom)) {
      roots.add(custom);
    }
    return roots;
  }

  /// Direktori kustom digabungkan ke `<custom>/ApexDrama/downloads`: yang dipilih pengguna mungkin adalah
  /// Direktori induk seperti "Video" akan langsung dianggap sebagai direktori akar, yang dapat menampilkan bahkan menghapus folder yang tidak relevan sebagai episode.
  static String? _customRootSync() {
    final String custom = customDownloadDirNotifier.value;
    if (custom.isEmpty) {
      return null;
    }
    return _join(<String>[custom, 'ApexDrama', 'downloads']);
  }

  /// Direktori unduhan akhir yang berlaku (sudah dibuat; fallback juga memastikan ada).
  static Future<String> resolveRoot() async {
    final String? custom = _customRootSync();
    if (custom != null) {
      final Directory dir = Directory(custom);
      try {
        await dir.create(recursive: true);
        return dir.path;
      } catch (_) {
        // Saat direktori kustom tidak bisa ditulis, fallback ke lokasi default.
      }
    }
    return _defaultRoot();
  }

  /// Semua direktori akar yang diketahui untuk pemindaian halaman unduhan: default + kustom (hanya dikembalikan jika ada).
  static Future<List<String>> knownRoots() async {
    final List<String> roots = <String>[];
    try {
      final String def = await _defaultRoot();
      if (await Directory(def).exists()) {
        roots.add(def);
      }
    } catch (_) {}
    final String? custom = _customRootSync();
    if (custom != null && await Directory(custom).exists()) {
      if (!roots.contains(custom)) {
        roots.add(custom);
      }
    }
    return roots;
  }

  static Future<String> _defaultRoot() async {
    if (kIsWeb) {
      throw UnsupportedError('Web tidak mendukung unduhan lokal');
    }
    if (defaultTargetPlatform == TargetPlatform.android) {
      // Direktori eksternal privat aplikasi: tanpa izin penyimpanan, dibersihkan saat di-uninstall.
      final Directory? ext = await getExternalStorageDirectory();
      final Directory base =
          ext ?? await getApplicationDocumentsDirectory();
      final String root = _join(<String>[base.path, 'ApexDrama', 'downloads']);
      _cachedDefaultRoot = root;
      return root;
    }
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      final Directory docs = await getApplicationDocumentsDirectory();
      final String root = _join(<String>[docs.path, 'ApexDrama', 'downloads']);
      _cachedDefaultRoot = root;
      return root;
    }
    // Desktop: direktori video (Windows: %USERPROFILE%\Videos; macOS: ~/Movies).
    final String? videos = _videosRoot();
    final String root = videos != null
        ? _join(<String>[videos, 'ApexDrama', 'downloads'])
        : _join(<String>[
            (await getApplicationDocumentsDirectory()).path,
            'ApexDrama',
            'downloads',
          ]);
    _cachedDefaultRoot = root;
    return root;
  }

  static String? _videosRoot() {
    final String? Function()? injected = platformRootForTesting;
    if (injected != null) {
      return injected();
    }
    if (Platform.isMacOS) {
      final String? home = Platform.environment['HOME'];
      return home == null ? null : _join(<String>[home, 'Movies']);
    }
    if (Platform.isWindows) {
      // Perpustakaan video biasanya di %USERPROFILE%\Videos; jika tidak bisa didapat, kembali ke direktori dokumen.
      final String? profile = Platform.environment['USERPROFILE'];
      return profile == null ? null : _join(<String>[profile, 'Videos']);
    }
    return null;
  }

  static String _join(List<String> parts) =>
      parts.join(Platform.pathSeparator);
}
