import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:path_provider/path_provider.dart';

import '../models/drama.dart';

/// Cache disk sampul: dikunci per ID seri, setelah restart langsung reuse file lokal.
///
/// Kunci tidak membawa URL: alamat sampul dengan signature CDN bisa berubah, tapi gambarnya satu file yang sama.
class CoverCache {
  /// Untuk pengujian: sisipkan fungsi ambil gambar, tidak menyentuh cache sama sekali.
  @visibleForTesting
  CoverCache.forTesting(this._fetch) : _real = null;

  CoverCache._() : _fetch = null, _real = null;

  static CoverCache instance = CoverCache._();

  /// Berlaku 7 hari: cover umumnya tidak berubah, setelah kedaluwarsa diunduh ulang, jika gagal gunakan gambar lama.
  static const Duration maxAge = Duration(days: 7);

  /// Jumlah maksimal cache, melebihi batas akan menghapus yang belum digunakan terlama (berdasarkan jumlah, bukan byte).
  static const int maxObjects = 1500;

  static const String _cacheKey = 'apexDramaCovers';

  /// Ketika tidak kosong, sepenuhnya mengambil alih; ketika null, gunakan cache disk yang sebenarnya.
  final Stream<File> Function(String url, String key)? _fetch;

  BaseCacheManager? _real;

  /// Ambil file cover [drama]: keluarkan gambar lama yang sudah ada (jika ada dan belum kedaluwarsa, hanya ini satu-satunya),
  /// Unduh jika sudah kadaluarsa atau tidak ada cache; setelah berhasil tampilkan gambar baru dan simpan ke cache.
  ///
  /// Subscriber handles error itself: download failure does not affect already displayed old image.
  Stream<File> load(Drama drama) {
    final String key = 'cover:${drama.id}';
    final Stream<File> Function(String url, String key)? fetch = _fetch;
    if (fetch != null) {
      return fetch(drama.coverUrl, key);
    }
    // Manajer mengembalikan package:file File, perlu dikonversi ke dart:io File sebelum diberikan ke Image.file.
    return (_real ??= _createManager())
        .getFileStream(drama.coverUrl, key: key)
        .where((FileResponse event) => event is FileInfo)
        .map((FileResponse info) => File((info as FileInfo).file.path));
  }

  /// Hapus cache cover (disk). Implementasi injeksi pengujian tidak menanganinya.
  Future<void> clear() async {
    if (_fetch != null) {
      return;
    }
    await (_real ??= _createManager()).emptyCache();
  }

  /// estimasi penggunaan cache untuk cover (dalam byte). Mengembalikan null jika statistik gagal.
  Future<int?> sizeBytes() async {
    if (_fetch != null) {
      return null;
    }
    try {
      final Directory base = await getTemporaryDirectory();
      final Directory dir = Directory(
        '${base.path}${Platform.pathSeparator}$_cacheKey',
      );
      if (!await dir.exists()) {
        return 0;
      }
      int total = 0;
      await for (final FileSystemEntity entity in dir.list(recursive: true)) {
        if (entity is File) {
          total += await entity.length();
        }
      }
      return total;
    } catch (_) {
      return null;
    }
  }

  static BaseCacheManager _createManager() {
    return CacheManager(
      Config(
        _cacheKey,
        stalePeriod: maxAge,
        maxNrOfCacheObjects: maxObjects,
        fileService: _FixedAgeFileService(HttpFileService()),
      ),
    );
  }
}

/// Mematikan masa berlaku menjadi [CoverCache.maxAge], tidak mengikuti Cache-Control CDN:
/// Peer membalas `no-cache` menyebabkan unduh ulang tiap kali, membalas max-age terlalu panjang berarti tak pernah diperbarui.
class _FixedAgeFileService implements FileService {
  _FixedAgeFileService(this._inner);

  final FileService _inner;

  @override
  int concurrentFetches = 10;

  @override
  Future<FileServiceResponse> get(
    String url, {
    Map<String, String>? headers,
  }) async {
    return _FixedAgeResponse(await _inner.get(url, headers: headers));
  }
}

class _FixedAgeResponse implements FileServiceResponse {
  _FixedAgeResponse(this._inner)
    : validTill = DateTime.now().add(CoverCache.maxAge);

  final FileServiceResponse _inner;

  @override
  final DateTime validTill;

  @override
  Stream<List<int>> get content => _inner.content;

  @override
  int? get contentLength => _inner.contentLength;

  @override
  int get statusCode => _inner.statusCode;

  @override
  String? get eTag => _inner.eTag;

  @override
  String get fileExtension => _inner.fileExtension;
}
