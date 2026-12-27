import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/local/feed_cache.dart';
import '../data/local/watch_store.dart';
import '../data/repository/mock_repositories.dart';
import '../data/repository/repositories.dart';
import '../data/repository/sdk_repositories.dart';
import '../data/remote/openhongguo_service.dart';
import '../models/catalog.dart';
import '../models/drama.dart';
import '../models/playback.dart';
import '../models/series_detail.dart';
import '../services/net_diagnostics.dart';
import 'watch_providers.dart';

/// Mode sumber data: SDK langsung / demo mock.
enum DataMode { sdk, mock }

class DataModeNotifier extends Notifier<DataMode> {
  DataModeNotifier({this.initialMode = DataMode.sdk, this.sdkAvailable = true});

  final DataMode initialMode;
  final bool sdkAvailable;

  @override
  DataMode build() => sdkAvailable ? initialMode : DataMode.mock;

  void set(DataMode mode) {
    if (mode == DataMode.sdk && !sdkAvailable) return;
    state = mode;
  }

  void toggle() => set(state == DataMode.sdk ? DataMode.mock : DataMode.sdk);
}

final NotifierProvider<DataModeNotifier, DataMode> dataModeProvider =
    NotifierProvider<DataModeNotifier, DataMode>(DataModeNotifier.new);

final Provider<CatalogRepository> catalogRepositoryProvider =
    Provider<CatalogRepository>((Ref ref) {
  switch (ref.watch(dataModeProvider)) {
    case DataMode.sdk:
      return SdkCatalogRepository(
        watchedSeriesIds: () => _watchedSeriesIds(ref),
      );
    case DataMode.mock:
      return MockCatalogRepository();
  }
});

/// id drama dalam riwayat tontonan: rekomendasi halaman detail berdasarkan itu menaruh yang sudah ditonton ke belakang.
/// Layer data tidak langsung bergantung Riverpod, di sini cara membaca di-inject ke repository.
Set<String> _watchedSeriesIds(Ref ref) {
  final WatchStore? store = ref.read(watchStoreProvider).value;
  if (store == null) {
    return const <String>{};
  }
  return <String>{for (final WatchSnapshot item in store.history()) item.seriesId};
}

final Provider<PlaybackRepository> playbackRepositoryProvider =
    Provider<PlaybackRepository>((Ref ref) {
  switch (ref.watch(dataModeProvider)) {
    case DataMode.sdk:
      return SdkPlaybackRepository();
    case DataMode.mock:
      return MockPlaybackRepository();
  }
});

final Provider<RankRepository> rankRepositoryProvider =
    Provider<RankRepository>((Ref ref) {
  switch (ref.watch(dataModeProvider)) {
    case DataMode.sdk:
      return SdkRankRepository();
    case DataMode.mock:
      return MockRankRepository();
  }
});

/// Halaman papan peringkat (cache Tab berbeda menurut contentId/boardId).
final rankPageProvider = FutureProvider.family<RankPage, List<String>>(
  (Ref ref, List<String> ids) {
    return ref
        .watch(rankRepositoryProvider)
        .rankPage(contentId: ids[0], boardId: ids[1]);
  },
);

/// Beranda pencarian (pencarian populer + rekomendasi pencarian).
final searchHomeProvider = FutureProvider<SearchHome>((Ref ref) {
  return ref.watch(catalogRepositoryProvider).searchHome();
});

/// Kata saran pencarian (dipanggil setelah debounce saat input berubah).
final suggestProvider =
    FutureProvider.family<List<String>, String>((Ref ref, String prefix) {
  return ref.watch(catalogRepositoryProvider).suggest(prefix);
});

/// Hasil pencarian.
final searchResultProvider =
    FutureProvider.family<SearchPage, String>((Ref ref, String query) {
  return ref.watch(catalogRepositoryProvider).searchPage(query);
});

/// Riverpod 3 secara default auto-retry eksponensial untuk provider yang gagal. API kategori sudah punya
/// jalur retry dan degradasi, auto retry hanya akan menyeret keadaan error menjadi skeleton berkepanjangan, berulang kali memukul upstream
/// (issue #111 "38 menit 30 lebih permintaan"), di sini dimatikan eksplisit.
Duration? _noAutoRetry(int retryCount, Object error) => null;

/// Panel filter kategori. [scene] adalah scene genre (kosong / `short_play` / `comic_series`
/// / `ai_series`): id opsi antar scene tidak saling dipakai bersama, di-cache terpisah per scene.
final filterPanelProvider =
    FutureProvider.family<List<FilterGroupData>, String>(
  (Ref ref, String scene) {
    return ref.watch(catalogRepositoryProvider).filterPanel(genre: scene);
  },
  retry: _noAutoRetry,
);

