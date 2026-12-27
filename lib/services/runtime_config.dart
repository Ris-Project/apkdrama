import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../app_state/project_info.dart';
import 'diagnostic_log.dart';

/// Kanal resolve pemutaran.
///
/// Izin resolve pemutaran server beralih antar kanal menurut jam, keadaan satu kanal bisa dipakai kanal lain kosong total
/// Sudah berulang kali muncul. Karena itu kanal tidak di-hardcode di kode, melainkan ditentukan remote oleh `runtime.json` di repo,
/// Ganti kanal tidak perlu rilis ulang.
enum PlaybackChannel {
  /// Rantai fallback: V5 → video_tab → antarmuka pemutaran lama.
  auto(''),

  /// Hanya menggunakan API klien V5.
  v5('v5'),

  /// Hanya menggunakan channel video_tab.
  videoTab('video_tab'),

  /// Hanya menggunakan API pemutaran lama.
  legacy('legacy');

  const PlaybackChannel(this.wire);

  /// nilai yang dikirimkan ke SDK `resolvePlayback(channel:)`.
  final String wire;

  /// Parsing string dari konfigurasi menjadi channel; nilai yang tidak dikenali akan dianggap sebagai [auto],
  /// Saat konfigurasi salah, lebih baik fallback daripada tidak bisa memutar episode pun.
  static PlaybackChannel parse(Object? raw) {
    if (raw is! String) {
      return PlaybackChannel.auto;
    }
    switch (raw.trim().toLowerCase()) {
      case 'v5':
        return PlaybackChannel.v5;
      case 'video_tab':
      case 'videotab':
      case 'tab':
        return PlaybackChannel.videoTab;
      case 'legacy':
      case 'video_model':
        return PlaybackChannel.legacy;
      default:
        return PlaybackChannel.auto;
    }
  }
}

/// Konfigurasi runtime remote (`runtime.json`).
///
/// Hanya menampung toggle yang "mengubah satu baris bisa mengubah perilaku online", saat ini hanya kanal resolve pemutaran.
/// Saat mengambil konfigurasi gagal atau kedaluwarsa memakai cache terakhir; tanpa cache berarti rantai fallback default — dalam kondisi apa pun
/// tidak boleh ada yang mengganggu startup karena konfigurasi tidak bisa didapat.
///
/// ```json
/// {"playback": {"channel": "video_tab"}}
/// ```
class RuntimeConfig {
  const RuntimeConfig._();

  /// Konfigurasi alamat kandidat, dengan rantai mirror yang sama seperti `updates.json`: xget langsung paling cepat,
  /// jsDelivr double node fallback, baru kemudian ke GitHub raw official address.
  static List<String> urls({required String owner, required String repo}) {
    return <String>[
      'https://xget.xi-xu.me/gh/$owner/$repo/raw/master/runtime.json',
      'https://cdn.jsdelivr.net/gh/$owner/$repo@master/runtime.json',
      'https://fastly.jsdelivr.net/gh/$owner/$repo@master/runtime.json',
      'https://raw.githubusercontent.com/$owner/$repo/master/runtime.json',
    ];
  }

  /// Saluran akses yang aktif saat ini. UI dan lapisan repositori membaca notifier ini secara langsung.
  static final ValueNotifier<PlaybackChannel> playbackChannel =
      ValueNotifier<PlaybackChannel>(PlaybackChannel.auto);

  /// Layanan tanda tangan bawaan default: bisa digunakan bahkan jika konfigurasi jaringan tidak pernah terunduh (instalasi baru + tidak terjangkau).
  /// Nilainya sama seperti di runtime.json dan merupakan informasi publik; dibuat internal hanya sebagai fallback dan tidak menambah eksposur.
  static const String defaultSignerUrl = 'https://sign.sxuan.top';
  static const String defaultSignerToken = 'f7b63fb1844479983bb1c01c46919de2d11ddc9a979f0b4a720964fa05a048d3';

  /// openhongguo-signer signature service address; when empty, use built-in SDK signature.
  ///
  /// 2026-12-02 verifikasi packet capture: server hanya mengenali x-medusa yang dihasilkan oleh layanan penandatanganan (nyata libmetasec),
  /// Tanda tangan bawaan akan dianggap kosong. Jalankan layanan tanda tangan dan isi alamat di runtime.json untuk memulihkan.
  static final ValueNotifier<String> signerUrl =
      ValueNotifier<String>(defaultSignerUrl);

