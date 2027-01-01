import 'dart:math' as math;

import '../../models/catalog.dart';
import '../../models/danmaku_cue.dart';
import '../../models/drama.dart';
import '../../models/drama_category.dart';
import '../../models/playback.dart';
import '../../models/series_detail.dart';
import '../mock_data.dart';
import 'repositories.dart';

/// Implementasi data demo mock: fallback offline dan untuk test.
class MockCatalogRepository implements CatalogRepository {
  /// Jumlah item per halaman untuk demonstrasi pagination: agar 12 data demonstrasi tepat terbagi menjadi dua halaman,
  /// Beranda dan 'Ganti' dapat mengamati perubahan konten.
  static const int _discoverPageSize = 6;
  /// Demo hasil filter dengan paginasi: jumlah item per halaman saat ukuran sama dengan discover adalah 12 item, persis dua halaman.
  static const int _filterPageSize = 6;

  @override
  Future<DramaPage> discoverFeed(
    String channelLabel, {
    String cursor = '',
  }) async {
    await Future<void>.delayed(const Duration(milliseconds: 350));
    // Label channel kini Bahasa Indonesia; data demo memakai kind China.
    final String kindOf = <String, String>{
      'Drama': '短剧',
      'Film': '电影',
      'Serial Televisi': '电视剧',
      'Serial TV': '电视剧',
      'Drama Animasi': '漫剧',
    }[channelLabel] ?? channelLabel;
    final List<Drama> all = channelLabel == 'Rekomendasi'
        ? mockDramas
        : mockDramas.where((Drama d) => d.kind == kindOf).toList();
    // Kursor adalah indeks awal halaman berikutnya; data demo dibagi dengan ukuran halaman tetap.
    final int start = int.tryParse(cursor) ?? 0;
    if (start >= all.length) {
      return const DramaPage(items: <Drama>[]);
    }
    final int end = math.min(start + _discoverPageSize, all.length);
    final bool hasMore = end < all.length;
    return DramaPage(
      items: all.sublist(start, end),
      cursor: hasMore ? '$end' : '',
      hasMore: hasMore,
    );
  }

  @override
  Future<SearchPage> searchPage(
    String query, {
    String cursor = '',
    int pageSize = 20,
  }) async {
    await Future<void>.delayed(const Duration(milliseconds: 300));
    // Mode demo mengembalikan semua hasil sekaligus, kursor kosong berarti tidak ada halaman lagi.
    final List<Drama> all =
        mockDramas.where((Drama d) => d.title.contains(query)).toList();
    return SearchPage(items: all, cursor: '', hasMore: false);
  }

  @override
  Future<List<String>> suggest(String prefix) async {
    return <String>['$prefix Drama', '$prefix Tamat', '$prefix Musim 1'];
  }

  @override
  Future<SearchHome> searchHome() async {
    await Future<void>.delayed(const Duration(milliseconds: 250));
    return SearchHome(
      guesses: <SearchCandidate>[
        for (final Drama drama in mockDramas.take(6))
          SearchCandidate(text: drama.title),
      ],
      hotBoard: <SearchCandidate>[
        for (final Drama drama in mockFeatured)
          SearchCandidate(text: drama.title, score: drama.ratingLabel),
      ],
    );
  }

  @override
  Future<List<Drama>> categorySeries(String categoryId) async {
    await Future<void>.delayed(const Duration(milliseconds: 300));
    return mockDramas
        .where((Drama d) => d.category == categoryId || d.kind == categoryId)
        .toList();
  }

  @override
  Future<DramaPage> filter({
    Map<String, List<String>>? selections,
    String cursor = '',
  }) async {
    await Future<void>.delayed(const Duration(milliseconds: 300));
    final List<String> genres = selections?['genre'] ?? const <String>[];
    final List<Drama> all = genres.isEmpty
        ? mockDramas
        : mockDramas.where((Drama d) => genres.contains(d.category)).toList();
    final int start = int.tryParse(cursor) ?? 0;
    if (start >= all.length) {
      return const DramaPage(items: <Drama>[]);
    }
    final int end = math.min(start + _filterPageSize, all.length);
    final bool hasMore = end < all.length;
    return DramaPage(
      items: all.sublist(start, end),
      cursor: hasMore ? '$end' : '',
      hasMore: hasMore,
    );
  }

