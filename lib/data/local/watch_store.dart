import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../models/drama.dart';
import '../mappers.dart';

/// Snapshot data tontonan: entri persistensi yang dipakai bersama riwayat / koleksi.
///
/// Sengaja tidak menyimpan [Drama] lengkap: URL sampul asli bersignature akan kedaluwarsa, jadi hanya menyimpan
/// [coverColorsSeed] (saat tampil dibangun ulang gradasi tiga warna dengan `paletteFor`);
/// Field mudah berubah seperti rating / jumlah pengikut juga tidak disimpan (UI otomatis sembunyi saat rating=0, viewers='').
@immutable
class WatchSnapshot {
  const WatchSnapshot({
    required this.seriesId,
    required this.title,
    required this.category,
    required this.kind,
    required this.episodes,
    required this.coverColorsSeed,
    this.coverUrl = '',
    this.lastEpisodeNumber = 1,
    this.lastEpisodeTitle = '',
    this.progressSeconds = 0,
    this.durationSeconds = 0,
    this.lastWatchAt = 0,
  });

  final String seriesId;
  final String title;

  /// Kategori (seperti 'Perkotaan') dan tipe (drama pendek / serial TV / film).
  final String category;
  final String kind;
  final int episodes;

  /// URL cover yang sebenarnya; dengan tanda tangan akan kedaluwarsa, hanya untuk percepatan tampilan, setelah kedaluwarsa akan kembali ke placeholder gradasi.
  final String coverUrl;

  /// Gradien seed: paletteFor(coverColorsSeed) bangun ulang tiga warna cover.
  final String coverColorsSeed;

  /// Episode yang dihentikan dan judulnya.
  final int lastEpisodeNumber;
  final String lastEpisodeTitle;

  /// Detik yang sudah diputar dan total detik episode (tidak diketahui = 0) .
  final int progressSeconds;
  final int durationSeconds;

  /// Waktu tonton terakhir (dalam milisecond Unix), riwayat / koleksi diurutkan menurun.
  final int lastWatchAt;

  /// Nilai progress bar berkisar 0.0 - 1.0; ketika durasi total tidak diketahui, berikan 0 (tidak dapat dikonversi ke proporsi).
  double get progressFraction {
    if (durationSeconds <= 0) {
      return 0;
    }
    return (progressSeconds / durationSeconds).clamp(0.0, 1.0);
  }

  String get percentLabel => '${(progressFraction * 100).round()}%';

  /// Episode ini selesai diputar (yang benar-benar selesai tidak akan muncul di 'Lanjutkan Tontonan').
  bool get isFinished => durationSeconds > 0 && progressSeconds >= durationSeconds;

  /// Ada progress dan belum selesai → dapat muncul di 'Lanjutkan Menonton'.
  bool get isInProgress => progressSeconds > 0 && !isFinished;

  String get episodeLabel => 'Sampai episode $lastEpisodeNumber dari $episodes episode';

  /// Rebuild Drama minimal yang dapat digunakan: rating 0 / tidak ada drama yang diikuti, UI secara otomatis menyembunyikan kedua bagian ini.
  Drama toDrama() {
    return Drama(
      id: seriesId,
      title: title,
      kind: kind,
      category: category,
      tags: <String>[category],
      episodes: episodes,
      rating: 0,
      viewers: '',
      description: '',
      coverColors: paletteFor(coverColorsSeed),
      coverUrl: coverUrl,
      episodeTitles: const <String>[],
    );
  }

  WatchSnapshot copyWith({
    int? lastEpisodeNumber,
    String? lastEpisodeTitle,
    int? progressSeconds,
    int? durationSeconds,
    int? lastWatchAt,
  }) {
    return WatchSnapshot(
      seriesId: seriesId,
      title: title,
      category: category,
      kind: kind,
      episodes: episodes,
      coverUrl: coverUrl,
      coverColorsSeed: coverColorsSeed,
      lastEpisodeNumber: lastEpisodeNumber ?? this.lastEpisodeNumber,
      lastEpisodeTitle: lastEpisodeTitle ?? this.lastEpisodeTitle,
      progressSeconds: progressSeconds ?? this.progressSeconds,
      durationSeconds: durationSeconds ?? this.durationSeconds,
      lastWatchAt: lastWatchAt ?? this.lastWatchAt,
    );
  }

