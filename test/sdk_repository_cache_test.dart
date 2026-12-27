import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:openhongguo/openhongguo.dart';

import 'package:apexduanju/data/repository/sdk_repositories.dart';
import 'package:apexduanju/data/remote/openhongguo_service.dart';
import 'package:apexduanju/models/drama.dart';
import 'package:apexduanju/models/playback.dart';
import 'package:apexduanju/models/series_detail.dart';
import 'package:apexduanju/services/runtime_config.dart';

/// Pengganti client SDK yang bisa diprogram: hanya mengimplementasikan metode yang akan dipanggil repository, dan menghitung jumlah panggilan.
class _FakeClient implements OpenhongguoClient {
  /// Hasil yang dikembalikan setiap kali penguraian; setelah panjangnya habis, ulangi yang terakhir.
  final List<Future<PlaybackResult> Function()> resolveSteps =
      <Future<PlaybackResult> Function()>[];
  bool seasonsFail = false;

  int episodesCalls = 0;
  bool episodesFail = false;
  bool episodesEmpty = false;
  int resolveCalls = 0;
  final List<String> resolveIds = <String>[];
  final List<String> resolveChannels = <String>[];

  final List<Future<Series> Function()> seriesSteps =
      <Future<Series> Function()>[];
  int seriesCalls = 0;

  int seasonsCalls = 0;
  final Set<String> seasonsIds = <String>{};

  int searchCalls = 0;
  String searchQuery = '';


  @override
  Future<PlaybackResult> resolvePlayback(String episodeId, {String channel = ''}) {
    resolveCalls++;
    resolveIds.add(episodeId);
    resolveChannels.add(channel);
    final Future<PlaybackResult> Function() step =
        resolveSteps[(resolveCalls - 1).clamp(0, resolveSteps.length - 1)];
    return step();
  }

  @override
  Future<Series> getSeries(String seriesId) {
    seriesCalls++;
    return seriesSteps[(seriesCalls - 1).clamp(0, seriesSteps.length - 1)]();
  }

  @override
  Future<Recommend> seriesRecommend(String seriesId) async => recommend;

  /// Nilai kembalian dari API rekomendasi; defaultnya kosong, kasus yang sudah ada tidak terpengaruh.
  Recommend recommend = const Recommend();

  int discoverCalls = 0;
  final List<String> discoverChannels = <String>[];

  /// Jumlah halaman dan jumlah item per halaman yang dikembalikan setiap channel; ID item berbentuk `channel-halaman-urutan`.
  int discoverPageCount = 1;
  int discoverItemsPerPage = 10;

  @override
  Future<PagedResult<SeriesSummary>> discover([
    DiscoverOptions options = const DiscoverOptions(),
  ]) async {
    discoverCalls++;
    final String channel = options.channel ?? '推荐';
    discoverChannels.add(channel);
    final int page = int.tryParse(options.cursor ?? '') ?? 0;
    final bool hasMore = page + 1 < discoverPageCount;
    return PagedResult<SeriesSummary>(
      items: <SeriesSummary>[
        for (int i = 0; i < discoverItemsPerPage; i++)
          SeriesSummary(
            id: '$channel-$page-$i',
            title: '$channel 第$page页 第$i部',
            episodeCount: 20,
          ),
      ],
      cursor: hasMore ? '${page + 1}' : '',
      hasMore: hasMore,
    );
  }

  @override
  Future<Album> seasons(String seriesId) async {
    seasonsCalls++;
    if (seasonsFail) {
      throw OpenhongguoException(ErrorCode.transport, '网络抖动');
    }
    seasonsIds.add(seriesId);
    return Album(seasonCount: seasonsCountForAll);
  }

  int seasonsCountForAll = 1;

  @override
  Future<List<SeriesDetail>> getSeriesBatch(List<String> seriesIds) async =>
      <SeriesDetail>[
        for (final String id in seriesIds)
          SeriesDetail(series: Series(id: id, title: '测试剧', isMultiSeason: true)),
      ];

