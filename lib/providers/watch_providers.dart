import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/local/watch_store.dart';
import '../data/mock_data.dart';
import '../models/drama.dart';

/// Pembungkus Riverpod data tontonan lokal (riwayat / koleksi / lanjut menonton).
///
/// [watchStoreProvider] memegang satu-satunya instance [WatchStore]; test bisa memakai
/// `watchStoreProvider.overrideWith((ref) async => store)` meng-inject database in-memory.
///
/// Saat SharedPreferences tidak tersedia (widget test Dart murni, plugin belum terdaftar) store
/// Akan degradasi ke implementasi in-memory — strategi konsisten dengan fallback mock homeFeedProvider,
/// Saat itu menanam data demo, memastikan halaman ikuti drama tetap punya konten di lingkungan degradasi.

final FutureProvider<WatchStore> watchStoreProvider =
    FutureProvider<WatchStore>((Ref ref) => WatchStore.load());

/// Riwayat tontonan (urut waktu terbaru, dedup per seriesId, maksimum 100).
class HistoryNotifier extends AsyncNotifier<List<WatchSnapshot>> {
  @override
  Future<List<WatchSnapshot>> build() async {
    final WatchStore store = await ref.watch(watchStoreProvider.future);
    await _seedDemoData(store);
    return store.history();
  }

  /// Penyimpanan kemajuan pemutaran (penulisan throttle di halaman pemutaran + penulisan instan di titik kunci).
  Future<void> upsertWatchProgress(WatchSnapshot entry) async {
    final WatchStore store = await ref.read(watchStoreProvider.future);
    await _seedDemoData(store);
    await store.upsertHistory(entry);
    if (ref.mounted) {
      state = AsyncData<List<WatchSnapshot>>(store.history());
    }
  }

  /// Hapus satu riwayat.
  Future<void> removeHistory(String seriesId) async {
    final WatchStore store = await ref.read(watchStoreProvider.future);
    await store.removeHistory(seriesId);
    state = AsyncData<List<WatchSnapshot>>(store.history());
  }

  /// Hapus seluruh riwayat (koleksi tidak terpengaruh).
  Future<void> clearHistory() async {
    final WatchStore store = await ref.read(watchStoreProvider.future);
    await store.clearHistory();
    state = AsyncData<List<WatchSnapshot>>(store.history());
  }
}

final AsyncNotifierProvider<HistoryNotifier, List<WatchSnapshot>>
historyProvider =
    AsyncNotifierProvider<HistoryNotifier, List<WatchSnapshot>>(
      HistoryNotifier.new,
    );

/// Daftar koleksi (snapshot, tanpa syarat progres; urut waktu terbaru).
class FavoritesNotifier extends AsyncNotifier<List<WatchSnapshot>> {
  @override
  Future<List<WatchSnapshot>> build() async {
    final WatchStore store = await ref.watch(watchStoreProvider.future);
    await _seedDemoData(store);
    return store.favorites();
  }

  /// Toggle koleksi: digunakan bersama oleh halaman detail dan halaman ikuti, statusnya terhubung secara alami.
  Future<void> toggleFavorite(WatchSnapshot entry) async {
    final WatchStore store = await ref.read(watchStoreProvider.future);
    await _seedDemoData(store);
    await store.toggleFavorite(entry);
    state = AsyncData<List<WatchSnapshot>>(store.favorites());
  }

  /// Batalkan koleksi.
  Future<void> removeFavorite(String seriesId) async {
    final WatchStore store = await ref.read(watchStoreProvider.future);
    await store.removeFavorite(seriesId);
    state = AsyncData<List<WatchSnapshot>>(store.favorites());
  }
}

final AsyncNotifierProvider<FavoritesNotifier, List<WatchSnapshot>>
favoritesProvider =
    AsyncNotifierProvider<FavoritesNotifier, List<WatchSnapshot>>(
      FavoritesNotifier.new,
    );

/// Lanjut menonton = entri di riwayat yang punya progres dan belum selesai (urut waktu terbaru).
final Provider<List<WatchSnapshot>> continueWatchingProvider =
    Provider<List<WatchSnapshot>>((Ref ref) {
      final List<WatchSnapshot>? history = ref.watch(historyProvider).value;
      if (history == null) {
        return const <WatchSnapshot>[];
      }
      return List<WatchSnapshot>.unmodifiable(
        <WatchSnapshot>[
          for (final WatchSnapshot entry in history)
            if (entry.isInProgress) entry,
        ],
      );
    });

/// Apakah satu drama sudah dikoleksi (dipakai ikon keadaan koleksi halaman detail).
/// Tipe konkret milik family (ProviderFamily) tidak diekspor dari pintu utama flutter_riverpod, bergantung pada inferensi.
final isFavoriteProvider = Provider.family<bool, String>((
  Ref ref,
  String seriesId,
) {
  final List<WatchSnapshot>? favorites = ref.watch(favoritesProvider).value;
  if (favorites == null) {
    return false;
  }
  return favorites.any((WatchSnapshot entry) => entry.seriesId == seriesId);
});

/// Penanaman demo: hanya dijalankan saat store degradasi ke implementasi memori dan daftar terkait kosong, idempoten.
/// Mock mengasumsikan satu episode sekitar 2 menit; waktu berkurang menurut urutan daftar, agar konsisten dengan persepsi mock
/// (entri lebih awal yang diperbarui).
///
/// Di riwayat hanya entri terbaru yang mempertahankan progres "sedang menonton" (halaman lanjut menonton mempertahankan satu kartu mock lama
/// layout), progres entri lain di-nol-kan, hanya muncul di daftar riwayat.
Future<void> _seedDemoData(WatchStore store) async {
  if (store.isPersistent) {
    return;
  }
  if (store.history().isEmpty) {
    final int now = DateTime.now().millisecondsSinceEpoch;
    const int episodeSeconds = 120;
    for (int i = 0; i < mockWatchHistory.length; i++) {
      final Drama drama = mockWatchHistory[i].drama;
      await store.upsertHistory(
        snapshotFromDrama(
          drama,
          episodeNumber: mockWatchHistory[i].lastEpisode,
          episodeTitle: drama.episodeTitle(mockWatchHistory[i].lastEpisode),
          progressSeconds: i == 0
              ? (mockWatchHistory[i].progress * episodeSeconds).round()
              : 0,
          durationSeconds: episodeSeconds,
          lastWatchAt: now - i * Duration.millisecondsPerHour,
        ),
      );
    }
  }
  if (store.favorites().isEmpty) {
    final int now = DateTime.now().millisecondsSinceEpoch;
    for (int i = 0; i < mockFavorites.length; i++) {
      await store.toggleFavorite(
        snapshotFromDrama(
          mockFavorites[i],
          lastWatchAt: now - i * Duration.millisecondsPerHour,
        ),
      );
    }
  }
}