  Map<String, Object> toJson() {
    return <String, Object>{
      'seriesId': seriesId,
      'title': title,
      'category': category,
      'kind': kind,
      'episodes': episodes,
      'coverUrl': coverUrl,
      'coverColorsSeed': coverColorsSeed,
      'lastEpisodeNumber': lastEpisodeNumber,
      'lastEpisodeTitle': lastEpisodeTitle,
      'progressSeconds': progressSeconds,
      'durationSeconds': durationSeconds,
      'lastWatchAt': lastWatchAt,
    };
  }

  /// Parsing defensif tingkat field: data buruk (tidak cocok tipe / field hilang) kembali ke nilai default, tidak biarkan data kotor
  /// JSON yang merusak seluruh daftar.
  factory WatchSnapshot.fromJson(Map<String, Object?> json) {
    return WatchSnapshot(
      seriesId: json['seriesId'] as String? ?? '',
      title: json['title'] as String? ?? '',
      category: json['category'] as String? ?? '',
      kind: json['kind'] as String? ?? '',
      episodes: (json['episodes'] as num?)?.toInt() ?? 0,
      coverUrl: json['coverUrl'] as String? ?? '',
      coverColorsSeed: json['coverColorsSeed'] as String? ?? '',
      lastEpisodeNumber: (json['lastEpisodeNumber'] as num?)?.toInt() ?? 1,
      lastEpisodeTitle: json['lastEpisodeTitle'] as String? ?? '',
      progressSeconds: (json['progressSeconds'] as num?)?.toInt() ?? 0,
      durationSeconds: (json['durationSeconds'] as num?)?.toInt() ?? 0,
      lastWatchAt: (json['lastWatchAt'] as num?)?.toInt() ?? 0,
    );
  }
}

/// Membuat snapshot dari info drama. Seed gradasi konsisten dengan logika produksi (`id + title` → paletteFor,
/// lihat mappers.dart / sdk_repositories.dart), setelah pulih gradasi sampul sama dengan semula.
WatchSnapshot snapshotFromDrama(
  Drama drama, {
  int episodeNumber = 1,
  String episodeTitle = '',
  int progressSeconds = 0,
  int durationSeconds = 0,
  int? lastWatchAt,
}) {
  return WatchSnapshot(
    seriesId: drama.id,
    title: drama.title,
    category: drama.category,
    kind: drama.kind,
    episodes: drama.episodes,
    coverUrl: drama.coverUrl,
    coverColorsSeed: '${drama.id}${drama.title}',
    lastEpisodeNumber: episodeNumber,
    lastEpisodeTitle: episodeTitle,
    progressSeconds: progressSeconds,
    durationSeconds: durationSeconds,
    lastWatchAt:
        lastWatchAt ?? DateTime.now().millisecondsSinceEpoch,
  );
}

