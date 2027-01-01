import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:openhongguo/openhongguo.dart';

import '../../models/catalog.dart';
import '../../models/danmaku_cue.dart';
import '../../models/drama.dart';
import '../../models/playback.dart';
import '../../models/search_results.dart';
import '../../models/series_detail.dart';
import '../../services/net_diagnostics.dart';
import '../../utils/zh_ui.dart';
import '../../services/runtime_config.dart';
import '../mappers.dart';
import '../rank_mapper.dart';
import '../recommend_rotation.dart';
import '../remote/openhongguo_service.dart';
import 'repositories.dart';

/// Pembungkus panggilan SDK yang dipakai dua repo bersama: ambil client, eksekusi, saat gagal diterjemahkan dan dicatat ke log diagnostik.
///
/// Hasil resolve harus dilaporkan ke circuit breaker layanan tanda tangan: sukses berarti layanan tanda tangan pulih (reset cooldown),
/// Ditolak server berarti jalur tanda tangan bawaan juga buntu (persingkat cooldown, secepatnya kembali probe).
Future<T> _guardSdk<T>(
  OpenhongguoService service,
  NetOp op,
  Future<T> Function(OpenhongguoClient client) run,
) async {
  final Stopwatch stopwatch = Stopwatch()..start();
  try {
    final OpenhongguoClient client = await service.client();
    final T result = await run(client);
    if (op == NetOp.resolve) {
      OpenhongguoService.noteResolveSucceeded(client);
    }
    return result;
  } catch (error) {
    final ApiException translated =
        OpenhongguoService.translate(error, elapsed: stopwatch.elapsed);
    if (op == NetOp.resolve && translated.code == 'ANONYMOUS_LIMITED') {
      OpenhongguoService.noteResolveRejected();
    }
    recordNetError(op: op, error: translated);
    throw translated;
  }
}

/// Implementasi berbasis SDK sisi buah.
class SdkCatalogRepository implements CatalogRepository {
  SdkCatalogRepository({
    OpenhongguoService? service,
    DateTime Function()? now,
    Set<String> Function()? watchedSeriesIds,
  })  : _service = service ?? OpenhongguoService.instance,
        _now = now ?? DateTime.now,
        _watchedSource = watchedSeriesIds;

  final OpenhongguoService _service;

  /// Sumber waktu yang digunakan untuk pendingin deteksi jumlah musim; dapat disuntik untuk memudahkan pengujian.
  final DateTime Function() _now;

  /// ID drama di riwayat tonton; area rekomendasi mengatur drama yang sudah ditonton ke bagian akhir berdasarkan ini.
  /// Lapisan data tidak bergantung langsung pada Riverpod, provider menyuntikkan cara membaca.
  final Set<String> Function()? _watchedSource;

  Set<String> get _watched => _watchedSource?.call() ?? const <String>{};

  /// [op] untuk log diagnostik: saat permintaan SDK gagal, catat kategori operasi dan kode error.
  Future<T> _guard<T>(
    NetOp op,
    Future<T> Function(OpenhongguoClient client) run,
  ) async {
    return _guardSdk<T>(_service, op, run);
  }

  @override
  Future<DramaPage> discoverFeed(String channelLabel, {String cursor = ''}) {
    final String? channel = kDiscoverChannels[channelLabel];
    if (channel == null) {
      throw UnsupportedError('Channel"$channelLabel" belum tersambung ke SDK');
    }
    return _guard<DramaPage>(NetOp.discover, (OpenhongguoClient client) async {
      final PagedResult<SeriesSummary> page = await client.discover(
        DiscoverOptions(
          channel: channel,
          cursor: cursor.isEmpty ? null : cursor,
        ),
      );
      debugPrint(
        '[discover:$channelLabel${cursor.isEmpty ? '' : ':cursor'}] '
        '${page.items.length} judul: '
        '${page.items.take(5).map((SeriesSummary s) => s.title).join(' / ')}',
      );
      return DramaPage(
        items: <Drama>[
          for (final SeriesSummary item in page.items)
            dramaFromSummary(item, kind: channelLabel),
        ],
        cursor: page.cursor,
        hasMore: page.hasMore && page.cursor.isNotEmpty,
      );
    });
  }



  @override
  Future<SearchPage> searchPage(
    String query, {
    String cursor = '',
    int pageSize = 20,
  }) {
    return _guard<SearchPage>(NetOp.search, (OpenhongguoClient client) async {
      final PagedResult<SeriesSummary> page = await client.search(
        query,
        SearchOptions(
          cursor: cursor.isEmpty ? null : cursor,
          pageSize: pageSize,
        ),
      );
      // Halaman pencarian resmi akan mencampurkan posting / video UGC (episodeCount adalah 0), mereka bukan episode,
      // Membuka detail akan mengembalikan kode 101000 content_gone. Hasil pencarian hanya menyertakan entri yang memiliki episode.
      final List<SeriesSummary> dramas = <SeriesSummary>[
        for (final SeriesSummary item in page.items)
          if (item.episodeCount > 0) item,
      ];
      final Map<String, SeriesDetail> details = await _searchDetails(
        client,
        dramas,
      );
      await _primeSeasonCounts(client, dramas, details, query);
      return SearchPage(
        items: <Drama>[
          for (final SeriesSummary item in dramas)
            dramaFromSummary(
              item,
              // Ringkasan pencarian tidak menyertakan tipe; dalam batch detail ada content_type,
              // Film / drama animasi dapat ditandai dengan benar di halaman hasil, tidak perlu menunggu untuk masuk ke detail.
              kind: kindForContentType(
                details[item.id]?.series?.contentType.value ?? 0,
              ),
              coverUrl: details[item.id]?.series?.coverUrl,
              seasonCount: _seasonCountFor(item.id, details[item.id]),
              isMultiSeason:
                  details[item.id]?.series?.isMultiSeason ?? false,
            ),
        ],
        cursor: page.cursor,
        hasMore: page.hasMore && page.cursor.isNotEmpty,
      );
    });
  }

