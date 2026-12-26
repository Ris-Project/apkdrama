import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

/// Karakter China/Jepang (CJK ideograf + kana) penanda teks yang perlu
/// diterjemahkan. Judul/deskripsi server mayoritas ideograf; teks Latin
/// langsung lolos tanpa jaringan.
final RegExp kCjkPattern = RegExp(
  r'[\u3040-\u30FF\u3400-\u4DBF\u4E00-\u9FFF\uF900-\uFAFF]',
);

/// Cek cepat: apakah [text] mengandung karakter CJK sehingga perlu diterjemahkan.
bool hasChinese(String? text) {
  final String value = text ?? '';
  if (value.isEmpty) {
    return false;
  }
  return kCjkPattern.hasMatch(value);
}

/// Layanan terjemahan teks server (China) → Bahasa Indonesia.
///
/// Endpoint: translate.googleapis.com "client=gtx" — tanpa API key, cukup
/// untuk judul/deskripsi/danmaku. Semua hasil tersimpan permanen di cache
/// disk (translate_cache.json) sehingga teks yang sama tidak pernah
/// diterjemahkan dua kali: buka pertama sedikit menunggu, buka berikutnya
/// instan. Gagal jaringan mengembalikan teks asli (UI tetap tampil).
class TranslateService {
  TranslateService._();

  static TranslateService instance = TranslateService._();

  /// Pengujian: injeksi fungsi fetch agar tidak menyentuh jaringan/disk.
  @visibleForTesting
  TranslateService.forTesting(this._translateForTesting);

  /// Ketika diisi, terjemahan selalu lewat sini (tanpa HTTP).
  Future<String?> Function(String text)? _translateForTesting;

  static const String _cacheFileName = 'translate_cache.json';
  static const Duration _timeout = Duration(seconds: 8);
  static const Duration _saveDebounce = Duration(milliseconds: 800);

  /// Batas panjang satu permintaan; judul/deskripsi jauh di bawah ini.
  static const int _maxQueryChars = 1800;

  /// Cache memori: "teks" → hasil Indonesia. Terisi dari disk saat init.
  final Map<String, String> _memory = <String, String>{};

  /// Permintaan yang sedang berjalan per teks: dedupe kartu duplikat.
  final Map<String, Future<String>> _inFlight = <String, Future<String>>{};

  /// Flag har disk cache perlu ditulis lagi.
  bool _dirty = false;
  Timer? _saveTimer;
  Future<void>? _loader;

  /// Semafor sederhana: maksimal permintaan HTTP paralel ke endpoint
  /// terjemahan. Kartu beranda bisa memicu ~30 terjemahan sekaligus saat
  /// buka pertama; tanpa batas ini Google bisa membalas 429.
  static const int _maxConcurrent = 4;
  int _active = 0;
  final List<Completer<void>> _queue = <Completer<void>>[];

  Future<void> _acquire() {
    if (_active < _maxConcurrent) {
      _active++;
      return Future<void>.value();
    }
    final Completer<void> waiter = Completer<void>();
    _queue.add(waiter);
    return waiter.future;
  }

  void _release() {
    if (_queue.isNotEmpty) {
      _queue.removeAt(0).complete();
      return;
    }
    _active = (_active - 1).clamp(0, _maxConcurrent);
  }

  /// Host layanan terjemahan, dicoba berurutan: host pertama yang sukses
  /// dipakai. Google kadang memblokir/membatasi satu host (429 / jaringan
  /// seluler tertentu); ketiganya melayani path & format respons yang sama.
  static const List<String> _translateHosts = <String>[
    'translate.googleapis.com',
    'translate.google.com',
    'clients5.google.com',
  ];

  /// Kandidat endpoint untuk [text]: satu per host, urutan tetap.
  @visibleForTesting
  List<Uri> endpointCandidatesFor(String text) => <Uri>[
        for (final String host in _translateHosts)
          Uri.https(
            host,
            '/translate_a/single',
            <String, String>{
              'client': 'gtx',
              'sl': 'auto',
              'tl': 'id',
              'dt': 't',
              'q': text,
            },
          ),
      ];

  /// Endpoint utama (dipertahankan untuk pengujian).
  @visibleForTesting
  Uri endpointFor(String text) => endpointCandidatesFor(text).first;

  /// Terjemahkan satu teks. Selalu selesai (tidak melempar): gagal jaringan
  /// mengembalikan teks asli.
  Future<String> translate(String text) async {
    final String source = text.trim();
    if (source.isEmpty || !hasChinese(source)) {
      return text;
    }
    final String? cached = _memory[source];
    if (cached != null) {
      return cached;
    }
    final Future<String>? pending = _inFlight[source];
    if (pending != null) {
      return pending;
    }
    final Future<String> task = _run(source);
    _inFlight[source] = task;
    try {
      return await task;
    } finally {
      _inFlight.remove(source);
    }
  }

  Future<String> _run(String source) async {
    final Future<String?> Function(String)? injected = _translateForTesting;
    String result = source;
    if (injected != null) {
      result = await injected(source) ?? source;
    } else {
      try {
        await _acquire();
        try {
          result = await _fetch(source) ?? source;
        } finally {
          _release();
        }
      } catch (_) {
        return source;
      }
    }
    if (result != source) {
      _memory[source] = result;
      _markDirty();
    }
    return result;
  }