/// Menggabungkan dua catatan tontonan dengan seriesId sama ([incoming] dengan [existing] yang sudah ada).
///
/// Acuannya entri dengan `lastWatchAt` lebih baru (menentukan nomor episode, judul, sampul dan waktu urutan),
/// Tapi **detik yang sudah diputar dalam satu episode hanya bertambah tidak berkurang**.
///
/// Kenapa butuh ini: halaman putar di saat mulai akan menulis satu placeholder `progressSeconds = 0`
/// catatan (agar langsung mengingat "Sampai episode berapa"). Kalau seluruh entri ditimpa, yang ditonton di perangkat lain
/// Setengah progres terjerabat ke 0 — sedangkan [WatchSnapshot.isInProgress] menuntut `progress > 0`,
/// drama itu akan hilang bersamaan dari "Lanjut Menonton" dua perangkat. Merge WebDAV menurut `lastWatchAt`
/// Yang baru menang, sama-sama akan memenangkan nilai 0, jadi penulisan lokal dan merge cloud wajib memakai aturan ini bersama.
///
/// Nomor episode berbeda tidak menggabung progres: pengguna sudah ganti episode, berarti episode baru mulai dari nol, saat itu menurut yang lebih baru
/// catatan itu yang berlaku (konsisten dengan semantik "yang baru menang" saat sinkronisasi).
///
/// Konsekuensinya: menonton ulang satu episode dari awal, progress bar akan berhenti di titik lama yang tinggi sampai kejar. Ini trade-off yang disengaja —
/// Kehilangan progres (satu seri jatuh dari "Lanjut Menonton") jauh lebih serius daripada progres tidak mundur, dan pemutar saat ini
/// Tidak melompat menurut progres riwayat, hanya memengaruhi tampilan.
WatchSnapshot mergeWatchSnapshot(WatchSnapshot incoming, WatchSnapshot existing) {
  final bool incomingWins = incoming.lastWatchAt >= existing.lastWatchAt;
  final WatchSnapshot newer = incomingWins ? incoming : existing;
  final WatchSnapshot older = incomingWins ? existing : incoming;
  if (newer.lastEpisodeNumber != older.lastEpisodeNumber) {
    return newer;
  }
  if (newer.progressSeconds >= older.progressSeconds) {
    return newer;
  }
  return newer.copyWith(
    progressSeconds: older.progressSeconds,
    durationSeconds: newer.durationSeconds > 0
        ? newer.durationSeconds
        : older.durationSeconds,
  );
}

/// Penyimpanan lokal data tontonan: riwayat + koleksi, persistensi JSON SharedPreferences.
///
/// - Riwayat di-dedup menurut seriesId (tontonan ulang naik ke terbaru), urut [lastWatchAt] menurun,
///   maksimum istoryLimit] entri; penulisan duplikat entri yang sama digabung menurut ergeWatchSnapshot];
/// - Koleksi berupa daftar snapshot (field sama, tanpa progres), toggleFavorite bila sudah dikoleksi dihapus;
/// - "Lanjut menonton" = entri di riwayat dengan progress>0 dan belum selesai (urut waktu terbaru).
///
/// In-memory sebagai acuan, penulisan disk mengikuti asinkron; SharedPreferences tidak tersedia (Dart murni
/// widget test, plugin belum terdaftar) degradasi ke instance murni in-memory, perilaku interface konsisten,
/// Layer atas menilai disimpan ke disk atau tidak lewat [isPersistent].
class WatchStore {
  WatchStore._(
    this._prefs,
    List<WatchSnapshot> history,
    List<WatchSnapshot> favorites, {
    Map<String, int> deletedHistory = const <String, int>{},
    Map<String, int> deletedFavorites = const <String, int>{},
  }) : _history = List<WatchSnapshot>.of(history),
       _favorites = List<WatchSnapshot>.of(favorites),
       _deletedHistory = Map<String, int>.of(deletedHistory),
       _deletedFavorites = Map<String, int>.of(deletedFavorites);

  /// Kunci penyimpanan untuk Riwayat dan Koleksi (string array JSON).
  static const String historyKey = 'watch.history.v1';
  static const String favoritesKey = 'watch.favorites.v1';

  /// Hapus tanda: seriesId → waktu penghapusan (milisecond unix). WebDAV sinkronisasi bergantung padanya untuk
  /// "Hapus dari koleksi / hapus riwayat" tersebar ke perangkat lain; tidak ditampilkan secara lokal.
  static const String deletedHistoryKey = 'watch.deleted.history.v1';
  static const String deletedFavoritesKey = 'watch.deleted.favorites.v1';

  /// Durasi retensi tanda kubur: cukup untuk menutupi perangkat yang tidak terhubung jaringan dalam jangka panjang, kemudian dibersihkan secara otomatis.
  static const Duration tombstoneRetention = Duration(days: 180);

  /// Batas riwayat: saat melebihi, hapus catatan terlama.
  static const int historyLimit = 100;

