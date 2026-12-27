import 'dart:convert';

import '../app_state/sync_settings.dart';
import '../data/local/watch_store.dart';

/// Dokumen sinkronisasi cloud: koleksi + riwayat tontonan (termasuk progres/jumlah episode) + tombstone penghapusan.
///
/// Memilih "satu file JSON + merge timestamp level catatan" alih-alih multi-file / database:
/// WebDAV tidak punya kemampuan merge di sisi server, membandingkan banyak file satu per satu melipatgandakan jumlah permintaan; satu
/// Dokumen bisa menyelesaikan sinkronisasi dua arah dengan satu GET / satu PUT, dan isinya bisa langsung diedit dengan editor teks
/// melihat. Tiap entri membawa `lastWatchAt` sendiri sebagai waktu versi, catatan penghapusan ditulis ke tombstone,
/// Saat konflik "yang baru menang".
class SyncDocument {
  const SyncDocument({
    required this.history,
    required this.favorites,
    required this.deletedHistory,
    required this.deletedFavorites,
    this.settings,
    this.updatedAt = 0,
  });

  static const int schemaVersion = 1;
  static const String appId = 'ApexDrama';

  /// Nama file tetap: direktori remote dikonfigurasi oleh pengguna.
  static const String fileName = 'watch-sync.json';

  final List<WatchSnapshot> history;
  final List<WatchSnapshot> favorites;

  /// seriesId → deletion time (unix milliseconds).
  final Map<String, int> deletedHistory;
  final Map<String, int> deletedFavorites;

  /// Pengaturan aplikasi (kecepatan putar, nama panggilan). Klien versi lama tidak mengenali field ini, abaikan saja;
  /// Saat ditulis kembali ke cloud, beberapa field akan hilang; ini merupakan perilaku downgrade yang sudah diketahui.
  final SyncableSettings? settings;

  /// Waktu pembaruan dokumen itu sendiri, hanya untuk informasi yang dapat dibaca, tidak ikut dalam penggabungan.
  final int updatedAt;

  factory SyncDocument.empty() {
    return const SyncDocument(
      history: <WatchSnapshot>[],
      favorites: <WatchSnapshot>[],
      deletedHistory: <String, int>{},
      deletedFavorites: <String, int>{},
    );
  }