  /// Jumlah musim di-cache berdasarkan ID koleksi: musim berbeda dari koleksi yang sama dan pencarian duplikat hanya akan di-query sekali.
  /// Musim tunggal (0) juga ditulis, jika tidak setiap pencarian akan mendeteksi ulang.
  final Map<String, int> _seasonCountCache = <String, int>{};

  /// Deteksi koleksi yang gagal dan waktu kegagalannya; tidak mencoba lagi dalam periode pending, diizinkan untuk mendeteksi sekali lagi setelah kedaluwarsa.
  final Map<String, DateTime> _seasonProbeFailedAt = <String, DateTime>{};
  static const Duration _seasonProbeRetryAfter = Duration(minutes: 10);

  /// Maksimal berapa musim drama yang bisa ditambah per halaman. seasons() meminta lebih dari sekali, dan perangkat anonim
  /// kuota direktori terbatas, tidak bisa memeriksa setiap hasil.
  static const int _seasonCountProbeLimit = 3;

  /// API pencarian tidak mengembalikan cover dan penanda musim ganda (ParseSearch SDK hanya memetakan
  /// id/judul/sinopsis/jumlah episode), merender langsung akan menghasilkan blok gradien penuh layar, sulit melihat apakah ada beberapa musim.
  /// Di sini menggunakan getSeriesBatch sekali untuk melengkapi secara batch; saat gagal, tetap tanpa sampul, tidak memengaruhi hasilnya.
  static Future<Map<String, SeriesDetail>> _searchDetails(
    OpenhongguoClient client,
    List<SeriesSummary> items,
  ) async {
    final List<String> ids = <String>[
      for (final SeriesSummary item in items)
        if (item.id.isNotEmpty) item.id,
    ];
    if (ids.isEmpty) {
      return const <String, SeriesDetail>{};
    }
    try {
      final List<SeriesDetail> details = await client.getSeriesBatch(ids);
      return <String, SeriesDetail>{
        for (final SeriesDetail detail in details)
          if (detail.series != null && detail.series!.id.isNotEmpty)
            detail.series!.id: detail,
      };
    } catch (_) {
      return const <String, SeriesDetail>{};
    }
  }

  /// Untuk hasil 'judul cocok persis dan merupakan multi-musim', tambahkan total musim untuk ditampilkan di kartu sebagai 'Total N Musim'.
  /// Hanya deteksi beberapa seri pertama: versi produksi berbeda dengan nama sama akan masing-masing memiliki jumlah musimnya.
  Future<void> _primeSeasonCounts(
    OpenhongguoClient client,
    List<SeriesSummary> items,
    Map<String, SeriesDetail> details,
    String query,
  ) async {
    final List<String> candidates = <String>[
      for (final SeriesSummary item in items)
        if (titleMatchesQuery(item.title, query) &&
            (details[item.id]?.series?.isMultiSeason ?? false) &&
            _needsSeasonProbe(item.id, details[item.id]))
          item.id,
    ].take(_seasonCountProbeLimit).toList();
    await Future.wait<void>(<Future<void>>[
      for (final String id in candidates) _probeSeasonCount(client, id, details[id]),
    ]);
  }

  bool _needsSeasonProbe(String seriesId, SeriesDetail? detail) {
    final String key = _seasonKey(seriesId, detail);
    if (_seasonCountCache.containsKey(key)) {
      return false;
    }
    final DateTime? failedAt = _seasonProbeFailedAt[key];
    if (failedAt == null) {
      return true;
    }
    if (_now().difference(failedAt) < _seasonProbeRetryAfter) {
      return false;
    }
    _seasonProbeFailedAt.remove(key);
    return true;
  }

  Future<void> _probeSeasonCount(
    OpenhongguoClient client,
    String seriesId,
    SeriesDetail? detail,
  ) async {
    try {
      final Album album = await client.seasons(seriesId);
      final int count = album.seasonCount > 0
          ? album.seasonCount
          : album.seasons.length;
      final String key = _seasonKey(seriesId, detail);
      if (count > 0) {
        _seasonCountCache[key] = count;
      } else {
        // Ketemu tapi satu musim tidak ada: kebanyakan karena fluktuasi server, anggap gagal (cooldown lalu cek lagi),
        // Kalau tidak, 0 akan diingat permanen, kartu tidak akan menampilkan jumlah musim lagi.
        _seasonProbeFailedAt[key] = _now();
      }
    } catch (_) {
      // Gagal pada API musim tidak mempengaruhi hasil pencarian itu sendiri, cukup jangan tampilkan jumlah musim di kartu;
      // Hanya catat waktu kegagalan, jangan ulangi deteksi selama periode pendinginan.
      _seasonProbeFailedAt[_seasonKey(seriesId, detail)] = _now();
    }
  }

  String _seasonKey(String seriesId, SeriesDetail? detail) {
    final String albumId = detail?.series?.relatedAlbumId ?? '';
    return albumId.isEmpty ? seriesId : albumId;
  }

  int _seasonCountFor(String seriesId, SeriesDetail? detail) =>
      _seasonCountCache[_seasonKey(seriesId, detail)] ?? 0;