  /// Inisialisasi timeout: lingkungan SharedPreferences plugin tidak terdaftar (widget Dart murni
  /// Di pengujian dan beberapa shell desktop, getInstance() akan terhingga selamanya bukan error,
  /// Oleh karena itu, tambahkan fallback penurunan tingkat ke cache memori dengan waktu tunggu. Pada perangkat normal, jauh lebih cepat dari nilai ini.
  static const Duration _loadTimeout = Duration(milliseconds: 300);

  final SharedPreferences? _prefs;
  List<WatchSnapshot> _history;
  List<WatchSnapshot> _favorites;
  final Map<String, int> _deletedHistory;
  final Map<String, int> _deletedFavorites;

  /// Notifikasi perubahan data lokal (dipicu setiap penulisan berhasil, WebDAV auto-sync mendengarkan).
  final StreamController<void> _changes = StreamController<void>.broadcast();

  Stream<void> get changes => _changes.stream;

  /// SharedPreferences tersedia dan data benar-benar disimpan.
  bool get isPersistent => _prefs != null;

  /// Membaca disk (sekali saat inisialisasi); jika plugin tidak tersedia / dijeda, downgrade ke library kosong di memori.
  static Future<WatchStore> load() async {
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance()
          .timeout(_loadTimeout);
      return WatchStore._(
        prefs,
        _decodeList(prefs.getString(historyKey)),
        _decodeList(prefs.getString(favoritesKey)),
        deletedHistory: _decodeTombstones(prefs.getString(deletedHistoryKey)),
        deletedFavorites: _decodeTombstones(
          prefs.getString(deletedFavoritesKey),
        ),
      );
    } catch (_) {
      // MissingPluginException / TimeoutException: testing environment / plugin tidak
      // Register, gunakan fallback memory (providers side akan seed demo data).
      return WatchStore._(null, const <WatchSnapshot>[], const <WatchSnapshot>[]);
    }
  }

  /// Instance murni memori (untuk pengujian / penanaman penurunan kualitas), dapat dengan data awal.
  factory WatchStore.inMemory({
    List<WatchSnapshot> history = const <WatchSnapshot>[],
    List<WatchSnapshot> favorites = const <WatchSnapshot>[],
  }) {
    return WatchStore._(null, history, favorites);
  }

  /// Riwayat (salam bacaan-terbalik yang bersifat read-only).
  List<WatchSnapshot> history() => List<WatchSnapshot>.unmodifiable(_history);

  /// Koleksi (salan hanya-baca terbalik waktu).
  List<WatchSnapshot> favorites() =>
      List<WatchSnapshot>.unmodifiable(_favorites);

  /// Hapus tampilan bacaan-only (untuk sinkronisasi WebDAV).
  Map<String, int> deletedHistory() =>
      Map<String, int>.unmodifiable(_deletedHistory);

  Map<String, int> deletedFavorites() =>
      Map<String, int>.unmodifiable(_deletedFavorites);

  bool isFavorite(String seriesId) =>
      _favorites.any((WatchSnapshot e) => e.seriesId == seriesId);

  /// Lanjutkan menonton: item dengan riwayat dan belum selesai, diurutkan dari yang terbaru.
  List<WatchSnapshot> continueWatching() {
    return List<WatchSnapshot>.unmodifiable(
      <WatchSnapshot>[
        for (final WatchSnapshot entry in _history)
          if (entry.isInProgress) entry,
      ],
    );
  }

  /// Tulis / perbarui kemajuan pemutaran: hapus duplikat, urutkan waktu menurun, potong ke batas lalu simpan.
  ///
  /// Jika drama yang sama sudah ada, gabungkan dengan [mergeWatchSnapshot] bukan mengganti seluruhnya: saat pemutaran pertama
  /// Catatan placeholder `progress = 0` yang ditulis tidak akan menimpa kemajuan yang sudah ada di episode yang sama.
  Future<void> upsertHistory(WatchSnapshot entry) async {
    final int index = _history.indexWhere(
      (WatchSnapshot e) => e.seriesId == entry.seriesId,
    );
    if (index < 0) {
      _history.add(entry);
    } else {
      _history[index] = mergeWatchSnapshot(entry, _history[index]);
    }
    _sortByTime(_history);
    if (_history.length > historyLimit) {
      _history.removeRange(historyLimit, _history.length);
    }
    // Menonton ulang = menghidupkan kembali catatan ini, tanda kematian lama menjadi tidak berlaku.
    final bool revived = _deletedHistory.remove(entry.seriesId) != null;
    await _saveHistory();
    if (revived) {
      await _saveTombstones();
    }
    _notify();
  }

  Future<void> removeHistory(String seriesId) async {
    final int before = _history.length;
    _history.removeWhere((WatchSnapshot e) => e.seriesId == seriesId);
    if (_history.length == before) {
      return;
    }
    _deletedHistory[seriesId] = _now();
    await _saveHistory();
    await _saveTombstones();
    _notify();
  }

  Future<void> clearHistory() async {
    if (_history.isEmpty) {
      return;
    }
    final int now = _now();
    for (final WatchSnapshot entry in _history) {
      _deletedHistory[entry.seriesId] = now;
    }
    _history.clear();
    await _saveHistory();
    await _saveTombstones();
    _notify();
  }

  /// Toggle koleksi: jika belum dikoleksi, tambahkan (jika ada di riwayat, warisi kemajuan dan waktunya),
  /// Make collection order consistent with 'Continue Watching' context), remove if already collected.
  Future<void> toggleFavorite(WatchSnapshot entry) async {
    bool tombstoneChanged = false;
    if (isFavorite(entry.seriesId)) {
      _favorites.removeWhere(
        (WatchSnapshot e) => e.seriesId == entry.seriesId,
      );
      _deletedFavorites[entry.seriesId] = _now();
      tombstoneChanged = true;
    } else {
      WatchSnapshot merged = entry;
      for (final WatchSnapshot seen in _history) {
        if (seen.seriesId == entry.seriesId) {
          merged = entry.copyWith(
            lastEpisodeNumber: seen.lastEpisodeNumber,
            lastEpisodeTitle: seen.lastEpisodeTitle,
            progressSeconds: seen.progressSeconds,
            durationSeconds: seen.durationSeconds,
            lastWatchAt:
                entry.lastWatchAt > 0 ? entry.lastWatchAt : seen.lastWatchAt,
          );
          break;
        }
      }
      _favorites.add(merged);
      _sortByTime(_favorites);
      tombstoneChanged = _deletedFavorites.remove(entry.seriesId) != null;
    }
    await _saveFavorites();
    if (tombstoneChanged) {
      await _saveTombstones();
    }
    _notify();
  }

  Future<void> removeFavorite(String seriesId) async {
    final int before = _favorites.length;
    _favorites.removeWhere((WatchSnapshot e) => e.seriesId == seriesId);
    if (_favorites.length == before) {
      return;
    }
    _deletedFavorites[seriesId] = _now();
    await _saveFavorites();
    await _saveTombstones();
    _notify();
  }

  /// Terapkan hasil penggabungan cloud (WebDAV sync): seluruh list mengikuti dokumen yang digabungkan,
  /// Satu penulisan ke disk. Secara sengaja tidak memicu [changes]: data baru saja ditulis secara sinkron, tidak boleh memicu lagi
  /// Sinkronisasi otomatis; refresh UI dilakukan oleh sync controller invalidate provider.
  Future<void> applySyncedData({
    required List<WatchSnapshot> history,
    required List<WatchSnapshot> favorites,
    required Map<String, int> deletedHistory,
    required Map<String, int> deletedFavorites,
  }) async {
    _history = List<WatchSnapshot>.of(history);
    _favorites = List<WatchSnapshot>.of(favorites);
    _sortByTime(_history);
    _sortByTime(_favorites);
    if (_history.length > historyLimit) {
      _history.removeRange(historyLimit, _history.length);
    }
    _deletedHistory
      ..clear()
      ..addAll(deletedHistory);
    _deletedFavorites
      ..clear()
      ..addAll(deletedFavorites);
    await _saveHistory();
    await _saveFavorites();
    await _saveTombstones();
  }

  static int _now() => DateTime.now().millisecondsSinceEpoch;

  static void _sortByTime(List<WatchSnapshot> entries) {
    entries.sort(
      (WatchSnapshot a, WatchSnapshot b) => b.lastWatchAt.compareTo(
        a.lastWatchAt,
      ),
    );
  }

  Future<void> _saveHistory() async {
    final SharedPreferences? prefs = _prefs;
    if (prefs == null) {
      return;
    }
    await prefs.setString(historyKey, encodeEntries(_history));
  }

  Future<void> _saveFavorites() async {
    final SharedPreferences? prefs = _prefs;
    if (prefs == null) {
      return;
    }
    await prefs.setString(favoritesKey, encodeEntries(_favorites));
  }

  Future<void> _saveTombstones() async {
    _pruneTombstones();
    final SharedPreferences? prefs = _prefs;
    if (prefs == null) {
      return;
    }
    await prefs.setString(
      deletedHistoryKey,
      jsonEncode(_deletedHistory),
    );
    await prefs.setString(
      deletedFavoritesKey,
      jsonEncode(_deletedFavorites),
    );
  }

  /// Buang makam yang kedaluwarsa; juga bersihkan jika sudah dihidupkan (catatan lebih baru dari penghapusan) atau item tidak ada.
  void _pruneTombstones() {
    final int cutoff =
        DateTime.now().subtract(tombstoneRetention).millisecondsSinceEpoch;
    final Map<String, WatchSnapshot> historyById = <String, WatchSnapshot>{
      for (final WatchSnapshot entry in _history) entry.seriesId: entry,
    };
    final Map<String, WatchSnapshot> favoritesById = <String, WatchSnapshot>{
      for (final WatchSnapshot entry in _favorites) entry.seriesId: entry,
    };
    _deletedHistory.removeWhere((String id, int deletedAt) {
      if (deletedAt < cutoff) {
        return true;
      }
      final WatchSnapshot? record = historyById[id];
      return record != null && record.lastWatchAt >= deletedAt;
    });
    _deletedFavorites.removeWhere((String id, int deletedAt) {
      if (deletedAt < cutoff) {
        return true;
      }
      final WatchSnapshot? record = favoritesById[id];
      return record != null && record.lastWatchAt >= deletedAt;
    });
  }

  void _notify() {
    if (_changes.isClosed) {
      return;
    }
    _changes.add(null);
  }

  /// Daftar item → menyimpan string (format digunakan kembali untuk tes penanaman benih).
  static String encodeEntries(List<WatchSnapshot> entries) {
    return jsonEncode(
      <Object>[for (final WatchSnapshot entry in entries) entry.toJson()],
    );
  }

  static Map<String, int> _decodeTombstones(String? raw) {
    if (raw == null || raw.isEmpty) {
      return const <String, int>{};
    }
    try {
      final Object? decoded = jsonDecode(raw);
      if (decoded is Map) {
        return <String, int>{
          for (final MapEntry<Object?, Object?> entry in decoded.entries)
            if (entry.key is String && entry.value is num)
              entry.key! as String: (entry.value! as num).toInt(),
        };
      }
    } on FormatException {
      // Data kotor diperlakukan sebagai kosong.
    }
    return const <String, int>{};
  }

  static List<WatchSnapshot> _decodeList(String? raw) {
    if (raw == null || raw.isEmpty) {
      return const <WatchSnapshot>[];
    }
    try {
      final Object? decoded = jsonDecode(raw);
      if (decoded is List) {
        return <WatchSnapshot>[
          for (final Object? item in decoded)
            if (item is Map)
              WatchSnapshot.fromJson(item.cast<String, Object?>()),
        ];
      }
    } on FormatException {
      // Data kotor diperlakukan sebagai kosong, menunggu penulisan baru untuk menimpanya.
    } on TypeError {
      // Seperti di atas: JSON dengan tipe data yang tidak valid tidak boleh merusak pembacaan.
    }
    return const <WatchSnapshot>[];
  }
}
