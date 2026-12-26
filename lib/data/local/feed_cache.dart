import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart' show Color, visibleForTesting;
import 'package:path_provider/path_provider.dart';

import '../../models/drama.dart';

/// Entri cache feed: daftar drama + cursor berikutnya.
class FeedEntry {
  const FeedEntry({
    required this.items,
    this.cursor = '',
    this.hasMore = false,
  });

  final List<Drama> items;
  final String cursor;
  final bool hasMore;
}

/// Cache disk feed beranda & daftar rilis terbaru.
///
/// Masalah yang diselesaikan: buka aplikasi selalu mulai dari skeleton
/// abu-abu karena feed hanya ada di memori. Dengan cache ini halaman pertama
/// tiap channel langsung tampil dari penyimpanan, sementara data terbaru
/// diambil di belakang dan disimpan untuk buka berikutnya (stale-while-
/// revalidate). Feed gagal (mock fallback) tidak pernah disimpan.
///
/// Format file (JSON, tulis atomik):
/// ```json
/// {"feed:Rekomendasi": {"savedAt": 1735200000000, "cursor": "...",
///  "hasMore": true, "items": [ {...drama...} ]}}
/// ```
class FeedCache {
  FeedCache._() : _dirOverride = null;

  static FeedCache instance = FeedCache._();

  /// Pengujian: pakai direktori sementara.
  @visibleForTesting
  FeedCache.forTesting(this._dirOverride);

  final Directory? _dirOverride;

  static const String _fileName = 'feed_cache.json';

  /// Umur maksimum cache: lebih tua dari ini dianggap basi (skeleton lagi).
  static const Duration maxAge = Duration(hours: 72);

  Map<String, dynamic>? _doc;
  bool _loaded = false;

  Directory? _resolvedDir;

  Future<Directory> _baseDir() async {
    if (_resolvedDir != null) {
      return _resolvedDir!;
    }
    return _resolvedDir = _dirOverride ?? await getApplicationSupportDirectory();
  }

  Future<Map<String, dynamic>> _document() async {
    if (_loaded) {
      return _doc ?? <String, dynamic>{};
    }
    _loaded = true;
    try {
      final Directory base = await _baseDir();
      final File file =
          File('${base.path}${Platform.pathSeparator}$_fileName');
      if (await file.exists()) {
        final dynamic doc = jsonDecode(await file.readAsString());
        if (doc is Map<String, dynamic>) {
          _doc = doc;
        }
      }
    } catch (_) {
      _doc = null;
    }
    return _doc ?? <String, dynamic>{};
  }

  /// Baca entri cache; null jika tidak ada / kedaluwarsa / rusak.
  Future<FeedEntry?> read(String key) async {
    try {
      final Map<String, dynamic> doc = await _document();
      final dynamic raw = doc[key];
      if (raw is! Map<String, dynamic>) {
        return null;
      }
      final int savedAt = (raw['savedAt'] as num?)?.toInt() ?? 0;
      if (savedAt <= 0 ||
          DateTime.now().millisecondsSinceEpoch - savedAt >
              maxAge.inMilliseconds) {
        return null;
      }
      final dynamic items = raw['items'];
      if (items is! List || items.isEmpty) {
        return null;
      }
      final List<Drama> dramas = <Drama>[
        for (final dynamic item in items)
          if (item is Map<String, dynamic>)
            if (_dramaFromJson(item) case final Drama drama) drama,
      ];
      if (dramas.isEmpty) {
        return null;
      }
      return FeedEntry(
        items: dramas,
        cursor: raw['cursor'] is String ? raw['cursor'] as String : '',
        hasMore: raw['hasMore'] == true,
      );
    } catch (_) {
      return null;
    }
  }

  /// Simpan entri (halaman pertama tiap channel / rilis harian).
  Future<void> write(
    String key, {
    required List<Drama> items,
    required String cursor,
    required bool hasMore,
  }) async {
    if (items.isEmpty) {
      return;
    }
    try {
      final Map<String, dynamic> doc = await _document();
      doc[key] = <String, dynamic>{
        'savedAt': DateTime.now().millisecondsSinceEpoch,
        'cursor': cursor,
        'hasMore': hasMore,
        'items': <Map<String, dynamic>>[
          for (final Drama drama in items) _dramaToJson(drama),
        ],
      };
      _doc = doc;
      final Directory base = await _baseDir();
      await base.create(recursive: true);
      final File file =
          File('${base.path}${Platform.pathSeparator}$_fileName');
      final File tmp = File('${file.path}.tmp');
      await tmp.writeAsString(jsonEncode(doc));
      await tmp.rename(file.path);
    } catch (_) {
      // Gagal cache hanya berarti buka berikutnya tetap skeleton; tidak fatal.
    }
  }

  /// Hapus seluruh cache feed (menu pembersihan data).
  Future<void> clear() async {
    _doc = <String, dynamic>{};
    _loaded = true;
    try {
      final Directory base = await _baseDir();
      final File file =
          File('${base.path}${Platform.pathSeparator}$_fileName');
      if (await file.exists()) {
        await file.delete();
      }
    } catch (_) {}
  }

  // ---------------------------------------------------------------------------
  // Drama ⇄ JSON. Hanya field yang tampil di kartu; field turunan
  // (coverColors, metaLabel…) dibangun ulang saat baca.
  // ---------------------------------------------------------------------------

  static Map<String, dynamic> _dramaToJson(Drama drama) {
    return <String, dynamic>{
      'id': drama.id,
      'title': drama.title,
      'kind': drama.kind,
      'category': drama.category,
      'tags': drama.tags,
      'episodes': drama.episodes,
      'rating': drama.rating,
      'viewers': drama.viewers,
      'description': drama.description,
      'coverColors': <int>[
        for (final Color color in drama.coverColors) color.toARGB32(),
      ],
      'coverUrl': drama.coverUrl,
      'episodeTitles': drama.episodeTitles,
      'badge': drama.badge,
      'seasonCount': drama.seasonCount,
      'isMultiSeason': drama.isMultiSeason,
    };
  }

  static Drama? _dramaFromJson(Map<String, dynamic> json) {
    final String id = json['id'] is String ? json['id'] as String : '';
    final String title = json['title'] is String ? json['title'] as String : '';
    if (id.isEmpty || title.isEmpty) {
      return null;
    }
    final dynamic colors = json['coverColors'];
    final List<Color> coverColors = <Color>[
      if (colors is List)
        for (final dynamic argb in colors)
          if (argb is num) Color(argb.toInt()),
    ];
    return Drama(
      id: id,
      title: title,
      kind: json['kind'] is String ? json['kind'] as String : '短剧',
      category: json['category'] is String ? json['category'] as String : '',
      tags: <String>[
        if (json['tags'] is List)
          for (final dynamic tag in json['tags'] as List)
            if (tag is String) tag,
      ],
      episodes: (json['episodes'] as num?)?.toInt() ?? 0,
      rating: (json['rating'] as num?)?.toDouble() ?? 0,
      viewers: json['viewers'] is String ? json['viewers'] as String : '',
      description:
          json['description'] is String ? json['description'] as String : '',
      coverColors: coverColors,
      coverUrl: json['coverUrl'] is String ? json['coverUrl'] as String : '',
      episodeTitles: <String>[
        if (json['episodeTitles'] is List)
          for (final dynamic title in json['episodeTitles'] as List)
            if (title is String) title,
      ],
      badge: json['badge'] is String ? json['badge'] as String? : null,
      seasonCount: (json['seasonCount'] as num?)?.toInt() ?? 0,
      isMultiSeason: json['isMultiSeason'] == true,
    );
  }
}
