import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'download_ids.dart';

/// Indeks lokal unduhan: pindai setiap root yang dikenal, baca `meta.json` + enumerasi file jadi.
///
/// konvensi direktori lihat `download/download_paths.dart`. Setengah jadi `.part` tidak masuk indeks;
/// Setengah jadi lebih dari 24 jam dianggap residu terputus, dibersihkan saat pemindaian.
class DownloadStore {
  DownloadStore(this._roots);

  final List<String> _roots;

  /// Pindai semua direktori akar yang diketahui, ringkas berdasarkan dramaId; Ketika dramaId sama muncul di beberapa direktori akar
  /// Menggabungkan episode terpisah (skenario di mana sebagian diunduh sebelum dan sesudah pergantian direktori kustom dan default).
  Future<DownloadSnapshot> scan() async {
    final Map<String, DownloadedDrama> dramas = <String, DownloadedDrama>{};
    for (final String root in _roots) {
      final Directory rootDir = Directory(root);
      if (!await rootDir.exists()) {
        continue;
      }
      await for (final FileSystemEntity entry in rootDir.list()) {
        if (entry is! Directory) {
          continue;
        }
        final DownloadedDrama? drama = await _scanDrama(root, entry.path);
        if (drama == null) {
          continue;
        }
        final DownloadedDrama? existing = dramas[drama.id];
        if (existing == null) {
          dramas[drama.id] = drama;
        } else {
          dramas[drama.id] = existing.mergeEpisodes(drama);
        }
      }
    }
    final List<DownloadedDrama> list = dramas.values.toList()
      ..sort((a, b) => a.title.compareTo(b.title));
    return DownloadSnapshot(dramas: list);
  }

  Future<DownloadedDrama?> _scanDrama(String root, String dirPath) async {
    final String id = dirPath.split(Platform.pathSeparator).last;
    final File metaFile = File(
      '$dirPath${Platform.pathSeparator}meta.json',
    );
    // Hanya mengenali direktori drama yang kita tulis sendiri (harus ada meta.json): mencegah direktori pengguna yang
    // Folder mp4 yang tidak terkait justru ditampilkan sebagai episode dan bisa dihapus.
    if (!await metaFile.exists()) {
      return null;
    }
    String title = id;
    List<int> seed = const <int>[];
    Map<String, int> numbers = const <String, int>{};
    if (await metaFile.exists()) {
      try {
        final Map<String, dynamic> meta =
            jsonDecode(await metaFile.readAsString()) as Map<String, dynamic>;
        title = meta['title'] is String ? meta['title'] as String : title;
        if (meta['coverSeed'] is List) {
          seed = <int>[
            for (final Object? v in meta['coverSeed'] as List)
              if (v is int) v,
          ];
        }
        if (meta['episodes'] is List) {
          numbers = <String, int>{
            for (final Object? item in meta['episodes'] as List)
              if (item is Map && item['id'] is String && item['number'] is int)
                item['id'] as String: item['number'] as int,
          };
        }
      } catch (_) {
        // meta rusak ditampilkan berdasarkan nama direktori, tidak mempengaruhi ketersediaan file yang sudah diunduh.
      }
    }
    final Map<String, DownloadedEpisode> episodes = <String, DownloadedEpisode>{};
    await for (final FileSystemEntity entry in Directory(dirPath).list()) {
      if (entry is! File) {
        continue;
      }
      final String name = entry.path.split(Platform.pathSeparator).last;
      if (name == 'meta.json') {
        continue;
      }
      if (name.endsWith('.part')) {
        unawaitedCleanup(entry);
        continue;
      }
      if (!name.endsWith('.mp4')) {
        continue;
      }
      final String episodeId = name.substring(0, name.length - 4);
      final int stat = (await entry.stat()).size;
      bool inGallery = false;
      try {
        final File marker = File('$dirPath${Platform.pathSeparator}$episodeId.mp4.gallery');
        inGallery = await marker.exists();
      } catch (_) {
        // Penanda tak terbaca: anggap belum diekspor (mungkin diekspor lagi).
      }
      episodes[episodeId] = DownloadedEpisode(
        episodeId: episodeId,
        sizeBytes: stat,
        number: numbers[episodeId] ?? 0,
        inGallery: inGallery,
      );
    }
    if (episodes.isEmpty) {
      return null;
    }
    return DownloadedDrama(
      id: id,
      title: title,
      coverSeed: seed,
      episodes: Map<String, DownloadedEpisode>.of(episodes),
    );
  }