  /// Token layanan penandatanganan; kosongkan jika SIGNER_TOKEN tidak diaktifkan di server.
  static final ValueNotifier<String> signerToken =
      ValueNotifier<String>(defaultSignerToken);

  /// Permintaan mana yang diserahkan ke layanan penandatanganan: `playback` (default, hanya tanda tangan URL pemutaran) atau `all`.
  /// direktori, detail, dan danmaku cukup dengan signature bawaan; server hanya membatasi pemutaran; hanya menandai pemutaran dapat membuat signature
  /// Volume permintaan dikurangi sekitar 30%.
  static final ValueNotifier<String> signerScope =
      ValueNotifier<String>(defaultSignerScope);

  static const String defaultSignerScope = 'playback';

  static const String _channelKey = 'runtime.playbackChannel.v2';
  static const String _fetchedAtKey = 'runtime.playbackChannel.fetchedAt.v2';
  static const String _signerUrlKey = 'runtime.signerUrl.v2';
  static const String _signerTokenKey = 'runtime.signerToken.v2';
  static const String _signerScopeKey = 'runtime.signerScope.v2';
  static const Duration _ttl = Duration(hours: 6);

  /// Untuk pengujian: Timpa implementasi pengambilan konfigurasi untuk menghindari jaringan nyata di unit test.
  @visibleForTesting
  static Future<String?> Function(Uri uri)? fetchOverride;
  static const Duration _timeout = Duration(seconds: 8);

