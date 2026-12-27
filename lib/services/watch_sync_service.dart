import 'dart:io';

import '../app_state/sync_settings.dart';
import '../data/local/watch_store.dart';
import 'watch_sync_document.dart';
import 'webdav_client.dart';
import 'webdav_sync_settings.dart';

/// Hasil satu sinkronisasi dua arah (untuk teks UI).
class WatchSyncResult {
  const WatchSyncResult({
    required this.historyCount,
    required this.favoriteCount,
    required this.uploaded,
    required this.pulledRecords,
  });

  final int historyCount;
  final int favoriteCount;

  /// Apakah file cloud ditimpa oleh sinkronisasi ini.
  final bool uploaded;

  /// Jumlah item yang digabung dari cloud ke mesin ini (termasuk history + koleksi).
  final int pulledRecords;
}

/// Saat sinkron menemukan file cloud tidak bisa di-parse: hentikan, bukan timpa, menghindari data cloud pengguna
/// Dihapus dengan dokumen kosong.
class WatchSyncFormatException implements Exception {
  const WatchSyncFormatException(this.message);

  final String message;

  @override
  String toString() => 'WatchSyncFormatException: $message';
}

/// Orkestrasi sinkronisasi data tontonan:
/// 1. GET JSON cloud (tidak ada dianggap dokumen kosong);
/// 2. Digabung dengan dokumen lokal menurut timestamp catatan (penghapusan dipropagasi lewat tombstone);
/// 3. PUT hanya bila isi cloud berbeda dari hasil gabungan (hemat kuota, hemat jumlah permintaan);
/// 4. Tulis hasil gabungan kembali ke penyimpanan lokal.
///
/// Pada [SyncStrategy.localOverwrite] langkah 2 dan 4 dilewati: data lokal langsung menimpa cloud.
class WatchSyncService {
  WatchSyncService({
    required this.config,
    this.strategy = SyncStrategy.merge,
    WebDavClient? client,
  }) : _client = client ?? WebDavClient(config: config);

  final WebDavConfig config;
  final SyncStrategy strategy;
  final WebDavClient _client;

  /// Batas percobaan ulang saat perangkat lain menulis lebih dulu: lakukan GET lagi lalu gabungkan sekali.
  /// Probabilitas dua atau lebih perangkat menulis secara bersamaan sangat rendah, jika terjadi langsung serahkan kesalahan ke lapisan atas.
  static const int _maxConflictRetries = 2;

  Future<WatchSyncResult> sync(WatchStore store) async {
    for (int attempt = 0; ; attempt++) {
      final WebDavFile remoteFile = await _downloadFile();
      final SyncDocument local = SyncDocument.fromStore(
        store,
        settings: await readSyncableSettings(),
      );
      try {
        return await (strategy == SyncStrategy.localOverwrite
            ? _overwriteRemote(local, remoteFile)
            : _merge(store, local, remoteFile));
      } on WebDavException catch (error) {
        if (error.statusCode != HttpStatus.preconditionFailed ||
            attempt >= _maxConflictRetries) {
          rethrow;
        }
        // 412: Versi cloud yang digunakan untuk unggahan ini telah diubah oleh perangkat lain. Buang hasil ini,
        // Setelah GET ulang, gabungkan dengan konten cloud terbaru, hindari menimpa catatan di perangkat tersebut.
      }
    }
  }

  /// GET file sinkronasi cloud; gagal parsing berhenti instead of overwrite.
  Future<WebDavFile> _downloadFile() async {
    try {
      return await _client.downloadFile();
    } on FormatException {
      throw const WatchSyncFormatException('File sinkronisasi cloud tidak bisa dibaca sebagai UTF-8, sinkronisasi dihentikan agar tidak menimpa data');
    }
  }