  /// Pembersihan tertunda untuk setengah hasil: tugas yang sedang berlangsung mungkin masih memegang pegangan, jika tidak bisa dihapus biarkan saja.
  static void unawaitedCleanup(File part) {
    Future<void>(() async {
      try {
        final DateTime modified = (await part.stat()).modified;
        if (DateTime.now().difference(modified) > const Duration(hours: 24)) {
          await part.delete();
        }
      } catch (_) {}
    });
  }

  /// Path file hasil (ekstensi .mp4 tetap). Path segment pertama melalui [DownloadIds], jika tidak dapat dibentuk
  /// Path yang melampaui batas.
  static String episodePath(String root, String dramaId, String episodeId) {
    DownloadIds.requireNoTraversal(dramaId);
    DownloadIds.requireNoTraversal(episodeId);
    return '$root${Platform.pathSeparator}$dramaId'
        '${Platform.pathSeparator}$episodeId.mp4';
  }

  /// Tulis `meta.json` (judul drama + warna sampul seed + nomor episode), tambahkan catatan episode saat mengunduh episode baru.
  /// Saat mengunduh episode dari drama yang sama secara bersamaan, operasi baca/tulis pada meta.json diserialkan melalui [_metaLocks].
  static Future<void> writeMeta(
    String root,
    String dramaId, {
    required String title,
    required List<int> coverSeed,
    required String episodeId,
    required int episodeNumber,
  }) async {
    // ID di sini berasal dari API remote, paling ketat; tidak sesuai langsung gagal, tidak buat direktori apa pun.
    DownloadIds.requireSafeId(dramaId);
    DownloadIds.requireSafeId(episodeId);
    final File meta = File(
      '$root${Platform.pathSeparator}$dramaId'
      '${Platform.pathSeparator}meta.json',
    );
    final Future<void> pending =
        _metaLocks[meta.path] ?? Future<void>.value();
    final Future<void> next = pending.then(
      (_) => _writeMetaLocked(meta, title, coverSeed, episodeId, episodeNumber),
    );
    _metaLocks[meta.path] = next.whenComplete(() {
      // Bersihkan kunci setelah chain tugas selesai, hindari bertahan lama.
      if (identical(_metaLocks[meta.path], next)) {
        _metaLocks.remove(meta.path);
      }
    });
    return next;
  }

  static Future<void> _writeMetaLocked(
    File meta,
    String title,
    List<int> coverSeed,
    String episodeId,
    int episodeNumber,
  ) async {
    await meta.parent.create(recursive: true);
    Map<String, dynamic> data = <String, dynamic>{};
    if (await meta.exists()) {
      try {
        final Object? decoded = jsonDecode(await meta.readAsString());
        if (decoded is Map<String, dynamic>) {
          data = decoded;
        }
      } catch (_) {}
    }
    data['title'] = title;
    data['coverSeed'] = coverSeed;
    final List<dynamic> episodes =
        data['episodes'] is List ? data['episodes'] as List<dynamic> : <dynamic>[];
    final bool recorded = episodes.any(
      (Object? item) => item is Map && item['id'] == episodeId,
    );
    if (!recorded) {
      episodes.add(<String, dynamic>{
        'id': episodeId,
        'number': episodeNumber,
      });
    }
    data['episodes'] = episodes;
    await meta.writeAsString(jsonEncode(data));
  }