  @override
  Future<List<String>> suggest(String prefix) {
    return _guard<List<String>>(NetOp.suggest, (OpenhongguoClient client) async {
      final List<Suggestion> items = await client.suggest(prefix);
      return <String>[
        for (final Suggestion s in items) s.text.isEmpty ? s.keyword : s.text,
      ];
    });
  }

  @override
  Future<SearchHome> searchHome() {
    return _guard<SearchHome>(NetOp.searchHome, (OpenhongguoClient client) async {
      final HotSearch hot = await client.hotSearch();
      return SearchHome(
        guesses: <SearchCandidate>[
          for (final HotItem item in hot.guesses)
            SearchCandidate(
              text: item.title,
              seriesId: item.seriesId,
              coverUrl: item.coverUrl,
              episodeCount: item.episodeCount,
            ),
        ],
        hotBoard: <SearchCandidate>[
          if (hot.boards.isNotEmpty)
            for (final HotItem item in hot.boards.first.items)
              SearchCandidate(
                text: item.title,
                seriesId: item.seriesId,
                coverUrl: item.coverUrl,
                episodeCount: item.episodeCount,
                score: item.searchScore,
              ),
        ],
      );
    });
  }

  @override
  Future<List<Drama>> categorySeries(String categoryId) {
    return _guard<List<Drama>>(NetOp.category,
        (OpenhongguoClient client) async {
      final CategoryPage page = await client.categoryLanding(categoryId);
      return <Drama>[
        for (final SeriesSummary item in page.items) dramaFromSummary(item),
      ];
    });
  }

  @override
  Future<DramaPage> filter({
    Map<String, List<String>>? selections,
    String cursor = '',
  }) {
    return _guard<DramaPage>(NetOp.filter, (OpenhongguoClient client) async {
      final ShortFilterPage page;
      try {
        page = await client.shortFilter(
          ShortFilterQuery(
            selections: selections,
            cursor: cursor.isEmpty ? null : cursor,
          ),
        );
      } on Object catch (error) {
        final ApiException translated = OpenhongguoService.translate(error);
        // SDK juga melaporkan '0 item di layar pertama' sebagai CONTENT_UNAVAILABLE; filter yang tidak terjadi adalah
        // Hasil normal (juga terjadi salah id scene lama), tampilkan halaman kosong ke UI
        // Tampilkan state kosong, tidak boleh dianggap jaringer error agar user tidak retry berulang kali.
        if (translated.code == 'CONTENT_UNAVAILABLE') {
          recordEmptyPage(NetOp.filter);
          return const DramaPage(items: <Drama>[]);
        }
        rethrow;
      }
      return DramaPage(
        items: <Drama>[
          for (final SeriesSummary item in page.items) dramaFromSummary(item),
        ],
        cursor: page.cursor,
        hasMore: page.hasMore && page.cursor.isNotEmpty,
      );
    });
  }

  @override
  Future<List<FilterGroupData>> filterPanel({String genre = ''}) {
    return _guard<List<FilterGroupData>>(NetOp.filterPanel,
        (OpenhongguoClient client) async {
      // Panel berbeda untuk setiap scene: default / comic_series / ai_series,
      // Tetapkan id masing-masing menjadi satu set, tidak boleh berbagi panel yang sama.
      final List<FilterRow> rows = await client.shortFilterPanel(genre);
      return <FilterGroupData>[
        for (final FilterRow row in rows)
          FilterGroupData(
            key: row.key,
            name: row.name,
            options: <(String, String)>[
              for (final FilterOption option in row.options)
                (option.name, option.value),
            ],
          ),
      ];
    });
  }

  /// Cache agregasi detail: gunakan kembali saat masuk drama yang sama berulang kali, untuk menghindari konsumsi kuota direktori anonim,
  /// Juga hindari konten berbeda muncul di setiap refresh area rekomendasi. Setelah kedaluwarsa, ambil ulang, gagal kembali ke data lama.
  static const Duration _detailCacheTtl = Duration(minutes: 10);
  static const int _detailCacheLimit = 40;

  /// Jumlah maksimal halaman yang bisa dibalik di kandidat rekomendasi: satu halaman sekitar sepuluh item, tiga halaman cukup untuk berbagai drama dengan window berbeda,
  /// Tetapi tidak sampai menghabiskan kuota direktori anonim sekaligus; hasil di-cache per jenis selama 10 menit.
  static const int _recommendPoolPages = 3;

  /// Jumlah item yang ditampilkan sekaligus di area rekomendasi (daftar horizontal, sekitar empat per layar).
  static const int _recommendCount = 10;
  final Map<String, _CachedDetail> _detailCache = <String, _CachedDetail>{};

  /// Permintaan detail yang sedang berlangsung: Pemanggilan konkurens untuk drama yang sama akan menggunakan ulang Future yang sama.
  /// Jangan mengonsumsi kuota direktori masing-masing.
  final Map<String, Future<SeriesDetailData>> _detailInFlight =
      <String, Future<SeriesDetailData>>{};
  final Map<String, _CachedFeed> _kindFeedCache = <String, _CachedFeed>{};

  @override
  Future<SeriesDetailData> seriesDetail(String seriesId) {
    final _CachedDetail? cached = _detailCache[seriesId];
    if (cached != null && cached.isFresh) {
      return Future<SeriesDetailData>.value(cached.data);
    }
    return _detailInFlight[seriesId] ??= _dedupe(
      _detailInFlight,
      seriesId,
      () => _fetchDetail(seriesId),
    );
  }