  factory SyncDocument.fromStore(WatchStore store, {SyncableSettings? settings}) {
    return SyncDocument(
      history: store.history(),
      favorites: store.favorites(),
      deletedHistory: store.deletedHistory(),
      deletedFavorites: store.deletedFavorites(),
      settings: settings,
    );
  }

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'app': appId,
      'schema': schemaVersion,
      'updatedAt': updatedAt,
      'history': <Object>[
        for (final WatchSnapshot entry in _sortedById(history)) entry.toJson(),
      ],
      'favorites': <Object>[
        for (final WatchSnapshot entry in _sortedById(favorites))
          entry.toJson(),
      ],
      'deletedHistory': _sortedMap(deletedHistory),
      'deletedFavorites': _sortedMap(deletedFavorites),
      if (settings != null) 'settings': settings!.toJson(),
      if (settings != null) 'settingsUpdatedAt': settings!.updatedAt,
    };
  }

  String toJsonString({bool pretty = true}) {
    final Object json = toJson();
    return pretty
        ? const JsonEncoder.withIndent('  ').convert(json)
        : jsonEncode(json);
  }

  /// Parse file cloud. Bila struktur tidak valid lempar [FormatException] (pemanggil harus menghentikan sinkronisasi,
  /// Hindari menimpa file cloud pengguna dengan data kosong).
  factory SyncDocument.fromJsonString(String raw) {
    final Object? decoded = jsonDecode(raw);
    if (decoded is! Map) {
      throw const FormatException('File cloud bukan objek JSON');
    }
    final Map<String, Object?> json = decoded.cast<String, Object?>();
    final Object? historyRaw = json['history'];
    final Object? favoritesRaw = json['favorites'];
    if (historyRaw != null && historyRaw is! List) {
      throw const FormatException('Field history berisi format salah');
    }
    if (favoritesRaw != null && favoritesRaw is! List) {
      throw const FormatException('Field favorites berisi format salah');
    }
    return SyncDocument(
      history: _decodeEntries(historyRaw),
      favorites: _decodeEntries(favoritesRaw),
      deletedHistory: _decodeTombstones(json['deletedHistory']),
      deletedFavorites: _decodeTombstones(json['deletedFavorites']),
      settings: SyncableSettings.fromJson(
        json['settings'],
        (json['settingsUpdatedAt'] as num?)?.toInt() ?? 0,
      ),
      updatedAt: (json['updatedAt'] as num?)?.toInt() ?? 0,
    );
  }

  /// Tanda tangan konten: abaikan updatedAt / perbedaan format, digunakan untuk menentukan apakah perlu menulis ulang di cloud.
  String contentSignature() {
    return jsonEncode(<String, Object?>{
      'history': <Object>[
        for (final WatchSnapshot entry in _sortedById(history)) entry.toJson(),
      ],
      'favorites': <Object>[
        for (final WatchSnapshot entry in _sortedById(favorites))
          entry.toJson(),
      ],
      'deletedHistory': _sortedMap(deletedHistory),
      'deletedFavorites': _sortedMap(deletedFavorites),
      if (settings != null) 'settings': settings!.toJson(),
    });
  }

  static List<WatchSnapshot> _decodeEntries(Object? raw) {
    if (raw is! List) {
      return const <WatchSnapshot>[];
    }
    final List<WatchSnapshot> entries = <WatchSnapshot>[];
    for (final Object? item in raw) {
      if (item is! Map) {
        continue;
      }
      try {
        final WatchSnapshot entry = WatchSnapshot.fromJson(
          item.cast<String, Object?>(),
        );
        if (entry.seriesId.isNotEmpty) {
          entries.add(entry);
        }
      } catch (_) {
        // Lewatkan data yang bermasalah, tidak mempengaruhi sinkronisasi catatan lainnya.
      }
    }
    return entries;
  }

  static Map<String, int> _decodeTombstones(Object? raw) {
    if (raw is! Map) {
      return const <String, int>{};
    }
    return <String, int>{
      for (final MapEntry<Object?, Object?> entry in raw.entries)
        if (entry.key is String && entry.value is num)
          entry.key! as String: (entry.value! as num).toInt(),
    };
  }

  static List<WatchSnapshot> _sortedById(List<WatchSnapshot> entries) {
    final List<WatchSnapshot> copy = List<WatchSnapshot>.of(entries)
      ..sort((WatchSnapshot a, WatchSnapshot b) => a.seriesId.compareTo(b.seriesId));
    return copy;
  }

  static Map<String, int> _sortedMap(Map<String, int> source) {
    final List<String> keys = source.keys.toList()..sort();
    return <String, int>{for (final String key in keys) key: source[key]!};
  }
}

/// Merge dua arah: untuk seriesId sama ambil pembaruan `lastWatchAt` terbaru; tombstone lebih baru dari catatan
/// waktu dianggap penghapusan. Riwayat dipangkas menurut batas atas, tiga sisi (lokal / cloud / perangkat lain) konvergen
/// ke file data yang sama.
SyncDocument mergeSyncDocuments(
  SyncDocument local,
  SyncDocument remote,
) {
  final Map<String, int> deletedHistory = _mergeTombstones(
    local.deletedHistory,
    remote.deletedHistory,
  );
  final Map<String, int> deletedFavorites = _mergeTombstones(
    local.deletedFavorites,
    remote.deletedFavorites,
  );

  final List<WatchSnapshot> history = _mergeEntries(
    local.history,
    remote.history,
    deletedHistory,
  );
  if (history.length > WatchStore.historyLimit) {
    history.removeRange(WatchStore.historyLimit, history.length);
  }
  _dropObsoleteTombstones(deletedHistory, history);

  final List<WatchSnapshot> favorites = _mergeEntries(
    local.favorites,
    remote.favorites,
    deletedFavorites,
  );
  _dropObsoleteTombstones(deletedFavorites, favorites);

  final int updatedAt = <int>[
    local.updatedAt,
    remote.updatedAt,
    if (history.isNotEmpty) history.first.lastWatchAt,
    if (favorites.isNotEmpty) favorites.first.lastWatchAt,
    ...deletedHistory.values,
    ...deletedFavorites.values,
  ].fold<int>(0, (int max, int value) => value > max ? value : max);

  return SyncDocument(
    history: history,
    favorites: favorites,
    deletedHistory: deletedHistory,
    deletedFavorites: deletedFavorites,
    settings: _mergeSettings(local.settings, remote.settings),
    updatedAt: updatedAt,
  );
}