  @override
  Future<PagedResult<SeriesSummary>> search(
    String query, [
    SearchOptions options = const SearchOptions(),
  ]) async {
    searchCalls++;
    searchQuery = query;
    return PagedResult<SeriesSummary>(
      items: <SeriesSummary>[
        const SeriesSummary(id: 's1', title: '测试剧', episodeCount: 10),
      ],
      cursor: '',
      hasMore: false,
    );
  }

  @override
  Future<PagedResult<Episode>> listEpisodes(
    String seriesId, [
    EpisodeOptions options = const EpisodeOptions(),
  ]) async {
    episodesCalls++;
    if (episodesFail) {
      throw OpenhongguoException(ErrorCode.transport, '网络抖动');
    }
    return PagedResult<Episode>(
      items: List<Episode>.generate(
        episodesEmpty ? 0 : 3,
        (int i) => Episode(id: '$seriesId-ep${i + 1}', number: i + 1),
      ),
      cursor: '',
      hasMore: false,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

class _FakeService implements OpenhongguoService {
  _FakeService(this._client);

  final _FakeClient _client;

  @override
  Future<OpenhongguoClient> client() async => _client;

  @override
  Future<void> resetDevice() async {}

  @override
  Future<void> release() async {}
}

PlaybackResult _result(String url, {int expiresAt = 0}) {
  return PlaybackResult(
    playback: Playback(
      episodeId: '',
      expiresAt: expiresAt,
      streams: <VideoStream>[
        VideoStream(definition: '720p', url: url, height: 720),
      ],
    ),
  );
}

Future<PlaybackResult> _ok(String url, {int expiresAt = 0}) async =>
    _result(url, expiresAt: expiresAt);

Future<PlaybackResult> _fail() async =>
    throw OpenhongguoException(ErrorCode.transport, '网络抖动');

OpenhongguoException _code(String wire) => OpenhongguoException(
      ErrorCode.values.firstWhere((ErrorCode e) => e.wire == wire),
      wire,
    );

const List<Duration> _noBackoff = <Duration>[];

void main() {
  late _FakeClient client;
  late DateTime now;

  /// Repository waktu yang tetap, aturan penundaan diatur ke nol, tes tidak menunggu waktu nyata.
  SdkPlaybackRepository repo({List<Duration>? backoff}) {
    return SdkPlaybackRepository(
      service: _FakeService(client),
      now: () => now,
      resolveBackoff: backoff ?? _noBackoff,
    );
  }

  setUp(() {
    client = _FakeClient();
    now = DateTime.fromMillisecondsSinceEpoch(1_700_000_000_000);
  });

  int nowSeconds() => now.millisecondsSinceEpoch ~/ 1000;

  test('Kanal resolve alamat dikirim ke SDK menurut konfigurasi runtime', () async {
    client.resolveSteps.add(() => _ok('a'));
    final SdkPlaybackRepository r = SdkPlaybackRepository(
      service: _FakeService(client),
      now: () => now,
      resolveBackoff: _noBackoff,
      playbackChannel: () => PlaybackChannel.videoTab,
    );
    await r.resolve('ep1');

    expect(client.resolveChannels, <String>['video_tab']);
  });

  group('Cache resolve pemutaran', () {
    test('Resolve ulang episode yang sama hanya meminta sekali', () async {
      client.resolveSteps.add(() => _ok('a'));
      final SdkPlaybackRepository r = repo();
      final PlaybackBundle first = await r.resolve('ep1');
      final PlaybackBundle second = await r.resolve('ep1');

      expect(client.resolveCalls, 1);
      expect(second, same(first));
    });

    test('Resolve paralel episode yang sama hanya meminta sekali', () async {
      final Completer<void> gate = Completer<void>();
      // Pintu ditunggu oleh resolveSteps closure sendiri.
      client.resolveSteps.add(() async {
        await gate.future;
        return _result('a');
      });
      final SdkPlaybackRepository r = repo();

      final Future<PlaybackBundle> f1 = r.resolve('ep1');
      final Future<PlaybackBundle> f2 = r.resolve('ep1');
      gate.complete();
      final List<PlaybackBundle> results = await Future.wait(
        <Future<PlaybackBundle>>[f1, f2],
      );

      expect(client.resolveCalls, 1);
      expect(results[1], same(results[0]));
    });

    test('Resolve paralel episode berbeda masing-masing meminta sekali', () async {
      client.resolveSteps.add(() => _ok('a'));
      final SdkPlaybackRepository r = repo();

      await Future.wait(<Future<PlaybackBundle>>[
        r.resolve('ep1'),
        r.resolve('ep2'),
      ]);

      expect(client.resolveIds, unorderedEquals(<String>['ep1', 'ep2']));
    });

    test('Permintaan paralel berbagi kegagalan yang sama, dan tidak menyimpan cache kegagalan', () async {
      client.resolveSteps.add(() => _fail());
      client.resolveSteps.add(() => _ok('a'));
      final SdkPlaybackRepository r = repo();

      final List<Object> errors = <Object>[];
      await Future.wait(<Future<PlaybackBundle>>[
        r.resolve('ep1'),
        r.resolve('ep1'),
      ]).catchError((Object e) {
        errors.add(e);
        return <PlaybackBundle>[];
      });
      final PlaybackBundle retry = await r.resolve('ep1');

      expect(errors, hasLength(1));
      expect(client.resolveCalls, 2);
      expect(retry.preferred?.url, 'a');
    });

    test('invalidate hanya membatalkan episode yang ditentukan', () async {
      client.resolveSteps.add(() => _ok('a'));
      client.resolveSteps.add(() => _ok('a'));
      client.resolveSteps.add(() => _ok('b'));
      final SdkPlaybackRepository r = repo();
      await r.resolve('ep1');
      await r.resolve('ep2');

      r.invalidate('ep1');
      final PlaybackBundle ep1 = await r.resolve('ep1');
      final PlaybackBundle ep2 = await r.resolve('ep2');

      expect(ep1.preferred?.url, 'b');
      expect(ep2.preferred?.url, 'a');
      expect(client.resolveCalls, 3);
    });

    test('Batal di tengah resolve: permintaan berikutnya memulai ronde baru, hasil lama tidak ditulis balik ke cache', () async {
      final Completer<void> gate = Completer<void>();
      client.resolveSteps.add(() async {
        await gate.future;
        return _result('stale');
      });
      client.resolveSteps.add(() => _ok('fresh'));
      final SdkPlaybackRepository r = repo();

      final Future<PlaybackBundle> stale = r.resolve('ep1');
      // Biarkan permintaan pertama benar-benar terkirim dan ditunda.
      await Future<void>.delayed(Duration.zero);
      r.invalidate('ep1');
      final PlaybackBundle fresh = await r.resolve('ep1');
      gate.complete();
      await stale;
      final PlaybackBundle again = await r.resolve('ep1');

      expect(fresh.preferred?.url, 'fresh');
      expect(again.preferred?.url, 'fresh');
      expect(client.resolveCalls, 2);
    });

    test('Membatalkan satu episode tidak memengaruhi cache resolve episode lain yang sedang berjalan', () async {
      final Completer<void> gate = Completer<void>();
      client.resolveSteps.add(() async {
        await gate.future;
        return _result('b');
      });
      client.resolveSteps.add(() => _ok('a'));
      client.resolveSteps.add(() => _ok('b2'));
      final SdkPlaybackRepository r = repo();

      final Future<PlaybackBundle> ep2 = r.resolve('ep2');
      await Future<void>.delayed(Duration.zero);
      r.invalidate('ep1');
      await r.resolve('ep1');
      gate.complete();
      await ep2;
      await r.resolve('ep2');

      // ep2 in-progress parsing still written to cache: third call doesn't make new request.
      expect(client.resolveIds, <String>['ep2', 'ep1']);
    });

    test('Saat permintaan lama selesai tidak mencabut permintaan baru yang menggantikannya', () async {
      final Completer<void> gateA = Completer<void>();
      final Completer<void> gateB = Completer<void>();
      client.resolveSteps.add(() async {
        await gateA.future;
        return _result('old');
      });
      client.resolveSteps.add(() async {
        await gateB.future;
        return _result('new');
      });
      client.resolveSteps.add(() => _ok('third'));
      final SdkPlaybackRepository r = repo();

      final Future<PlaybackBundle> old = r.resolve('ep1');
      await Future<void>.delayed(Duration.zero);
      r.invalidate('ep1');
      final Future<PlaybackBundle> fresh = r.resolve('ep1');
      await Future<void>.delayed(Duration.zero);
      // Permintaan lama selesai terlebih dahulu: tidak boleh melepas permintaan baru dari tabel, panggilan ketiga harus digabungkan dengan permintaan baru.
      gateA.complete();
      await old;
      final Future<PlaybackBundle> joiner = r.resolve('ep1');
      gateB.complete();
      await fresh;
      await joiner;

      expect(client.resolveCalls, 2);
      expect((await fresh).preferred?.url, 'new');
    });

    test('Server memberi waktu kedaluwarsa dan sudah lewat: resolve alamat ulang', () async {
      client.resolveSteps.add(() => _ok('old', expiresAt: nowSeconds() + 60));
      client.resolveSteps.add(() => _ok('new'));
      final SdkPlaybackRepository r = repo();
      final PlaybackBundle first = await r.resolve('ep1');

      now = now.add(const Duration(minutes: 5));
      final PlaybackBundle second = await r.resolve('ep1');

      expect(first.preferred?.url, 'old');
      expect(second.preferred?.url, 'new');
      expect(client.resolveCalls, 2);
    });

    test('Kurang dari 30 detik sebelum kedaluwarsa sudah dianggap kedaluwarsa (mulai stream butuh waktu)', () async {
      client.resolveSteps.add(() => _ok('old', expiresAt: nowSeconds() + 60));
      client.resolveSteps.add(() => _ok('new'));
      final SdkPlaybackRepository r = repo();
      await r.resolve('ep1');

      now = now.add(const Duration(seconds: 31));
      final PlaybackBundle second = await r.resolve('ep1');

      expect(second.preferred?.url, 'new');
      expect(client.resolveCalls, 2);
    });

    test('Belum kedaluwarsa terus reuse cache', () async {
      client.resolveSteps.add(() => _ok('a', expiresAt: nowSeconds() + 600));
      final SdkPlaybackRepository r = repo();
      await r.resolve('ep1');

      now = now.add(const Duration(minutes: 5));
      final PlaybackBundle second = await r.resolve('ep1');

      expect(second.preferred?.url, 'a');
      expect(client.resolveCalls, 1);
    });

    test('Server tidak memberi waktu kedaluwarsa: selalu reuse (tidak memakan jatah)', () async {
      client.resolveSteps.add(() => _ok('a'));
      final SdkPlaybackRepository r = repo();
      await r.resolve('ep1');

      now = now.add(const Duration(days: 1));
      final PlaybackBundle second = await r.resolve('ep1');

      expect(second.preferred?.url, 'a');
      expect(client.resolveCalls, 1);
    });

    test('Resolve ulang setelah kedaluwarsa gagal melempar error, tidak fallback ke alamat yang sudah mati', () async {
      client.resolveSteps.add(() => _ok('old', expiresAt: nowSeconds() + 60));
      client.resolveSteps.add(() => _fail());
      final SdkPlaybackRepository r = repo();
      await r.resolve('ep1');
      now = now.add(const Duration(minutes: 5));

      await expectLater(
        r.resolve('ep1'),
        throwsA(isA<ApiException>()),
      );
    });
  });

  group('Cache daftar episode', () {
    test('Menarik daftar drama yang sama berulang hanya meminta sekali', () async {
      final SdkPlaybackRepository r = repo();
      await r.episodes('s1');
      await r.episodes('s1');
      await r.episodes('s1');

      expect(client.episodesCalls, 1);
    });

    test('Menarik daftar drama yang sama secara paralel hanya meminta sekali', () async {
      final SdkPlaybackRepository r = repo();

      await Future.wait(<Future<List<EpisodeInfo>>>[
        r.episodes('s1'),
        r.episodes('s1'),
      ]);

      expect(client.episodesCalls, 1);
    });

    test('Setelah cache kedaluwarsa menarik ulang', () async {
      final SdkPlaybackRepository r = repo();
      await r.episodes('s1');

      now = now.add(const Duration(minutes: 11));
      await r.episodes('s1');

      expect(client.episodesCalls, 2);
    });

    test('Gagal segarkan setelah kedaluwarsa kembali ke daftar lama', () async {
      final SdkPlaybackRepository r = repo();
      await r.episodes('s1');

      client.episodesFail = true;
      now = now.add(const Duration(minutes: 11));
      final List<EpisodeInfo> items = await r.episodes('s1');

      expect(items, hasLength(3));
      expect(client.episodesCalls, 2);
    });

    test('Memakai daftar lama lalu masuk cooldown, tanpa retry satu per satu', () async {
      final SdkPlaybackRepository r = repo();
      await r.episodes('s1');

      client.episodesFail = true;
      now = now.add(const Duration(minutes: 11));
      await r.episodes('s1');
      await r.episodes('s1');
      await r.episodes('s1');

      expect(client.episodesCalls, 2);
    });

    test('Segarkan setelah kedaluwarsa mendapat daftar kosong: memakai daftar lama', () async {
      final SdkPlaybackRepository r = repo();
      await r.episodes('s1');

      client.episodesEmpty = true;
      now = now.add(const Duration(minutes: 11));
      final List<EpisodeInfo> items = await r.episodes('s1');

      expect(items, hasLength(3));
      expect(client.episodesCalls, 2);
    });

    test('Tanpa cache kegagalan menarik tetap melempar error seperti biasa', () async {
      client.episodesFail = true;
      final SdkPlaybackRepository r = repo();

      await expectLater(
        r.episodes('s1'),
        throwsA(isA<ApiException>()),
      );
      expect(client.episodesCalls, 1);
    });
  });

  group('Retry resolve pemutaran', () {
    SdkPlaybackRepository retryRepo() => repo(
          backoff: const <Duration>[Duration.zero, Duration.zero],
        );

    test('Error yang bisa di-retry dulu backoff baru retry, sukses hanya menyimpan satu salinan cache', () async {
      client.resolveSteps.add(() => _fail());
      client.resolveSteps.add(() => _ok('a'));
      final PlaybackBundle bundle = await retryRepo().resolve('ep1');

      expect(client.resolveCalls, 2);
      expect(bundle.preferred?.url, 'a');
    });

    test('Jatah retry habis melempar error terakhir', () async {
      client.resolveSteps.add(() => _fail());
      final SdkPlaybackRepository r = retryRepo();

      await expectLater(
        r.resolve('ep1'),
        throwsA(
          isA<ApiException>().having((ApiException e) => e.code, 'code', 'TRANSPORT'),
        ),
      );
      expect(client.resolveCalls, 3);
    });

    test('Error yang tidak bisa di-retry tidak di-retry', () async {
      client.resolveSteps.add(() async => throw _code('CONTENT_UNAVAILABLE'));
      final SdkPlaybackRepository r = retryRepo();

      await expectLater(r.resolve('ep1'), throwsA(isA<ApiException>()));
      expect(client.resolveCalls, 1);
    });
  });

  group('Cache detail', () {
    test('Permintaan paralel drama yang sama hanya mengirim satu permintaan detail', () async {
      final Completer<void> gate = Completer<void>();
      client.seriesSteps.add(() async {
        await gate.future;
        return const Series(id: 's1', title: '测试剧');
      });
      final SdkCatalogRepository r = SdkCatalogRepository(
        service: _FakeService(client),
      );

      final Future<SeriesDetailData> f1 = r.seriesDetail('s1');
      final Future<SeriesDetailData> f2 = r.seriesDetail('s1');
      gate.complete();
      final List<SeriesDetailData> results = await Future.wait(
        <Future<SeriesDetailData>>[f1, f2],
      );

      expect(client.seriesCalls, 1);
      expect(results[1], same(results[0]));
    });

    test('Permintaan paralel berbagi kegagalan, permintaan setelahnya boleh memulai lagi', () async {
      client.seriesSteps.add(() async => throw _code('TRANSPORT'));
      final SdkCatalogRepository r = SdkCatalogRepository(
        service: _FakeService(client),
      );

      final List<Object> errors = <Object>[];
      await Future.wait(<Future<SeriesDetailData>>[
        r.seriesDetail('s1'),
        r.seriesDetail('s1'),
      ]).catchError((Object e) {
        errors.add(e);
        return <SeriesDetailData>[];
      });
      client.seriesSteps.add(() async => const Series(id: 's1'));
      final SeriesDetailData data = await r.seriesDetail('s1');

      expect(errors, hasLength(1));
      expect(client.seriesCalls, 2);
      expect(data.drama.id, 's1');
    });
  });

  group('Rekomendasi halaman detail', () {
    SdkCatalogRepository catalog({Set<String> watched = const <String>{}}) {
      return SdkCatalogRepository(
        service: _FakeService(client),
        watchedSeriesIds: () => watched,
      );
    }

    /// Interface rekomendasi anonim yang mengembalikan papan peringkat umum: tidak terkait drama saat ini, selalu drama.
    List<SeriesSummary> genericItems() => <SeriesSummary>[
          for (int i = 0; i < 8; i++)
            SeriesSummary(id: 'generic-$i', title: '通用$i', episodeCount: 30),
        ];

    test('Drama pendek: drama berbeda melihat irisan rekomendasi berbeda', () async {
      client.discoverPageCount = 3;
      client.recommend = Recommend(cellTitle: '更多好剧', items: genericItems());
      client.seriesSteps.add(() async => const Series(id: 's1', title: '甲'));
      client.seriesSteps.add(() async => const Series(id: 's2', title: '乙'));
      final SdkCatalogRepository r = catalog();

      final SeriesDetailData first = await r.seriesDetail('s1');
      final SeriesDetailData second = await r.seriesDetail('s2');

      expect(first.recommend, hasLength(10));
      expect(second.recommend, hasLength(10));
      // Drama pendek pergi ke kanal 'drama', bukan membuang nama jenis Cina langsung ke server.
      expect(client.discoverChannels, everyElement('真人剧'));
      expect(
        first.recommend.map((Drama d) => d.id).toList(),
        isNot(equals(second.recommend.map((Drama d) => d.id).toList())),
      );
    });

    test('Drama pendek: hasil drama yang sama stabil, masuk ulang tidak memutar halaman ulang', () async {
      client.discoverPageCount = 3;
      client.recommend = Recommend(cellTitle: '更多好剧', items: genericItems());
      client.seriesSteps.add(() async => const Series(id: 's1'));
      final SdkCatalogRepository r = catalog();

      final SeriesDetailData first = await r.seriesDetail('s1');
      final int callsAfterFirst = client.discoverCalls;
      final SeriesDetailData second = await r.seriesDetail('s1');

      expect(second, same(first));
      expect(client.discoverCalls, callsAfterFirst);
      expect(callsAfterFirst, 3);
    });

    test('Drama pendek: drama yang sudah ditonton tidak masuk slot rekomendasi', () async {
      client.discoverPageCount = 3;
      client.recommend = Recommend(cellTitle: '更多好剧', items: genericItems());
      client.seriesSteps.add(() async => const Series(id: 's1'));
      final Set<String> watched = <String>{
        for (int i = 0; i < 10; i++) '真人剧-0-$i',
        for (int i = 0; i < 5; i++) '真人剧-1-$i',
      };

      final SeriesDetailData data =
          await catalog(watched: watched).seriesDetail('s1');

      expect(data.recommend, hasLength(10));
      expect(
        data.recommend.where((Drama d) => watched.contains(d.id)),
        isEmpty,
      );
    });

    test('Drama animasi: tidak memakai papan generik, hanya kanal setipe', () async {
      client.discoverPageCount = 2;
      client.recommend = Recommend(cellTitle: '更多好剧', items: genericItems());
      client.seriesSteps.add(
        () async => const Series(
          id: 'm1',
          title: '漫剧甲',
          contentType: ContentType(1004),
        ),
      );

      final SeriesDetailData data = await catalog().seriesDetail('m1');

      expect(data.recommendTitle, 'Lainnya · Drama Animasi');
      expect(client.discoverChannels, everyElement('漫剧'));
      expect(data.recommend, hasLength(10));
      expect(
        data.recommend.any((Drama d) => d.id.startsWith('generic-')),
        isFalse,
      );
    });

    test('Serial TV: tanpa kanal setipe, area rekomendasi disembunyikan', () async {
      client.recommend = Recommend(cellTitle: '更多好剧', items: genericItems());
      client.seriesSteps.add(
        () async => const Series(
          id: 't1',
          title: '电视剧甲',
          contentType: ContentType(6),
        ),
      );

      final SeriesDetailData data = await catalog().seriesDetail('t1');

      expect(data.recommend, isEmpty);
      expect(data.recommendTitle, isEmpty);
      expect(client.discoverCalls, 0);
    });

    test('Tipe sama membuka dua drama berturut, pool kandidat hanya berputar sekali', () async {
      client.discoverPageCount = 3;
      client.seriesSteps.add(() async => const Series(id: 's1'));
      client.seriesSteps.add(() async => const Series(id: 's2'));
      final SdkCatalogRepository r = catalog();

      await r.seriesDetail('s1');
      final int callsAfterFirst = client.discoverCalls;
      await r.seriesDetail('s2');

      expect(callsAfterFirst, 3);
      expect(client.discoverCalls, callsAfterFirst);
    });
  });

  group('Deteksi jumlah musim pencarian', () {
    Future<void> search(SdkCatalogRepository r) async {
      await r.searchPage('测试剧');
    }

    test('Multi-musim: setelah probe sekali reuse cache', () async {
      client.seasonsCountForAll = 3;
      final SdkCatalogRepository r = SdkCatalogRepository(
        service: _FakeService(client),
      );

      await search(r);
      await search(r);

      expect(client.seasonsCalls, 1);
    });

    test('Satu musim: sama diingat, tanpa probe ulang', () async {
      client.seasonsCountForAll = 1;
      final SdkCatalogRepository r = SdkCatalogRepository(
        service: _FakeService(client),
      );

      await search(r);
      await search(r);

      expect(client.seasonsCalls, 1);
    });

    test('Musim kembali 0: tidak mem-probe ulang selama cooldown, mem-probe ulang setelah cooldown berakhir', () async {
      client.seasonsCountForAll = 0;
      final SdkCatalogRepository r = SdkCatalogRepository(
        service: _FakeService(client),
        now: () => now,
      );

      await search(r);
      await search(r);
      expect(client.seasonsCalls, 1);

      now = now.add(const Duration(minutes: 11));
      await search(r);

      expect(client.seasonsCalls, 2);
    });

    test('Probe gagal: mem-probe ulang setelah cooldown berakhir', () async {
      client.seasonsFail = true;
      final SdkCatalogRepository r = SdkCatalogRepository(
        service: _FakeService(client),
        now: () => now,
      );

      await search(r);
      await search(r);
      now = now.add(const Duration(minutes: 11));
      await search(r);

      expect(client.seasonsCalls, 2);
    });

    test('Probe gagal: tidak mem-probe ulang selama cooldown', () async {
      client.seasonsFail = true;
      final SdkCatalogRepository r = SdkCatalogRepository(
        service: _FakeService(client),
      );

      await search(r);
      await search(r);
      await search(r);

      expect(client.seasonsCalls, 1);
    });
  });
}