  Future<SeriesDetailData> _fetchDetail(String seriesId) async {
    final _CachedDetail? cached = _detailCache[seriesId];
    try {
      final SeriesDetailData data = await _guard<SeriesDetailData>(NetOp.detail,
          (OpenhongguoClient client) async {
        // ambil detail dulu untuk menentukan tipe; rekomendasi, multi musim, channel sejenis dikirim paralel,
        // tidak lagi menunggu ketiga request selesai untuk menampilkan rekomendasi.
        final Series series = await client.getSeries(seriesId);
        final String kind = kindForContentType(series.contentType.value);
        final Future<Recommend> recommendFuture = client.seriesRecommend(
          seriesId,
        );
        final Future<Album> albumFuture = client
            .seasons(seriesId)
            .catchError((Object _) => Album());
        final Future<List<Drama>> poolFuture = _recommendPool(client, kind);
        final Recommend recommend = await recommendFuture;
        final Album album = await albumFuture;
        final List<Drama> pool = await poolFuture;
        final _Recommendation recommendation = _recommendationFor(
          series: series,
          recommend: recommend,
          kind: kind,
          pool: pool,
          watched: _watched,
        );
        debugPrint(
          '[recommend:$seriesId] kind=$kind pool=${pool.length} '
          'title=${recommendation.title} n=${recommendation.items.length} '
          '${recommendation.items.take(3).map((Drama d) => d.title).join(' / ')}',
        );
        return SeriesDetailData(
          drama: dramaFromSeries(series, kind: kind),
          seasons: <SeasonInfo>[
            for (final Season season in album.seasons)
              SeasonInfo(
                seriesId: season.seriesId,
                // Judul musim bawaan server (mis. 第一季) dikonversi lokal ke
                // 'Musim N' tanpa jaringan supaya tidak ada teks China di UI.
                title: episodeUi(season.title),
                index: season.index,
                episodeCount: season.episodeCount,
              ),
          ],
          recommend: recommendation.items,
          recommendTitle: recommendation.title,
          isMultiSeason: series.isMultiSeason,
          relatedAlbumId: series.relatedAlbumId,
          payType: series.payType.value,
        );
      });
      _rememberDetail(seriesId, data);
      return data;
    } catch (_) {
      if (cached != null) {
        return cached.data;
      }
      rethrow;
    }
  }

  void _rememberDetail(String seriesId, SeriesDetailData data) {
    _detailCache[seriesId] = _CachedDetail(data);
    if (_detailCache.length <= _detailCacheLimit) {
      return;
    }
    // Melebihi batas: yang dihapus adalah yang tertua, menghindari pertumbuhan tak terbatas sesi panjang.
    String? oldestKey;
    DateTime? oldestAt;
    for (final MapEntry<String, _CachedDetail> entry in _detailCache.entries) {
      if (oldestAt == null || entry.value.at.isBefore(oldestAt)) {
        oldestAt = entry.value.at;
        oldestKey = entry.key;
      }
    }
    if (oldestKey != null) {
      _detailCache.remove(oldestKey);
    }
  }

  /// Kandidat rekomendasi: hasil dari beberapa halaman yang dibalik di saluran tipe yang sama.
  /// Semakin besar pool, semakin berbeda drama yang berputar; cache berdasarkan jenis untuk menyebar biaya kuota permintaan multi halaman.
  Future<List<Drama>> _recommendPool(OpenhongguoClient client, String kind) async {
    // Nama saluran harus melalui tabel pemetaan: drama pendek sesuai dengan saluran 'drama', langsung mengirimkan nama jenis Teks layanan tidak dikenal.
    final String? channel = kDiscoverChannels[kind];
    if (channel == null) {
      return const <Drama>[];
    }
    final _CachedFeed? cached = _kindFeedCache[kind];
    if (cached != null && cached.isFresh) {
      return cached.items;
    }
    final List<Drama> pool = <Drama>[];
    String cursor = '';
    for (int page = 0; page < _recommendPoolPages; page++) {
      try {
        final PagedResult<SeriesSummary> result = await client.discover(
          DiscoverOptions(
            channel: channel,
            cursor: cursor.isEmpty ? null : cursor,
          ),
        );
        for (final SeriesSummary item in result.items) {
          if (item.id.isEmpty || item.episodeCount <= 0) {
            continue;
          }
          pool.add(dramaFromSummary(item, kind: kind));
        }
        if (!result.hasMore || result.cursor.isEmpty) {
          break;
        }
        cursor = result.cursor;
      } catch (_) {
        // Jika gagal memuat halaman, gunakan bagian yang sudah ada, tidak fallback ke seluruh rekomendasi.
        break;
      }
    }
    if (pool.isEmpty) {
      return cached?.items ?? const <Drama>[];
    }
    _kindFeedCache[kind] = _CachedFeed(pool);
    return pool;
  }

