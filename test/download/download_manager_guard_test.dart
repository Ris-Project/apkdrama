import 'package:apexduanju/data/mock_data.dart';
import 'package:apexduanju/data/repository/repositories.dart';
import 'package:apexduanju/models/danmaku_cue.dart';
import 'package:apexduanju/models/playback.dart';
import 'package:apexduanju/providers/data_providers.dart';
import 'package:apexduanju/providers/download_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// Repo palsu pencatat jumlah resolve: tugas dengan nomor tidak patuh seharusnya tidak sampai langkah resolve alamat.
class _SpyRepository implements PlaybackRepository {
  int resolves = 0;

  @override
  Future<PlaybackBundle> resolve(String episodeId) {
    resolves++;
    throw StateError('不应取址');
  }

  // implements tidak mewarisi implementasi default, metode dengan tubuh di interface juga harus ditulis ulang.
  @override
  Future<PlaybackBundle> resolveForPlayback(String episodeId) =>
      resolve(episodeId);

  @override
  Future<List<EpisodeInfo>> episodes(String seriesId) async => const <EpisodeInfo>[];

  @override
  void invalidate(String episodeId) {}

  @override
  Future<List<DanmakuCue>> danmaku(String seriesId, String episodeId) async =>
      const <DanmakuCue>[];
}

/// dalam antrean tidak ada tugas yang mengantre / berjalan.
Future<void> _settle(DownloadManager manager) async {
  for (int i = 0; i < 50; i++) {
    final bool busy = manager.queue.value.any(
      (DownloadQueueItem item) =>
          item.status == DownloadQueueStatus.queued ||
          item.status == DownloadQueueStatus.running,
    );
    if (!busy) {
      return;
    }
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  late _SpyRepository spy;
  late DownloadManager manager;

  setUp(() {
    spy = _SpyRepository();
    final ProviderContainer container = ProviderContainer(
      overrides: [playbackRepositoryProvider.overrideWithValue(spy)],
    );
    addTearDown(container.dispose);
    manager = container.read(downloadManagerProvider);
  });

  test('Nomor episode mengandung pemisah path: tugas langsung gagal dengan sebab yang terbaca, tanpa resolve alamat', () async {
    manager.enqueue(
      mockHero,
      const EpisodeInfo(
        id: '../escape',
        seriesId: '7345235185234561027',
        number: 1,
        title: '第一集',
        playable: true,
      ),
    );
    await _settle(manager);
    expect(spy.resolves, 0);
    final DownloadQueueItem item = manager.queue.value.single;
    expect(item.status, DownloadQueueStatus.failed);
    expect(item.error, 'Nomor episode ini tidak wajar, unduhan belum didukung');
  });

  test('Nomor musim mengandung ..: sama-sama gagal sebelum resolve alamat', () async {
    manager.enqueue(
      mockHero,
      const EpisodeInfo(
        id: '7345235185234561029',
        seriesId: '../..',
        number: 1,
        title: '第一集',
        playable: true,
      ),
    );
    await _settle(manager);
    expect(spy.resolves, 0);
    expect(manager.queue.value.single.status, DownloadQueueStatus.failed);
  });
}