  Future<WatchSyncResult> _merge(
    WatchStore store,
    SyncDocument local,
    WebDavFile remoteFile,
  ) async {
    final String? remoteRaw = remoteFile.content;
    SyncDocument remote;
    if (remoteRaw == null || remoteRaw.trim().isEmpty) {
      remote = SyncDocument.empty();
    } else {
      try {
        remote = SyncDocument.fromJsonString(remoteRaw);
      } on FormatException {
        throw const WatchSyncFormatException(
          'Format file sinkronisasi cloud tidak wajar, sinkronisasi dihentikan agar tidak menimpa data, periksa watch-sync.json di direktori remote',
        );
      }
    }

    final SyncDocument merged = mergeSyncDocuments(local, remote);
    // Pengaturan (kecepatan putar/nama) baru menang: hasil merge berbeda dengan lokal baru disimpan,
    // Hindari menulis ulang timestamp setiap kali disinkronkan.
    final SyncableSettings? mergedSettings = merged.settings;
    if (mergedSettings != null &&
        mergedSettings.updatedAt != local.settings?.updatedAt) {
      await applySyncedSettings(mergedSettings);
    }

    final bool uploaded =
        remoteRaw == null ||
        merged.contentSignature() != remote.contentSignature();
    if (uploaded) {
      await _client.upload(merged.toJsonString(), basedOn: remoteFile);
    }

    // Upload harus menunggu jaringan: selama itu, progress pemutaran, koleksi, dan tumpahan mungkin ditulis lagi ke mesin ini.
    // Gabungkan status lokal saat ini dengan konten cloud yang sama, lalu simpan ke disk, tanpa menimpa nilai lama dengan tulisan baru.
    final SyncDocument latest = SyncDocument.fromStore(
      store,
      settings: await readSyncableSettings(),
    );
    final SyncDocument applied = mergeSyncDocuments(latest, remote);
    // Lewati penulisan disk jika hasil merge konsisten dengan lokal, hindari notifikasi perubahan yang tidak perlu.
    if (applied.contentSignature() != latest.contentSignature()) {
      await store.applySyncedData(
        history: applied.history,
        favorites: applied.favorites,
        deletedHistory: applied.deletedHistory,
        deletedFavorites: applied.deletedFavorites,
      );
    }

    return WatchSyncResult(
      historyCount: applied.history.length,
      favoriteCount: applied.favorites.length,
      uploaded: uploaded,
      pulledRecords: _countNew(latest, applied),
    );
  }

  /// "Local-first": tidak membaca konten cloud untuk penggabungan, langsung menulis data mesin ke file cloud baru.
  /// File cloud yang rusak juga langsung ditimpa (pengguna sudah konfirmasi timpa di UI).
  Future<WatchSyncResult> _overwriteRemote(
    SyncDocument local,
    WebDavFile remoteFile,
  ) async {
    final String? remoteRaw = remoteFile.content;
    final SyncDocument document = SyncDocument(
      history: local.history,
      favorites: local.favorites,
      deletedHistory: local.deletedHistory,
      deletedFavorites: local.deletedFavorites,
      settings: local.settings,
      updatedAt: DateTime.now().millisecondsSinceEpoch,
    );
    bool remoteDiffers = true;
    if (remoteRaw != null && remoteRaw.trim().isNotEmpty) {
      try {
        remoteDiffers =
            SyncDocument.fromJsonString(remoteRaw).contentSignature() !=
            document.contentSignature();
      } on FormatException {
        remoteDiffers = true;
      }
    }
    if (remoteDiffers) {
      await _client.upload(document.toJsonString(), basedOn: remoteFile);
    }
    return WatchSyncResult(
      historyCount: document.history.length,
      favoriteCount: document.favorites.length,
      uploaded: remoteDiffers,
      pulledRecords: 0,
    );
  }

  /// Uji koneksi (tidak membaca/tulis file sinkron).
  Future<void> testConnection() => _client.testConnection();

  /// Jumlah item yang lebih banyak di server setelah penggabungan (hanya untuk menampilkan 'diambil N item').
  static int _countNew(SyncDocument local, SyncDocument merged) {
    final Set<String> localIds = <String>{
      for (final WatchSnapshot entry in local.history) 'h:${entry.seriesId}',
      for (final WatchSnapshot entry in local.favorites) 'f:${entry.seriesId}',
    };
    int count = 0;
    for (final WatchSnapshot entry in merged.history) {
      if (!localIds.contains('h:${entry.seriesId}')) {
        count++;
      }
    }
    for (final WatchSnapshot entry in merged.favorites) {
      if (!localIds.contains('f:${entry.seriesId}')) {
        count++;
      }
    }
    return count;
  }
}
