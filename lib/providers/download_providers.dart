import 'dart:async';
import 'dart:io';

import 'dart:ui' show Color;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../download/download_paths.dart';
import '../models/drama.dart';
import '../data/repository/repositories.dart';
import '../models/playback.dart';
import '../player/video_output.dart' show kCdnUserAgent;
import '../services/download/download_ids.dart';
import '../services/download/download_media.dart';
import '../services/download/download_notifier.dart';
import '../services/download/download_store.dart';
import '../services/download/download_task.dart';
import '../services/gallery_export.dart';
import 'data_providers.dart';

/// Indeks sudah diunduh (pemindaian disk); setelah unduhan selesai di-invalidate untuk menyegarkan.
final FutureProvider<DownloadSnapshot> downloadStoreProvider =
    FutureProvider<DownloadSnapshot>((Ref ref) async {
  final List<String> roots = await DownloadPaths.knownRoots();
  return DownloadStore(roots).scan();
});

/// Satu tugas tunggal dalam antrean unduhan (status UI).
@immutable
class DownloadQueueItem {
  const DownloadQueueItem({
    required this.episodeId,
    required this.dramaId,
    required this.dramaTitle,
    required this.episodeNumber,
    this.coverSeed = const <int>[],
    this.status = DownloadQueueStatus.queued,
    this.error,
  });

  final String episodeId;

  /// Nama direktori unduhan: gunakan seriesId musim saat ini (drama multi-musim memiliki direktori terpisah untuk setiap musim, dengan halaman pemutaran
  /// Kriteria deteksi file lokal sesuai dengan `_seriesId`).
  final String dramaId;
  final String dramaTitle;
  final int episodeNumber;

  /// Seed gradien tiga warna untuk sampul (untuk tampilan offline, dipilih/dipilih ulang sama dengan riwayat menonton).
  final List<int> coverSeed;
  final DownloadQueueStatus status;
  final String? error;

  DownloadQueueItem copyWith({
    DownloadQueueStatus? status,
    String? error,
  }) =>
      DownloadQueueItem(
        episodeId: episodeId,
        dramaId: dramaId,
        dramaTitle: dramaTitle,
        episodeNumber: episodeNumber,
        coverSeed: coverSeed,
        status: status ?? this.status,
        error: error,
      );
}

enum DownloadQueueStatus { queued, running, completed, failed }

/// Manajer unduhan: antrean FIFO batas paralel 4, progres diekspos lewat [progressOf].
///
/// Paralel 4 (dulu 2): saat "unduh semua" beberapa episode diambil bersamaan, tidak lagi mengantri satu garis
/// urutan lambat (permintaan pengguna: unduhan otomatis terambil, jangan berurutan).
///
/// Tidak membuat resume breakpoint: setelah App dibunuh tugas hilang, unduh ulang saja (residu .part oleh
/// Dibersihkan saat DownloadStore memindai).
class DownloadManager {
  DownloadManager(this._ref);

  final Ref _ref;
  final ValueNotifier<List<DownloadQueueItem>> queue =
      ValueNotifier<List<DownloadQueueItem>>(const <DownloadQueueItem>[]);
  final Map<String, ValueNotifier<double>> _progress =
      <String, ValueNotifier<double>>{};
  final Map<String, DownloadTask> _tasks = <String, DownloadTask>{};
  final List<String> _pendingOrder = <String>[];

  /// Dari saat masuk antrean sampai tugas benar-benar selesai (termasuk pembersihan setelah batal) tetap dihitung terpakai: mencegah setelah batal
  /// Tugas lama masih dalam penyelesaian saat dimasukkan kembali ke antrian, dua tugas menulis ke `.part` yang sama.
  final Set<String> _activeIds = <String>{};

  /// Episode yang telah dibatalkan pengguna, tetapi `_run` yang berjalan belum keluar; setiap await `_run`
  /// Selalu periksa saat kembali, pembatalan pada tahap pengambilan alatan/menulis meta bergantung padanya.
  final Set<String> _cancelledIds = <String>{};
  int _running = 0;