  Future<String?> _fetch(String source) async {
    await _ensureLoaded();
    final String query = source.length > _maxQueryChars
        ? source.substring(0, _maxQueryChars)
        : source;
    // Coba tiap host berurutan; host pertama yang menjawab menang. Semua
    // host memakai path & format respons identik, parsing cukup sekali.
    for (final Uri endpoint in endpointCandidatesFor(query)) {
      try {
        final http.Response response =
            await http.get(endpoint).timeout(_timeout);
        if (response.statusCode != 200) {
          continue;
        }
        final String? text = _parseSingleResponse(response.bodyBytes);
        if (text != null) {
          return text;
        }
      } catch (_) {
        // Host ini gagal (jaringan/limit): coba host berikutnya.
      }
    }
    return null;
  }

  /// Parse respons `/translate_a/single` (client=gtx): list bersarang,
  /// chunk pertama tiap segmen menyusun hasil akhir. Null bila bentuknya
  /// tidak dikenal / hasil kosong.
  String? _parseSingleResponse(List<int> bodyBytes) {
    try {
      final dynamic body = jsonDecode(utf8.decode(bodyBytes));
      final List<dynamic>? chunks = body is List && body.isNotEmpty
          ? body.first as List<dynamic>?
          : null;
      if (chunks == null || chunks.isEmpty) {
        return null;
      }
      final StringBuffer translated = StringBuffer();
      for (final dynamic chunk in chunks) {
        if (chunk is List && chunk.isNotEmpty && chunk.first is String) {
          translated.write(chunk.first as String);
        }
      }
      final String text = translated.toString().trim();
      return text.isEmpty ? null : text;
    } catch (_) {
      return null;
    }
  }

  /// Terjemahkan banyak teks sekaligus (judul hasil pencarian, danmaku…).
  /// Urutan hasil sama dengan input; teks gagal tetap teks asli.
  ///
  /// [maxItems] membatasi jumlah terjemahan (sisanya teks asli) agar
  /// halaman panjang tidak menghantam endpoint terlalu keras.
  Future<List<String>> translateAll(
    Iterable<String> texts, {
    int concurrency = 5,
    int maxItems = 150,
  }) async {
    final List<String> source = texts.toList(growable: false);
    final List<String> targets = <String>[
      for (final String text in source) if (hasChinese(text)) text,
    ];
    final List<String> selected = targets.take(maxItems).toList();
    final Map<String, String> done = <String, String>{};
    int cursor = 0;
    Future<void> worker() async {
      while (cursor < selected.length) {
        final int index = cursor++;
        final String text = selected[index];
        try {
          done[text] = await translate(text);
        } catch (_) {
          // translate() sendiri tidak melempar; jaga-jaga saja.
        }
      }
    }
    await Future.wait<void>(<Future<void>>[
      for (int i = 0; i < concurrency && i < selected.length; i++) worker(),
    ]);
    return <String>[
      for (final String text in source) done[text] ?? text,
    ];
  }

  // ---------------------------------------------------------------------------
  // Cache disk: satu file JSON {teks: terjemahan}, tulis atomik + debounce.
  // ---------------------------------------------------------------------------

  void _markDirty() {
    _dirty = true;
    _saveTimer ??= Timer(_saveDebounce, () {
      _saveTimer = null;
      unawaited(_flush());
    });
  }

  @visibleForTesting
  Directory? cacheDirectoryOverride;

  Future<void> _ensureLoaded() {
    return _loader ??= _load();
  }

  Future<void> _load() async {
    try {
      final Directory base = cacheDirectoryOverride ??
          await getApplicationSupportDirectory();
      final File file = File(
        '${base.path}${Platform.pathSeparator}$_cacheFileName',
      );
      if (await file.exists()) {
        final String raw = await file.readAsString();
        final dynamic doc = jsonDecode(raw);
        if (doc is Map<String, dynamic>) {
          _memory.addEntries(<MapEntry<String, String>>[
            for (final MapEntry<String, dynamic> entry in doc.entries)
              if (entry.value is String)
                MapEntry<String, String>(entry.key, entry.value as String),
          ]);
        }
      }
    } catch (_) {
      // Cache rusak / belum ada: mulai kosong saja.
    }
  }

  Future<void> _flush() async {
    if (!_dirty) {
      return;
    }
    _dirty = false;
    try {
      final Directory base = cacheDirectoryOverride ??
          await getApplicationSupportDirectory();
      await base.create(recursive: true);
      final File file = File(
        '${base.path}${Platform.pathSeparator}$_cacheFileName',
      );
      final File tmp = File('${file.path}.tmp');
      await tmp.writeAsString(jsonEncode(_memory));
      await tmp.rename(file.path);
    } catch (_) {
      // Gagal tulis cache tidak fatal: terjemahan berikutnya dicoba ulang.
    }
  }

  /// Simpan cache disk sekarang (dipanggil saat app background/diakhiri).
  Future<void> flush() {
    _saveTimer?.cancel();
    _saveTimer = null;
    return _flush();
  }
}