/// Mengurai cache key filter kembali menjadi selections: `key=v1,v2;key2=v3` (kunci dan nilai keduanya urutan leksikografis
/// susunan, dibuat oleh CategoryScreen._selectionsKey), memuat lebih banyak reuse parse yang sama.
Map<String, List<String>> filterSelectionsFromKey(String selectionsKey) {
  final Map<String, List<String>> selections = <String, List<String>>{};
  for (final String pair in selectionsKey.split(';')) {
    if (pair.isEmpty) {
      continue;
    }
    final int split = pair.indexOf('=');
    if (split <= 0) {
      continue;
    }
    selections[pair.substring(0, split)] = pair.substring(split + 1).split(',');
  }
  return selections;
}

/// Hasil filter kategori (key selections disambung leksikografis sebagai cache key): hanya berisi halaman pertama,
/// Halaman berikutnya di-append oleh CategoryScreen dengan cursor.
final filterResultProvider = FutureProvider.family<DramaPage, String>(
  (Ref ref, String selectionsKey) {
    return ref
        .watch(catalogRepositoryProvider)
        .filter(selections: filterSelectionsFromKey(selectionsKey));
  },
  retry: _noAutoRetry,
);

/// Retry saat pembagian episode gagal: hanya dua kali kesempatan lalu diserahkan kembali ke pemanggil.
///
/// Halaman detail tidak punya slot error episode terpisah, kegagalan hanya tampak "baru mau memutar"; sebelum memutar akan
/// menunggu provider ini tersedia (lihat pintu masuk pemutaran `DramaDetailScreen`), default-nya
/// Retry backoff panjang membuat tombol terus berhenti di "Menyiapkan pemutaran...". Dua kali cukup menangani goyangan,
/// Gagal sungguhan secepatnya menyerahkan error ke pengguna untuk retry manual.
Duration? _shortEpisodeRetry(int retryCount, Object error) =>
    retryCount < 2 ? const Duration(milliseconds: 600) : null;

/// Daftar episode satu drama pendek (id mock ditangani repo mock, id nyata lewat SDK).
final episodesProvider =
    FutureProvider.family<List<EpisodeInfo>, String>((Ref ref, String seriesId) {
  return ref.watch(playbackRepositoryProvider).episodes(seriesId);
}, retry: _shortEpisodeRetry);

/// Agregasi halaman detail (data lengkap + multi-musim + rekomendasi terkait).
final seriesDetailProvider =
    FutureProvider.family<SeriesDetailData, String>((Ref ref, String seriesId) {
  // Halaman detail sering masuk/keluar, simpan status untuk menghindari skeleton screen berkedip setiap kali dibangun ulang;
  // Data jaringan sendiri memiliki 10 menit TTL cache di lapisan repositori. Dipekatkan untuk durasi yang sama sebelum dilepaskan.
  final link = ref.keepAlive();
  final Timer timer = Timer(const Duration(minutes: 10), link.close);
  ref.onDispose(timer.cancel);
  return ref.watch(catalogRepositoryProvider).seriesDetail(seriesId);
});

/// Kalender rilis baru (date berformat YYYYMMDD, kosong mengambil hari ini).
///
/// Sama seperti feed beranda: halaman tanggal yang sama di-cache disk
/// (baris「Pembaruan Terbaru」langsung tampil saat buka app), pembaruan
/// data berjalan di belakang; gagal jaringan memakai cache sebelum gagal.
final newReleasesProvider = FutureProvider.family<List<Drama>, String>(
  (Ref ref, String date) async {
    final CatalogRepository repo = ref.watch(catalogRepositoryProvider);
    const String cacheKey = 'releases'; // tanggal hari ini selalu "terbaru"
    try {
      final List<Drama> items =
          await repo.newReleases(date: date.isEmpty ? null : date);
      if (items.isNotEmpty && date.isEmpty) {
        unawaited(FeedCache.instance.write(
          cacheKey,
          items: items,
          cursor: '',
          hasMore: false,
        ));
      }
      return items;
    } catch (_) {
      if (date.isEmpty) {
        final FeedEntry? cached = await FeedCache.instance.read(cacheKey);
        if (cached != null) {
          return cached.items;
        }
      }
      rethrow;
    }
  },
);

/// Cache key feed rekomendasi beranda: kanal + cursor paging.
///
/// "Ganti" cukup mengubah kursor agar omeFeedProvider] mengambil halaman berikutnya; family butuh
/// Semantik kesetaraan nilai, karena itu memakai class immutable bukan menyambung string.
@immutable
class HomeFeedKey {
  const HomeFeedKey(this.channelLabel, [this.cursor = '']);

  final String channelLabel;

  /// String kosong menandai halaman pertama.
  final String cursor;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is HomeFeedKey &&
          other.channelLabel == channelLabel &&
          other.cursor == cursor;

  @override
  int get hashCode => Object.hash(channelLabel, cursor);

  @override
  String toString() => 'HomeFeedKey($channelLabel, "$cursor")';
}

/// Data kanal beranda; saat SDK gagal atau kanal belum terhubung degradasi mock dan ditandai.
@immutable
class HomeFeed {
  const HomeFeed({
    required this.items,
    this.cursor = '',
    this.hasMore = false,
    this.isFallback = false,
    this.fallbackReason = '',
  });