  /// Ambil konfigurasi sekali dan terapkan.
  ///
  /// Terapkan cache terlebih dahulu (juga ada nilai saat offline), jika cache belum kedaluwarsa dan bukan refresh paksa, kembalikan langsung;
  /// Jika tidak, coba sesuai urutan [urls], alamat pertama yang berhasil di-parse akan digunakan.
  /// [fetch] dan [now] hanya untuk injeksi pengujian.
  /// Hanya terapkan konfigurasi dari cache disk, tidak kirim permintaan apa pun. Tunggu ini sebelum runApp saat start,
  /// pastikan alamat layanan tanda tangan sudah didapat saat membuat SDK client (seluruh sesi akan menggunakan tanda tangan bawaan jika tidak).
  static Future<void> applyCached() async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    final String? cached = prefs.getString(_channelKey);
    if (cached != null) {
      _apply(PlaybackChannel.parse(cached));
    }
    final String? url = prefs.getString(_signerUrlKey);
    if (url != null) {
      signerUrl.value = url;
    }
    final String? token = prefs.getString(_signerTokenKey);
    if (token != null) {
      signerToken.value = token;
    }
    final String? scope = prefs.getString(_signerScopeKey);
    if (scope != null && scope.trim().isNotEmpty) {
      signerScope.value = scope.trim();
    }
    _cacheApplied = true;
  }

  static bool _cacheApplied = false;

  /// Tunggu konfigurasi siap sebelum membuat klien SDK: kembalikan langsung jika ada cache; tidak ada cache tunggu paling lama
  /// [timeout] untuk mengambil konfigurasi (startup pertama pengguna baru mengikuti ini, untuk menghindari menggunakan tanda tangan bawaan seluruhnya).
  static Future<void> ready({
    Duration timeout = const Duration(seconds: 4),
    Future<String?> Function(Uri uri)? fetch,
  }) async {
    if (!_cacheApplied) {
      await applyCached();
    }
    if (signerUrl.value.isNotEmpty) {
      return;
    }
    try {
      await load(fetch: fetch).timeout(timeout);
    } catch (_) {
      // Timeout atau gagal tidak memblok startup: saat tidak ada layanan penandatanganan, gunakan penandatanganan bawaan.
    }
  }

  /// Hapus cache dan ambil ulang segera; digunakan untuk tombol 'Segarkan Konfigurasi Runtime' di halaman pengaturan.
  static Future<void> refreshNow({
    Future<String?> Function(Uri uri)? fetch,
    DateTime Function()? now,
  }) async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.remove(_channelKey);
    await prefs.remove(_fetchedAtKey);
    await prefs.remove(_signerUrlKey);
    await prefs.remove(_signerTokenKey);
    await prefs.remove(_signerScopeKey);
    signerUrl.value = defaultSignerUrl;
    signerToken.value = defaultSignerToken;
    signerScope.value = defaultSignerScope;
    playbackChannel.value = PlaybackChannel.auto;
    await load(force: true, fetch: fetch, now: now);
  }

  static Future<void> load({
    bool force = false,
    Future<String?> Function(Uri uri)? fetch,
    DateTime Function()? now,
  }) async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    final DateTime current = (now ?? DateTime.now)();
    if (!_cacheApplied) {
      await applyCached();
    }
    final String? cached = prefs.getString(_channelKey);
    final int fetchedAt = prefs.getInt(_fetchedAtKey) ?? 0;
    final bool fresh = current.millisecondsSinceEpoch - fetchedAt <
        _ttl.inMilliseconds;
    if (!force && cached != null && fresh) {
      return;
    }
    final Future<String?> Function(Uri uri) request =
        fetch ?? fetchOverride ?? _httpGet;
    for (final String url in urls(
      owner: projectRepoOwner,
      repo: projectRepoName,
    )) {
      try {
        final String? body = await request(Uri.parse(url));
        final String? raw = _channelValue(body);
        final String? signer = _signerField(body, 'url');
        final String scopeValue = (_signerField(body, 'scope') ?? '').trim();
        if (raw == null && signer == null && scopeValue.isEmpty) {
          continue;
        }
        if (raw != null) {
          _apply(PlaybackChannel.parse(raw));
          await prefs.setString(_channelKey, raw);
        }
        if (signer != null) {
          signerUrl.value = signer.trim();
          await prefs.setString(_signerUrlKey, signerUrl.value);
          final String token = (_signerField(body, 'token') ?? '').trim();
          signerToken.value = token;
          await prefs.setString(_signerTokenKey, token);
        }
        if (scopeValue.isNotEmpty) {
          signerScope.value = scopeValue;
          await prefs.setString(_signerScopeKey, scopeValue);
        }
        await prefs.setInt(_fetchedAtKey, current.millisecondsSinceEpoch);
        // Apakah konfigurasi terambil atau tidak adalah sinyal kunci untuk verifikasi remote switch aktif atau tidak, log untuk diagnostik.
        DiagnosticLog.instance.record('runtime_config', {'ok': true});
        return;
      } catch (error) {
        debugPrint('Gagal membaca runtime.json $url: $error');
      }
    }
    DiagnosticLog.instance.record('runtime_config', {'ok': false});
  }

  /// Ambil `signer.<field>` dari isi konfigurasi; kembalikan null bila struktur tidak valid.
  static String? _signerField(String? body, String field) {
    if (body == null || body.trim().isEmpty) {
      return null;
    }
    try {
      final Object? decoded = jsonDecode(body);
      if (decoded is! Map) {
        return null;
      }
      final Object? signer = decoded['signer'];
      if (signer is! Map) {
        return null;
      }
      final Object? value = signer[field];
      return value is String ? value : null;
    } catch (_) {
      return null;
    }
  }

  /// Ambil `playback.channel` dari isi konfigurasi; kembalikan null bila struktur tidak valid.
  static String? _channelValue(String? body) {
    if (body == null || body.trim().isEmpty) {
      return null;
    }
    try {
      final Object? decoded = jsonDecode(body);
      if (decoded is! Map) {
        return null;
      }
      final Object? playback = decoded['playback'];
      if (playback is! Map) {
        return null;
      }
      final Object? channel = playback['channel'];
      return channel is String ? channel : null;
    } catch (_) {
      return null;
    }
  }

  static void _apply(PlaybackChannel channel) {
    if (playbackChannel.value != channel) {
      playbackChannel.value = channel;
    }
  }

  static Future<String?> _httpGet(Uri uri) async {
    final HttpClient client = HttpClient()..connectionTimeout = _timeout;
    try {
      final HttpClientRequest request =
          await client.getUrl(uri).timeout(_timeout);
      final HttpClientResponse response =
          await request.close().timeout(_timeout);
      if (response.statusCode != HttpStatus.ok) {
        return null;
      }
      return await response.transform(utf8.decoder).join().timeout(_timeout);
    } finally {
      client.close(force: true);
    }
  }

  /// Untuk pengujian: kembalikan channel ke nilai default dan bersihkan status memori.
  @visibleForTesting
  static void resetForTest() {
    playbackChannel.value = PlaybackChannel.auto;
    signerUrl.value = defaultSignerUrl;
    signerToken.value = defaultSignerToken;
    signerScope.value = defaultSignerScope;
    _cacheApplied = false;
  }
}