  /// Batas konkurensi: mengunduh beberapa episode sekaligus (otomatis paralel, tidak berurutan).
  static const int _maxConcurrent = 4;

  ValueNotifier<double> progressOf(String episodeId) =>
      _progress.putIfAbsent(episodeId, () => ValueNotifier<double>(0));

  /// Sedang digunakan (antrian / mengunduh / pembatalan sedang berlangsung) tidak bisa masuk antrian lagi.
  bool isQueuedOrRunning(String episodeId) => _activeIds.contains(episodeId);

  void enqueue(Drama drama, EpisodeInfo episode) {
    if (isQueuedOrRunning(episode.id)) {
      return;
    }
    // Hapus entri lama untuk episode yang sama (sisa dari kegagalan sebelumnya) terlebih dahulu, hindari baris duplikat di daftar.
    queue.value = <DownloadQueueItem>[
      for (final DownloadQueueItem item in queue.value)
        if (item.episodeId != episode.id) item,
    ];
    _activeIds.add(episode.id);
    _progress[episode.id]?.value = 0;
    queue.value = <DownloadQueueItem>[
      ...queue.value,
      DownloadQueueItem(
        episodeId: episode.id,
        dramaId: episode.seriesId,
        dramaTitle: drama.title,
        episodeNumber: episode.number,
        coverSeed: <int>[
          for (final Color color in drama.coverColors) color.toARGB32(),
        ],
      ),
    ];
    _pendingOrder.add(episode.id);
    _pump();
  }

  void cancel(String episodeId) {
    _cancelledIds.add(episodeId);
    _tasks[episodeId]?.cancel();
    _pendingOrder.remove(episodeId);
    queue.value = <DownloadQueueItem>[
      for (final DownloadQueueItem item in queue.value)
        if (item.episodeId != episodeId) item,
    ];
    _progress.remove(episodeId);
    //`_activeIds` tidak dihapus di sini: tunggu `_run` keluar untuk mengumpulkan secara bersamaan, memastikan penutupan
    // Tidak akan memasukkan antrian lagi untuk menulis file `.part` kedua.
  }

  void _pump() {
    while (_running < _maxConcurrent && _pendingOrder.isNotEmpty) {
      final String episodeId = _pendingOrder.removeAt(0);
      if (_cancelledIds.remove(episodeId)) {
        _activeIds.remove(episodeId);
        continue;
      }
      final DownloadQueueItem? item = queue.value
          .where((DownloadQueueItem it) => it.episodeId == episodeId)
          .firstOrNull;
      if (item == null) {
        _activeIds.remove(episodeId);
        continue;
      }
      _update(item.copyWith(status: DownloadQueueStatus.running));
      unawaited(_run(item));
    }
  }