  /// Satukan penanganan rekomendasi di halaman detail: API anonim selalu mengembalikan 'drama lainnya' (tidak terkait drama saat ini,
  /// Dan selalu drama, di sini gabungkan peringkat umum (hanya drama pendek yang bisa dipercaya) dengan pool kanal lalu putar bergantian,
  /// Let different dramas get different groups, prioritize same genre and exclude watched ones.
  static _Recommendation _recommendationFor({
    required Series series,
    required Recommend recommend,
    required String kind,
    required List<Drama> pool,
    required Set<String> watched,
  }) {
    final String cellTitle = recommend.cellTitle.trim();
    final List<Drama> generic = <Drama>[
      for (final SeriesSummary item in recommend.items)
        if (item.id.isNotEmpty && item.id != series.id)
          dramaFromSummary(item),
    ];
    if (cellTitle != '更多好剧') {
      return _Recommendation(
        title: cellTitle.isEmpty ? 'Rekomendasi Terkait' : zhUi(cellTitle),
        items: generic,
      );
    }
    // Untuk drama pendek, tidak percaya pada papan peringkat umum (itu untuk drama semua), hanya gunakan pool saluran sejenis,
    // Jika tidak didapat, sembunyikan area rekomendasi untuk menghindari drama animasi dengan satu baris drama di bawahnya.
    final List<Drama> source = kind == '短剧'
        ? <Drama>[...generic, ...pool]
        : pool;
    final List<Drama> candidates = <Drama>[];
    final Set<String> seen = <String>{};
    for (final Drama item in source) {
      if (item.id == series.id || !seen.add(item.id)) {
        continue;
      }
      candidates.add(item);
    }
    if (candidates.isEmpty) {
      return kind == '短剧'
          ? _Recommendation(title: zhUi(cellTitle), items: generic)
          : const _Recommendation(title: '', items: <Drama>[]);
    }
    return _Recommendation(
      title: kind == '短剧' ? zhUi(cellTitle) : 'Lainnya · ${zhUi(kind)}',
      items: _rotationSlice(
        candidates,
        seed: series.id,
        category: series.category,
        watched: watched,
      ),
    );
  }

  /// Ring buffer di-hash stabil dari id drama saat ini: drama berbeda melihat jendela berbeda,
  /// Hasil untuk drama yang sama stabil (tidak berubah selama periode cache detail).
  static List<Drama> _rotationSlice(
    List<Drama> pool, {
    required String seed,
    required String category,
    required Set<String> watched,
  }) {
    final List<Drama> ordered = rotateFrom(pool, seed);
    final List<Drama> fresh = <Drama>[
      for (final Drama item in ordered)
        if (!watched.contains(item.id)) item,
    ];
    // Jika yang sudah ditonton kurang dari satu layar, tambahkan yang sudah ditonton di akhir dengan urutan yang sama untuk mencegah slot rekomendasi menjadi lebih pendek.
    final List<Drama> picked = <Drama>[
      ...fresh,
      if (fresh.length < _recommendCount)
        for (final Drama item in ordered)
          if (watched.contains(item.id)) item,
    ].take(_recommendCount).toList(growable: false);
    final String target = category.trim();
    if (target.isEmpty) {
      return picked;
    }
    return <Drama>[
      for (final Drama item in picked)
        if (item.category == target) item,
      for (final Drama item in picked)
        if (item.category != target) item,
    ];
  }

  @override
  Future<List<Drama>> newReleases({String? date}) {
    return _guard<List<Drama>>(NetOp.newReleases,
        (OpenhongguoClient client) async {
      final NewReleasePage page = await client.newReleases(
        NewReleaseQuery(date: date),
      );
      return <Drama>[
        for (final NewRelease item in page.items)
          Drama(
            id: item.seriesId,
            title: item.title,
            kind: '短剧',
            category:
                item.categories.isNotEmpty ? item.categories.first : '短剧',
            tags: item.categories,
            episodes: item.episodeCount,
            rating: 0,
            viewers: '',
            description: item.description,
            coverColors: paletteFor(item.seriesId + item.title),
            coverUrl: item.coverUrl,
            episodeTitles: const <String>[],
            badge: publishBadge(item.publishAt),
          ),
      ];
    });
  }
}

/// Papan peringkat: papan drama pendek (contents/boards menyediakan Tab, items menyediakan entri).
class SdkRankRepository implements RankRepository {
  SdkRankRepository({OpenhongguoService? service})
      : _service = service ?? OpenhongguoService.instance;

  final OpenhongguoService _service;

  @override
  Future<RankPage> rankPage({String? contentId, String? boardId}) async {
    try {
      final OpenhongguoClient client = await _service.client();
      final ShortRanking ranking = await client.shortRank(
        ShortRankQuery(content: contentId, board: boardId),
      );
      // Pemetaan dua level direktori ke baris aktor ada di data/rank_mapper.dart, memudahkan testing offline tanpa jaringan.
      return rankPageFromRanking(ranking);
    } catch (error) {
      throw OpenhongguoService.translate(error);
    }
  }
}

/// Resolve pemutaran: hasil di-cache per episode (jatah perangkat anonim terbatas, sama sekali tidak mem-parse ulang).
///
/// Cache hanya memberi jalan dalam dua keadaan: server memberi [PlaybackBundle.expiresAt] dan sudah lewat,
/// atau pemanggil memanggil [invalidate] eksplisit setelah mulai stream gagal. Alamat tanpa waktu kedaluwarsa diperlakukan berlaku lama.
class SdkPlaybackRepository implements PlaybackRepository {
  SdkPlaybackRepository({
    OpenhongguoService? service,
    DateTime Function()? now,
    List<Duration>? resolveBackoff,
    DeviceRotation? rotation,
    PlaybackChannel Function()? playbackChannel,
  })  : _service = service ?? OpenhongguoService.instance,
        _now = now ?? DateTime.now,
        _backoff = resolveBackoff ?? _resolveBackoff,
        // Channel alamat dikontrol dari runtime.json remote, lihat [RuntimeConfig].
        _playbackChannel = playbackChannel ??
            (() => RuntimeConfig.playbackChannel.value),
        // Untuk test dengan custom service, inject juga rotation: defaultnya terikat ke singleton nyata.
        _rotation = rotation ?? OpenhongguoService.rotation();