/// Merge blok setelan: siapa [SyncableSettings.updatedAt]-nya lebih baru yang dipakai;
/// Saat hanya satu sisi punya setelan, langsung pakai sisi itu.
SyncableSettings? _mergeSettings(
  SyncableSettings? local,
  SyncableSettings? remote,
) {
  if (local == null) {
    return remote;
  }
  if (remote == null) {
    return local;
  }
  return remote.updatedAt > local.updatedAt ? remote : local;
}

List<WatchSnapshot> _mergeEntries(
  List<WatchSnapshot> local,
  List<WatchSnapshot> remote,
  Map<String, int> tombstones,
) {
  final Map<String, WatchSnapshot> byId = <String, WatchSnapshot>{};
  // Jarak jauh dulu, lokal setelahnya: saat waktu sama, pertahankan objek lokal.
  // Satu entri harus menggunakan [mergeWatchSnapshot] bukan mengambil seluruhnya baru—penulisan placeholder saat memulai
  // progress=0 akan langsung ditimpa oleh 'yang lebih baru', menghapus kemajuan setengah jalan dari perangkat lain.
  // Aturan yang sama digunakan untuk penulisan lokal dan penggabungan cloud, jika tidak, perbaikan di satu sisi akan ditimpa oleh sisi lain.
  for (final WatchSnapshot entry in <WatchSnapshot>[...remote, ...local]) {
    final WatchSnapshot? existing = byId[entry.seriesId];
    byId[entry.seriesId] = existing == null
        ? entry
        : mergeWatchSnapshot(entry, existing);
  }
  byId.removeWhere(
    (String id, WatchSnapshot entry) =>
        (tombstones[id] ?? 0) > entry.lastWatchAt,
  );
  final List<WatchSnapshot> merged = byId.values.toList()
    ..sort(
      (WatchSnapshot a, WatchSnapshot b) =>
          b.lastWatchAt.compareTo(a.lastWatchAt),
    );
  return merged;
}

Map<String, int> _mergeTombstones(
  Map<String, int> local,
  Map<String, int> remote,
) {
  final Map<String, int> merged = Map<String, int>.of(remote);
  for (final MapEntry<String, int> entry in local.entries) {
    final int? existing = merged[entry.key];
    if (existing == null || entry.value > existing) {
      merged[entry.key] = entry.value;
    }
  }
  final int cutoff = DateTime.now()
      .subtract(WatchStore.tombstoneRetention)
      .millisecondsSinceEpoch;
  merged.removeWhere((String _, int deletedAt) => deletedAt < cutoff);
  return merged;
}

/// Catatan setelah dihapus ditonton / dikoleksi lagi (waktu diperbarui), tombstone batal dan dibersihkan.
void _dropObsoleteTombstones(
  Map<String, int> tombstones,
  List<WatchSnapshot> records,
) {
  for (final WatchSnapshot record in records) {
    final int? deletedAt = tombstones[record.seriesId];
    if (deletedAt != null && record.lastWatchAt >= deletedAt) {
      tombstones.remove(record.seriesId);
    }
  }
}