  Future<void> _run(DownloadQueueItem item) async {
    _running++;
    final String id = item.episodeId;
    try {
      // Nomor berasal dari API remote, akan langsung digabungkan ke path disk: jika tidak sesuai, gagal langsung, tidak diambil.
      if (!DownloadIds.isSafeId(item.dramaId) || !DownloadIds.isSafeId(id)) {
        throw DownloadUnsupported('Nomor episode ini tidak wajar, unduhan belum didukung');
      }
      final PlaybackRepository repo = _ref.read(playbackRepositoryProvider);
      final PlaybackBundle bundle = await repo.resolveForPlayback(id);
      if (_cancelledIds.remove(id)) {
        return;
      }
      final DownloadMedia? media = downloadMediaFor(bundle);
      if (media == null) {
        throw DownloadUnsupported(downloadUnsupportedReason(bundle));
      }
      final String root = await DownloadPaths.resolveRoot();
      if (_cancelledIds.remove(id)) {
        return;
      }
      await DownloadStore.writeMeta(
        root,
        item.dramaId,
        title: item.dramaTitle,
        coverSeed: item.coverSeed,
        episodeId: id,
        episodeNumber: item.episodeNumber,
      );
      if (_cancelledIds.remove(id)) {
        return;
      }
      final DownloadTask task = DownloadTask(
        media: media,
        userAgent: kCdnUserAgent,
        partFile: File(
          '${DownloadStore.episodePath(root, item.dramaId, id)}.part',
        ),
      );
      _tasks[id] = task;
      // Izin notifikasi diminta begitu unduhan benar-benar berjalan (sekali
      // per sesi; Android 13+), supaya notifikasi "unduhan selesai" muncul.
      unawaited(DownloadNotifier.requestPermission());
      try {
        final ValueNotifier<double> progress = progressOf(id);
        await task.run(
          onProgress: (DownloadProgress p) => progress.value = p.fraction,
        );
      } finally {
        _tasks.remove(id);
      }
      // Notifikasi sistem "unduhan selesai" + snackbar dalam aplikasi.
      unawaited(DownloadNotifier.showCompleted(
        dramaTitle: item.dramaTitle,
        episodeNumber: item.episodeNumber,
      ));
      GalleryExporter.notifyGallerySaved(
        'Unduhan selesai: ${item.dramaTitle} - Episode ${item.episodeNumber}',
      );
      // Watermark dibakar ke file sebelum ekspor galeri (render ulang,
      // beberapa detik sampai menit): beri tahu pengguna supaya menunggu.
      GalleryExporter.notifyGallerySaved(
        'Menyiapkan watermark Episode ${item.episodeNumber} © RiswanTSM '
        'untuk video galeri...',
      );
      // Ekspor ke galeri sistem (Movies/ApexDrama/...) di belakang: file
      // asli tetap di folder unduhan app agar bisa ditonton offline.
      // Penanda .gallery mencegah ekspor ganda; hasilnya (sukses ATAU gagal)
      // diberi tahu lewat snackbar + notifikasi sistem — dulu kegagalan
      // senyap sehingga galeri tampak kosong tanpa penjelasan.
      final String episodeFilePath = DownloadStore.episodePath(
        root,
        item.dramaId,
        id,
      );
      unawaited(
        GalleryExporter.exportDownloadedEpisode(
          filePath: episodeFilePath,
          dramaTitle: item.dramaTitle,
          episodeNumber: item.episodeNumber,
        ).then((bool ok) {
          if (ok) {
            GalleryExporter.notifyGallerySaved(
              'Episode ${item.episodeNumber} tersimpan ke galeri HP (Movies/ApexDrama)',
            );
            unawaited(
              DownloadNotifier.showGallerySaved(
                dramaTitle: item.dramaTitle,
                episodeNumber: item.episodeNumber,
              ),
            );
          } else {
            GalleryExporter.notifyGallerySaved(
              'Episode ${item.episodeNumber} gagal masuk galeri — '
              'buka aplikasi lagi untuk mencoba ulang',
            );
            unawaited(
              DownloadNotifier.showGalleryFailed(
                dramaTitle: item.dramaTitle,
                episodeNumber: item.episodeNumber,
              ),
            );
          }
        }),
      );
      // Selesai: pindahkan item dari daftar 'Mengunduh' (lihat tab 'Sudah Diunduh' di halaman unduhan).
      _removeFromQueue(id);
      _ref.invalidate(downloadStoreProvider);
    } on DownloadCancelled {
      return;
    } catch (error) {
      _update(
        item.copyWith(status: DownloadQueueStatus.failed, error: '$error'),
      );
    } finally {
      _activeIds.remove(id);
      _cancelledIds.remove(id);
      _running--;
      _pump();
    }
  }

  void _removeFromQueue(String episodeId) {
    queue.value = <DownloadQueueItem>[
      for (final DownloadQueueItem item in queue.value)
        if (item.episodeId != episodeId) item,
    ];
  }

  void _update(DownloadQueueItem next) {
    queue.value = <DownloadQueueItem>[
      for (final DownloadQueueItem item in queue.value)
        if (item.episodeId == next.episodeId) next else item,
    ];
  }
}

/// Manajer unduhan permanen (singleton level aplikasi, hidup bersama ProviderScope).
final Provider<DownloadManager> downloadManagerProvider =
    Provider<DownloadManager>((Ref ref) => DownloadManager(ref));