  final OpenhongguoService _service;
  final DateTime Function() _now;
  final List<Duration> _backoff;
  final DeviceRotation _rotation;
  final PlaybackChannel Function() _playbackChannel;
  final Map<String, PlaybackBundle> _cache = <String, PlaybackBundle>{};

  /// Batas atas item cache: tidak akan tumbuh tak terbatas saat menonton drama berkelanjutan, yang tertua akan dihapus jika melebihi batas.
  static const int _cacheLimit = 128;

  /// Hitung pembatalan per episode: saat [invalidate] episode tertentu, hitungannya bertambah untuk mengidentifikasi 'dimulai sebelum pembatalan'.
  /// hasil parsing. Hanya catat episode yang pernah dibatalkan, jadi tidak bertambah dengan jumlah parsing.
  final Map<String, int> _cacheEpoch = <String, int>{};

  /// Pemrosesan yang sedang berlangsung: Permintaan konkurens untuk satu episode hanya dikirim sekali.
  final Map<String, Future<PlaybackBundle>> _inFlight =
      <String, Future<PlaybackBundle>>{};

  /// Pemulihan di foreground saat berjalan: dipisahkan dari [_inFlight], hindari persaingan untuk hasil yang sama dengan pra-muat di background.
  final Map<String, Future<PlaybackBundle>> _foreground =
      <String, Future<PlaybackBundle>>{};

  /// Berapa lama sebelum kedaluwarsa: membutuhkan waktu untuk membuka stream, alamat yang diambil tepat di tenggang waktu tidak bisa digunakan.
  static const Duration _expiryMargin = Duration(seconds: 30);

  /// Cache daftar episode: pemutar mengambil ulang daftar setiap kali mengganti episode / memulai ulang, sedangkan
  /// listEpisodes adalah interface paginasi (drama 100 episode perlu halaman ganda). Daftar hampir tidak berubah, di-cache per drama untuk sementara waktu;
  /// Gagal refresh karena kadaluarsa: kembali ke daftar lama, tidak mempengaruhi pergantian episode.
  static const Duration _episodesCacheTtl = Duration(minutes: 10);
  static const int _episodesCacheLimit = 20;
  final Map<String, _CachedEpisodes> _episodesCache =
      <String, _CachedEpisodes>{};
  final Map<String, Future<List<EpisodeInfo>>> _episodesInFlight =
      <String, Future<List<EpisodeInfo>>>{};

  /// [op] untuk log diagnostik: saat permintaan SDK gagal, catat kategori operasi dan kode error.
  Future<T> _guard<T>(
    NetOp op,
    Future<T> Function(OpenhongguoClient client) run,
  ) async {
    return _guardSdk<T>(_service, op, run);
  }

  @override
  Future<List<EpisodeInfo>> episodes(String seriesId) {
    final _CachedEpisodes? cached = _episodesCache[seriesId];
    if (cached != null && cached.isFresh) {
      return Future<List<EpisodeInfo>>.value(cached.items);
    }
    return _dedupe(_episodesInFlight, seriesId, () async {
      try {
        final List<EpisodeInfo> items = await _fetchEpisodes(seriesId);
        // Server kadang kala mengembalikan list kosong; jika ada list loka, gunakan list lama, jangan kembalikan hasil kosong.
        if (items.isEmpty && cached != null) {
          return _keepStale(cached);
        }
        if (items.isNotEmpty) {
          _rememberEpisodes(seriesId, items);
        }
        return items;
      } catch (error) {
        _logResolve('episodes fail series=$seriesId error=$error');
        if (cached != null) {
          return _keepStale(cached);
        }
        rethrow;
      }
    });
  }

  /// Saat menggunakan daftar lama, perpanjang masa berlakunya: tidak perlu mencoba ulang setiap kali ganti episode saat jaringan terus bermasalah.
  List<EpisodeInfo> _keepStale(_CachedEpisodes cached) {
    cached.at = _now();
    return cached.items;
  }

  void _rememberEpisodes(String seriesId, List<EpisodeInfo> items) {
    if (_episodesCache.length >= _episodesCacheLimit) {
      _episodesCache.remove(
        _episodesCache.keys.reduce(
          (String a, String b) =>
              _episodesCache[a]!.at.isBefore(_episodesCache[b]!.at) ? a : b,
        ),
      );
    }
    _episodesCache[seriesId] = _CachedEpisodes(items, _now);
  }

  Future<List<EpisodeInfo>> _fetchEpisodes(String seriesId) {
    return _guard<List<EpisodeInfo>>(NetOp.episodes,
        (OpenhongguoClient client) async {
        // listEpisodes adalah interface paginasi (default 20 item per halaman), harus di-paginate dengan cursor
        // Ambil semua, kalau tidak drama dengan banyak episode hanya menampilkan 20 episode di halaman pertama. Pertahanan batas: maksimal 50 halaman per drama.
        final List<EpisodeInfo> all = <EpisodeInfo>[];
        String? cursor;
        for (int page = 0; page < 50; page++) {
          final PagedResult<Episode> result = await client.listEpisodes(
            seriesId,
            EpisodeOptions(cursor: cursor, pageSize: 100),
          );
          all.addAll(<EpisodeInfo>[
            for (final Episode e in result.items) episodeInfoFrom(e),
          ]);
          if (!result.hasMore || result.cursor.isEmpty) {
            break;
          }
          cursor = result.cursor;
        }
        return all;
    });
  }