  /// Hapus file hasil dari satu episode; setelah dihapus, direktori drama tidak memiliki episode lain (termasuk yang sedang diunduh `.part`)
  /// bersihkan bersama dengan direktori. Jika direktori masih berisi `.part`, itu menunjukkan episode yang sedang diunduh untuk drama yang sama, jadi pertahankan direktorinya
  /// Hindari mengganggu proses penulisan disk yang sedang berlangsung.
  static Future<void> deleteEpisode(
    String root,
    String dramaId,
    String episodeId,
  ) async {
    DownloadIds.requireNoTraversal(dramaId);
    final Directory dramaDir =
        Directory('$root${Platform.pathSeparator}$dramaId');
    final File file = File(episodePath(root, dramaId, episodeId));
    if (await file.exists()) {
      await file.delete();
    }
    bool hasOthers = false;
    if (await dramaDir.exists()) {
      await for (final FileSystemEntity entry in dramaDir.list()) {
        if (entry is File &&
            (entry.path.endsWith('.mp4') || entry.path.endsWith('.part'))) {
          hasOthers = true;
          break;
        }
      }
      if (!hasOthers) {
        await dramaDir.delete(recursive: true);
      }
    }
  }

  /// Meta.json dari satu direktori drama ditulis dengan kunci: saat mengunduh beberapa episode dari drama yang sama secara bersamaan, operasi baca/tulis diserialkan untuk mencegah konflik.
  /// Hindari tulisan menimpa tulisan sebelumnya yang menyebabkan hilangnya riwayat episode.
  static final Map<String, Future<void>> _metaLocks =
      <String, Future<void>>{};
}

@immutable
class DownloadedEpisode {
  const DownloadedEpisode({
    required this.episodeId,
    required this.sizeBytes,
    this.number = 0,
    this.inGallery = false,
  });

  final String episodeId;
  final int sizeBytes;

  /// Nomor episode (dicatat di meta.json); 0 berarti data lama tidak tercatat, saat ditampilkan menjadi 'episode tidak diketahui'.
  final int number;

  /// true bila file sudah diekspor ke galeri sistem (ada penanda .gallery).
  final bool inGallery;
}

@immutable
class DownloadedDrama {
  const DownloadedDrama({
    required this.id,
    required this.title,
    required this.coverSeed,
    required this.episodes,
  });

  final String id;
  final String title;

  /// Seed gradien tiga warna untuk sampul (URL sampul nyata dengan tanda tangan akan kedaluwarsa, dipilih/dipilih ulang sama dengan riwayat menonton).
  final List<int> coverSeed;
  final Map<String, DownloadedEpisode> episodes;

  bool hasEpisode(String episodeId) => episodes.containsKey(episodeId);

  /// Menggabungkan drama dengan id yang sama dari direktori lain yang dipindai: episode diambil dari gabungan (id yang sama diambil dari yang dipindai pertama),
  /// Judul / sampul menggunakan nilai yang ada (untuk drama yang sama, meta konten di dua direktori akar sama).
  DownloadedDrama mergeEpisodes(DownloadedDrama other) {
    final Map<String, DownloadedEpisode> merged =
        Map<String, DownloadedEpisode>.of(episodes);
    for (final MapEntry<String, DownloadedEpisode> entry in other.episodes.entries) {
      merged.putIfAbsent(entry.key, () => entry.value);
    }
    return DownloadedDrama(
      id: id,
      title: title,
      coverSeed: coverSeed,
      episodes: merged,
    );
  }
}

@immutable
class DownloadSnapshot {
  const DownloadSnapshot({required this.dramas});

  final List<DownloadedDrama> dramas;

  bool hasEpisode(String dramaId, String episodeId) => dramas.any(
        (DownloadedDrama d) => d.id == dramaId && d.hasEpisode(episodeId),
      );
}