  @override
  Future<List<FilterGroupData>> filterPanel({String genre = ''}) async {
    return <FilterGroupData>[
      FilterGroupData(
        key: 'genre',
        name: 'Genre',
        options: <(String, String)>[
          for (final DramaCategory category in mockCategories)
            (category.name, category.name),
        ],
      ),
    ];
  }

  @override
  Future<SeriesDetailData> seriesDetail(String seriesId) async {
    await Future<void>.delayed(const Duration(milliseconds: 300));
    final List<Drama> matches =
        mockDramas.where((Drama d) => d.id == seriesId).toList();
    final Drama drama = matches.isNotEmpty ? matches.first : mockDramas.first;
    return SeriesDetailData(
      drama: drama,
      recommend: mockDramas
          .where((Drama d) => d.id != drama.id)
          .take(6)
          .toList(growable: false),
    );
  }

  @override
  Future<List<Drama>> newReleases({String? date}) async {
    await Future<void>.delayed(const Duration(milliseconds: 300));
    return mockDramas.reversed.take(8).toList(growable: false);
  }
}

/// Papan peringkat mock: direktori dua tingkat konten → papan + entri.
///
/// "Semua" dan "Drama" sama-sama punya papan Tren / Drama Baru bernama sama (online memang begitu), "Aktor"
/// Tidak ada papan level dua — justru ini data reproduksi duplikasi Tab atas dan papan aktor tak terjangkau. Pemanggilan tanpa argumen
/// Tetap mengembalikan papan Tren / Drama Baru / Selesai, mempertahankan test lama dan UI lama tetap bisa dipakai.
class MockRankRepository implements RankRepository {
  /// Direktori yang di-tile: contentId sama berarti konten yang sama, boardId kosong berarti konten tersebut
  /// Tidak ada papan peringkat tingkat dua (aktor).
  static const List<RankTab> _directory = <RankTab>[
    RankTab(label: 'Peringkat Terpopuler', contentLabel: 'Semua', contentId: 'all', boardId: 'all_hot'),
    RankTab(label: 'Peringkat Drama Baru', contentLabel: 'Semua', contentId: 'all', boardId: 'all_new'),
    RankTab(label: 'Peringkat Tamat', contentLabel: 'Semua', contentId: 'all', boardId: 'all_done'),
    RankTab(label: 'Peringkat Terpopuler', contentLabel: 'Drama Nyata', contentId: 'human', boardId: 'human_hot'),
    RankTab(label: 'Peringkat Drama Baru', contentLabel: 'Drama Nyata', contentId: 'human', boardId: 'human_new'),
    RankTab(label: 'Aktor', contentLabel: 'Aktor', contentId: 'actor'),
  ];

  /// Contoh aktor: tidak ada drama pendek yang sesuai (drama adalah null), foto profil kosong——untuk lingkungan demonstrasi dan pengujian
  /// Jangan ambil gambar dari jaringan, UI menggunakan ikon karakter sebagai placeholder. Ketiga sengaja tidak ada actorId, digunakan untuk menutupi
  /// Kasus "hanya nama data lama".
  static const List<RankEntry> _actorEntries = <RankEntry>[
    RankEntry(
      rank: 1,
      actor: 'Lin Wanxing',
      actorId: 'actor-1001',
      score: '7,0 jt populer',
      intro: '"Suami Kilat Pewaris Konglomerat"',
      details: <String>['12 karya', 'Ditonton 890 rb / 2 mgg'],
    ),
    RankEntry(
      rank: 2,
      actor: 'Zhou Xubai',
      actorId: 'actor-1002',
      score: '6,99 jt populer',
      intro: '"Lahir Kembali: Bangkit dari Nol"',
      details: <String>['11 karya'],
    ),
    RankEntry(
      rank: 3,
      actor: 'Song Zhiyao',
      score: '6,98 jt populer',
      intro: '"Kita yang Dulu Bercinta"',
      details: <String>['10 karya', 'Ditonton 410 rb / 2 mgg'],
    ),
  ];