  /// Parsing retry backoff: server playback interface intermittently returns empty results or 5xx (observed in final builds,
  /// Akan pulih sendiri setelah puluhan detik), sedangkan SDK menganggap hasil kosong sebagai kegagalan perangkat dan selalu mengganti 2 perangkat.
  /// App coba ulangi beberapa kali di tempat, bisa atasi sebagian besar fluktuasi, hindari error langsung ke user.
  static const List<Duration> _resolveBackoff = <Duration>[
    Duration(seconds: 1),
    Duration(seconds: 3),
    Duration(seconds: 6),
  ];

  /// Kode-kode kesalahan ini termasuk 'server sementara tidak dapat diakses', layak untuk dicoba lagi; yang lainnya (konten dihapus dari rak,
  /// Tidak akan membaik meski diulang (misalnya, perlu login). SIGNER_UNAVAILABLE kebanyakan karena masalah klien ke penandatanganan
  /// Jaringan sementinggal di server (server normal), sering berhasil jika dicoba lagi dalam 1 detik.
  static bool _retryableResolve(String code) {
    switch (code) {
      case 'ANONYMOUS_LIMITED':
      case 'DEVICE_REJECTED':
      case 'TRANSPORT':
      case 'RATE_LIMITED':
      case 'SIGNER_UNAVAILABLE':
        return true;
      default:
        return false;
    }
  }

  /// Apakah URL yang sudah di-cache masih valid. expiresAt = 0 berarti server tidak memberi waktu kedaluwarsa,
  /// Saat ini hanya dapat terus digunakan ulang (mengembaliinya akan menghabiskan kuota), diberikan kepada
  /// [invalidate] fallback.
  bool _isUsable(PlaybackBundle bundle) {
    if (bundle.expiresAt <= 0) {
      return true;
    }
    final int nowSeconds = _now().millisecondsSinceEpoch ~/ 1000;
    return bundle.expiresAt - nowSeconds > _expiryMargin.inSeconds;
  }

  @override
  void invalidate(String episodeId) {
    _cacheEpoch[episodeId] = (_cacheEpoch[episodeId] ?? 0) + 1;
    _cache.remove(episodeId);
    // Jika episode masih dalam parsing, biarkan request berikutnya dimulai ulang; request lama selesai tapi karena count sudah berubah tidak akan menulis cache.
    _inFlight.remove(episodeId);
    _foreground.remove(episodeId);
  }

  @override
  Future<PlaybackBundle> resolve(String episodeId) {
    final PlaybackBundle? cached = _cache[episodeId];
    if (cached != null) {
      if (_isUsable(cached)) {
        return Future<PlaybackBundle>.value(cached);
      }
      _logResolve('expired episode=$episodeId expiresAt=${cached.expiresAt}');
      _cache.remove(episodeId);
    }
    final int epoch = _cacheEpoch[episodeId] ?? 0;
    return _dedupe(
      _inFlight,
      episodeId,
      () => _resolveWithRetry(episodeId, epoch),
    );
  }

  /// Pemutaran di latar depan: jika semua hasil parsing buruk, coba dua langkah lagi, jika masih tidak berhasil, serahkan hasil buruk.
  @override
  Future<PlaybackBundle> resolveForPlayback(String episodeId) {
    return _dedupe(_foreground, episodeId, () async {
      final PlaybackBundle initial = await resolve(episodeId);
      if (!initial.allUndecodable) {
        return initial;
      }

      // Stream buruk tidak masuk cache (lihat [_resolveWithRetry]), ini pengambilan alamat dari server lagi.
      // Server menetapkan encoding berdasarkan waktu parsing, biasanya sekali pergantian sudah bisa decoding.
      final PlaybackBundle refreshed = await resolve(episodeId);
      if (!refreshed.allUndecodable) {
        return refreshed;
      }

      // Perangkat yang sama terus memberikan encoding buruk di level yang sama: ganti ke perangkat anonim baru untuk mengambil alamat.
      final PlaybackBundle? recovered = await _rotation.rotate<PlaybackBundle>(
        (OpenhongguoClient client) async {
          final PlaybackBundle bundle =
              bundleFrom(await client.resolvePlayback(
                episodeId,
                channel: _playbackChannel().wire,
              ));
          if (!bundle.hasPlayableStream || !_isUsable(bundle)) {
            return null;
          }
          return bundle;
        },
      );
      if (recovered != null) {
        _rememberPlayback(episodeId, recovered);
        _logResolve('fresh device recovered episode=$episodeId');
        return recovered;
      }
      return refreshed;
    });
  }

  /// Tulis ke cache dan batasi jumlah item (FIFO: hapus yang paling lama ditulis dulu).
  void _rememberPlayback(String episodeId, PlaybackBundle bundle) {
    _cache.remove(episodeId);
    if (_cache.length >= _cacheLimit) {
      _cache.remove(_cache.keys.first);
    }
    _cache[episodeId] = bundle;
  }