  final List<Drama> items;

  /// Kursor halaman berikutnya; string kosong berarti tidak ada halaman berikutnya (data asli atau data fallback sama saja).
  final String cursor;
  final bool hasMore;
  final bool isFallback;
  final String fallbackReason;
}

/// Cache key feed per channel (halaman pertama saja).
String _homeFeedCacheKey(String channelLabel) => 'feed:$channelLabel';

final homeFeedProvider = FutureProvider.family<HomeFeed, HomeFeedKey>(
  (Ref ref, HomeFeedKey key) async {
    final CatalogRepository repo = ref.watch(catalogRepositoryProvider);
    if (repo is MockCatalogRepository) {
      return _toFeed(
        await repo.discoverFeed(key.channelLabel, cursor: key.cursor),
      );
    }
    // Halaman pertama: kalau ada cache disk, langsung tampilkan (buka app
    // tidak lagi menunggu skeleton abu-abu), data terbaru diambil diam-diam
    // di belakang dan disimpan untuk buka berikutnya.
    final bool firstPage = key.cursor.isEmpty;
    if (firstPage) {
      final FeedEntry? cached = await FeedCache.instance
          .read(_homeFeedCacheKey(key.channelLabel));
      if (cached != null) {
        _refreshHomeFeedCacheInBackground(repo, key.channelLabel);
        return HomeFeed(
          items: cached.items,
          cursor: cached.cursor,
          hasMore: cached.hasMore,
        );
      }
    }
    try {
      final DramaPage page = await repo.discoverFeed(
        key.channelLabel,
        cursor: key.cursor,
      );
      if (page.items.isNotEmpty) {
        if (firstPage) {
          unawaited(FeedCache.instance.write(
            _homeFeedCacheKey(key.channelLabel),
            items: page.items,
            cursor: page.cursor,
            hasMore: page.hasMore,
          ));
        }
        return _toFeed(page);
      }
      // Respon server normal namun daftar kosong mungkin berkaitan dengan akses gateway, catat juga kasus ini.
      // Ada cache? Tampilkan dulu, jangan langsung jatuh ke demo data.
      if (firstPage) {
        final FeedEntry? cached = await FeedCache.instance
            .read(_homeFeedCacheKey(key.channelLabel));
        if (cached != null) {
          return HomeFeed(
            items: cached.items,
            cursor: cached.cursor,
            hasMore: cached.hasMore,
          );
        }
      }
      return await _fallback(
        key.channelLabel,
        'Channel ini belum punya konten',
        kind: NetErrorKind.empty,
      );
    } on ApiException catch (error) {
      if (firstPage) {
        final FeedEntry? cached = await FeedCache.instance
            .read(_homeFeedCacheKey(key.channelLabel));
        if (cached != null) {
          return HomeFeed(
            items: cached.items,
            cursor: cached.cursor,
            hasMore: cached.hasMore,
          );
        }
      }
      return await _fallback(
        key.channelLabel,
        error.userMessage,
        kind: netErrorKindFromApiCode(error.code),
      );
    } on UnsupportedError {
      // Channel tidak terhubung adalah masalah konfigurasi, bukan error jaringan, tidak di-log.
      return await _fallback(key.channelLabel, 'Channel ini belum tersambung ke data nyata');
    }
  },
);

/// Ambil ulang feed halaman pertama di belakang dan simpan ke cache disk.
/// Tidak menyentuh provider (UI tidak berkedip); hasilnya terlihat saat
/// app dibuka berikutnya. Gagal diabaikan: cache lama tetap dipakai.
Future<void> _refreshHomeFeedCacheInBackground(
  CatalogRepository repo,
  String channelLabel,
) async {
  try {
    final DramaPage page = await repo.discoverFeed(channelLabel);
    if (page.items.isNotEmpty) {
      await FeedCache.instance.write(
        _homeFeedCacheKey(channelLabel),
        items: page.items,
        cursor: page.cursor,
        hasMore: page.hasMore,
      );
    }
  } catch (_) {
    // Jaringan gagal: cache lama tetap valid.
  }
}

HomeFeed _toFeed(DramaPage page) => HomeFeed(
  items: page.items,
  cursor: page.cursor,
  hasMore: page.hasMore,
);

/// degradasi ke data demo. Hanya halaman pertama dan ditandai tanpa halaman berikutnya: cursor milik sumber data nyata,
/// memakainya meminta data demo tidak ada gunanya; saat itu "Ganti" kembali ke rotasi lokal.
/// Saat kind tidak kosong juga dicatat ke log diagnostik (issue #89: sebelumnya kegagalan feed benar-benar tanpa jejak).
Future<HomeFeed> _fallback(
  String channelLabel,
  String reason, {
  NetErrorKind? kind,
}) async {
  if (kind != null) {
    recordFeedFallback(kind: kind);
  }
  final DramaPage page = await MockCatalogRepository().discoverFeed(
    channelLabel,
  );
  return HomeFeed(
    items: page.items,
    isFallback: true,
    fallbackReason: reason,
  );
}