  @override
  Future<RankPage> rankPage({String? contentId, String? boardId}) async {
    await Future<void>.delayed(const Duration(milliseconds: 300));
    // contentId kosong setara dengan konten default 'Semua'.
    final String content = (contentId ?? '').isEmpty ? 'all' : contentId!;
    final String? board = (boardId ?? '').isEmpty ? null : boardId;
    final List<RankTab> boards = _directory
        .where((RankTab tab) => tab.contentId == content && tab.boardId.isNotEmpty)
        .toList(growable: false);
    // Ketika tidak ada papan peringkat yang ditentukan, ambil item pertama dari konten di direktori Mock lokal; papan peringkat default online ditentukan oleh server,
    // Tidak menjamin menjadi item pertama.
    final String active = board ?? (boards.isEmpty ? '' : boards.first.boardId);
    return RankPage(
      tabs: <RankTab>[
        for (final RankTab tab in _directory)
          RankTab(
            label: tab.label,
            contentLabel: tab.contentLabel,
            contentId: tab.contentId,
            boardId: tab.boardId,
            contentSelected: tab.contentId == content,
            selected: tab.contentId == content && tab.boardId == active,
          ),
      ],
      entries: content == 'actor' ? _actorEntries : _entriesFor(content, active),
      contentId: content,
      boardId: active,
    );
  }

  /// Berikan urutan berbeda untuk berbagai papan peringkat, perubahan data dapat terlihat langsung saat berpindah papan.
  List<RankEntry> _entriesFor(String content, String boardId) {
    final List<Drama> pool = <Drama>[
      for (final Drama drama in mockDramas)
        if (content == 'all' || drama.kind == '短剧' || drama.kind == '电视剧')
          drama,
    ];
    pool.sort((Drama a, Drama b) {
      if (boardId.endsWith('_new')) {
        return b.episodes.compareTo(a.episodes);
      }
      if (boardId.endsWith('_done')) {
        return a.title.compareTo(b.title);
      }
      return b.rating.compareTo(a.rating);
    });
    return <RankEntry>[
      for (final (int index, Drama drama) in pool.indexed)
        RankEntry(
          rank: index + 1,
          score: drama.ratingLabel,
          drama: drama,
        ),
    ];
  }
}

class MockPlaybackRepository implements PlaybackRepository {
  /// Stream tes umum (Big Buck Bunny HLS), digunakan untuk verifikasi offline jalur pemutar.
  static const String _testHls =
      'https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8';

  @override
  Future<List<EpisodeInfo>> episodes(String seriesId) async {
    await Future<void>.delayed(const Duration(milliseconds: 300));
    final List<Drama> matches =
        mockDramas.where((Drama d) => d.id == seriesId).toList(growable: false);
    if (matches.isEmpty) {
      return const <EpisodeInfo>[];
    }
    final Drama drama = matches.first;
    final int count = drama.episodeTitles.isEmpty ? 6 : drama.episodeTitles.length;
    return List<EpisodeInfo>.generate(count, (int i) {
      return EpisodeInfo(
        id: '${drama.id}-ep${i + 1}',
        seriesId: drama.id,
        number: i + 1,
        title: drama.episodeTitle(i + 1),
        playable: true,
      );
    });
  }

  /// Mock selalu mengembalikan stream uji tetap, tidak ada cache yang bisa dibuat tidak berlaku.
  @override
  void invalidate(String episodeId) {}

  /// Aliran uji tetap tidak memiliki masalah encoding, path pemulihan konsisten dengan parsing biasa.
  @override
  Future<PlaybackBundle> resolveForPlayback(String episodeId) =>
      resolve(episodeId);

  @override
  Future<PlaybackBundle> resolve(String episodeId) async {
    await Future<void>.delayed(const Duration(milliseconds: 400));
    return PlaybackBundle(
      episodeId: episodeId,
      streams: const <StreamInfo>[
        StreamInfo(
          definition: '720p',
          url: _testHls,
          backupUrl: '',
          width: 1280,
          height: 720,
          hls: true,
        ),
      ],
      contentKeyHex: '',
      durationSeconds: 888,
    );
  }

  @override
  Future<List<DanmakuCue>> danmaku(String seriesId, String episodeId) async {
    return const <DanmakuCue>[];
  }

}