  Future<PlaybackBundle> _resolveWithRetry(String episodeId, int epoch) async {
    for (int attempt = 0; ; attempt++) {
      try {
        final PlaybackBundle bundle = await _guard<PlaybackBundle>(
          NetOp.resolve,
          (OpenhongguoClient client) async {
            final PlaybackResult result = await client.resolvePlayback(
              episodeId,
              channel: _playbackChannel().wire,
            );
            return bundleFrom(result);
          },
        );
        // semua hasil tidak bisa di-decode tidak di-cache: jika di-cache sama saja mengikat layar hitam di episode ini,
        // Setiap masuk ulang dapatkan stream buruk yang sama, tidak ada kesempatan minta encoding lain dari server.
        if (bundle.hasPlayableStream &&
            epoch == (_cacheEpoch[episodeId] ?? 0)) {
          _rememberPlayback(episodeId, bundle);
        }
        // Catat set encoding resolusi: encoding seperti bytevc2 yang tidak bisa didekode akan di layer pemutar
        // Layar hitam, log pengambilan alamat tidak menunjukkan masalah, harus di-catat di sini (issue #8).
        final String codecs = bundle.streams
            .map((StreamInfo s) => '${s.definition}:${s.codec}')
            .join(',');
        _logResolve(
          'ok episode=$episodeId streams=${bundle.streams.length} codecs=$codecs'
          '${attempt > 0 ? ' retry=$attempt' : ''}',
        );
        return bundle;
      } on ApiException catch (error) {
        _logResolve(
          'fail episode=$episodeId attempt=$attempt error=$error',
        );
        if (!_retryableResolve(error.code) || attempt >= _backoff.length) {
          rethrow;
        }
        await Future<void>.delayed(_backoff[attempt]);
      }
    }
  }

  @override
  Future<List<DanmakuCue>> danmaku(String seriesId, String episodeId) async {
    try {
      return await _guard<List<DanmakuCue>>(NetOp.danmaku,
          (OpenhongguoClient client) async {
        final List<DanmakuCue> cues = <DanmakuCue>[];
        String cursor = '';
        // Server membagi berdasarkan waktu putar menjadi segmen 30 detik; satu episode biasanya 2~6 halaman;
        // batas 30 halaman untuk mencegah infinite scroll dalam kondisi abnormal.
        for (int page = 0; page < 30; page++) {
          final DanmakuPage result = await client.listDanmaku(
            seriesId,
            episodeId,
            DanmakuOptions(cursor: cursor.isEmpty ? null : cursor),
          );
          for (final Danmaku item in result.items) {
            final String text = item.text.trim();
            if (text.isNotEmpty) {
              cues.add(DanmakuCue(text: text, offsetMs: item.offsetMs));
            }
          }
          if (!result.hasMore || result.cursor.isEmpty) {
            break;
          }
          if (result.cursor == cursor) {
            break; // kursor tidak maju, hindari loop tak terbatas
          }
          cursor = result.cursor;
        }
        cues.sort((DanmakuCue a, DanmakuCue b) => a.offsetMs - b.offsetMs);
        return cues;
      });
    } catch (error) {
      _logResolve('danmaku fail series=$seriesId episode=$episodeId error=$error');
      return const <DanmakuCue>[];
    }
  }

  /// Diagnostik log pemutaran. Ditulis ke direktori sistem sementara `apex-resolve.log`.
  ///
  /// Kesalahan seperti 'batas perangkat anonim tercapai' di server hanya memiliki kode error, tidak bisa menentukan episode mana,
  /// Gagal di daftar episode atau parsing pemutaran, log ini diperlukan untuk lokalisasi masalah.
  static void _logResolve(String line) {
    final String stamp = DateTime.now().toIso8601String();
    debugPrint('[resolve] $line');
    try {
      File('${Directory.systemTemp.path}/apex-resolve.log').writeAsStringSync(
        '$stamp $line\n',
        mode: FileMode.append,
        flush: true,
      );
    } catch (_) {
      // Gagal menulis log tidak memengaruhi pemutaran.
    }
  }
}

/// Panggilan paralel dengan key sama berbagi satu permintaan yang sedang berjalan, setelah selesai (sukses maupun gagal) dihapus.
///
/// Perhatikan tidak boleh memakai `map[k] ??= run().whenComplete(() => map.remove(k))`:
/// `remove` mengembalikan Future itu sendiri, whenComplete menganggapnya hasil yang harus ditunggu,
/// membentuk await ke dirinya sendiri, Future tidak akan pernah selesai.
Future<T> _dedupe<T>(
  Map<String, Future<T>> inFlight,
  String key,
  Future<T> Function() run,
) {
  final Future<T>? existing = inFlight[key];
  if (existing != null) {
    return existing;
  }
  late final Future<T> created;
  created = run().whenComplete(() {
    // Hapus hanya diri sendiri: key mungkin telah diganti oleh permintaan baru setelah di-invalidate.
    if (identical(inFlight[key], created)) {
      inFlight.remove(key);
    }
  });
  inFlight[key] = created;
  return created;
}

/// Cache detail dengan waktu kedaluwarsa.
class _CachedDetail {
  _CachedDetail(this.data) : at = DateTime.now();

  final SeriesDetailData data;
  final DateTime at;

  bool get isFresh =>
      DateTime.now().difference(at) < SdkCatalogRepository._detailCacheTtl;
}

/// Cache daftar episode dengan waktu kedaluwarsa; sumber waktu di-inject repository, memudahkan test.
class _CachedEpisodes {
  _CachedEpisodes(this.items, DateTime Function() now)
      : _now = now,
        at = now();

  final List<EpisodeInfo> items;
  final DateTime Function() _now;

  /// Waktu masuk ke cache (atau terakhir kali digunakan).
  DateTime at;

  bool get isFresh =>
      _now().difference(at) < SdkPlaybackRepository._episodesCacheTtl;
}

/// Cache daftar kanal dengan waktu kedaluwarsa.
class _CachedFeed {
  _CachedFeed(this.items) : at = DateTime.now();

  final List<Drama> items;
  final DateTime at;

  bool get isFresh =>
      DateTime.now().difference(at) < SdkCatalogRepository._detailCacheTtl;
}

/// Konten akhir dan judul area rekomendasi halaman detail.
class _Recommendation {
  const _Recommendation({required this.title, required this.items});

  final String title;
  final List<Drama> items;
}
