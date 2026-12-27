import 'dart:async';
import 'dart:io';

import 'package:shared_preferences/shared_preferences.dart';

import '../app_state/project_info.dart';
import 'device_profile.dart';
import 'update_manifest.dart';
import 'update_mirrors.dart';
import 'update_service.dart';

/// Menjalankan speedtest tiga mirror unduhan di latar belakang saat start, diurutkan menurut "total waktu mendapat data probe 512KB".
///
/// - Total waktu memuat latensi byte pertama dan kecepatan transfer, sesuai "latensi terendah, unduhan tercepat";
/// - Hasil di-cache 6 jam, menghindari boros kuota tiap start;
/// - Saat semua mirror gagal tidak menulis cache, dicoba ulang saat start berikutnya;
/// - Saat unduhan mulai dan speedtest masih berjalan, [_preferredOrder] menunggu maksimal 4 detik.
class UpdateMirrorProbe {
  const UpdateMirrorProbe._();

  static const String _cOrder = 'update.mirrorOrder';
  static const String _cProbedAt = 'update.mirrorProbedAt';
  static const Duration _cacheWindow = Duration(hours: 6);
  static const int _probeBytes = 512 * 1024;
  static const Duration _probeTimeout = Duration(seconds: 8);
  static const Duration _downloadWait = Duration(seconds: 4);

  static Future<void>? _running;

  /// Dipanggil saat aplikasi mulai; hanya satu tes kecepatan yang berjalan pada satu waktu.
  static Future<void> warmUp({
    required String currentVersion,
    bool force = false,
  }) {
    if (!UpdateService.isSupported) {
      return Future<void>.value();
    }
    final Future<void>? running = _running;
    if (running != null) {
      return running;
    }
    final Future<void> future = _run(
      currentVersion: currentVersion,
      force: force,
    );
    _running = future.whenComplete(() {
      _running = null;
    });
    return _running!;
  }

  static Future<void> _run({
    required String currentVersion,
    required bool force,
  }) async {
    final String version = currentVersion.trim();
    if (version.isEmpty) {
      return;
    }
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      if (!force && _isFresh(prefs)) {
        return;
      }
      final String assetUrl = _assetUrl(
        version,
        androidAbiToken: await deviceAndroidAbiToken(),
      );
      // Pengukuran kecepatan serial: konkurensi akan saling merebut bandwidth, 'tercepat' yang diukur akan bergegas sesuai urutan start,
      // Tidak bisa mewakili kecepatan aktual saat mengunduh secara terpisah.
      final List<MirrorProbeResult> results = <MirrorProbeResult>[];
      for (final String id in UpdateMirrors.probeOrder) {
        final String? url = UpdateMirrors.url(id, assetUrl);
        results.add(
          url == null
              ? MirrorProbeResult.failed(id)
              : await _probe(id, url),
        );
      }
      // Jika semua gagal (misal: tidak ada jaringan saat startup): simpan cache/lama urutan, coba lagi di lain waktu.
      if (results.every((MirrorProbeResult result) => !result.ok)) {
        return;
      }
      await prefs.setStringList(_cOrder, rank(results));
      await prefs.setInt(_cProbedAt, DateTime.now().millisecondsSinceEpoch);
    } catch (_) {
      // Speed test hanya mempengaruhi urutan download, jika gagal lanjutkan dengan urutan default.
    }
  }

  /// Membaca urutan pengukuran kecepatan; tanpa cache dan pengukuran masih berlangsung, tunggu maksimal [_downloadWait].
  static Future<List<String>> preferredOrder() async {
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      final List<String>? stored = prefs.getStringList(_cOrder);
      if (stored != null && stored.isNotEmpty) {
        return _completeOrder(stored);
      }
      final Future<void>? running = _running;
      if (running != null) {
        await running.timeout(_downloadWait, onTimeout: () {});
        final List<String>? refreshed = prefs.getStringList(_cOrder);
        if (refreshed != null && refreshed.isNotEmpty) {
          return _completeOrder(refreshed);
        }
      }
    } catch (_) {
      // Jika gagal dibaca, gunakan urutan default.
    }
    return UpdateMirrors.defaultOrder;
  }

  /// Item yang berhasil diurutkan berdasarkan total waktu naik; item yang gagal diurutkan berdasarkan urutan default di akhir.
  static List<String> rank(List<MirrorProbeResult> results) {
    final List<MirrorProbeResult> sorted = List<MirrorProbeResult>.of(results)
      ..sort((MirrorProbeResult a, MirrorProbeResult b) {
        if (a.ok != b.ok) {
          return a.ok ? -1 : 1;
        }
        if (!a.ok) {
          return _defaultIndex(a.id).compareTo(_defaultIndex(b.id));
        }
        final int byTotal = a.total.compareTo(b.total);
        if (byTotal != 0) {
          return byTotal;
        }
        return (a.ttfb ?? Duration.zero).compareTo(b.ttfb ?? Duration.zero);
      });
    return sorted.map((MirrorProbeResult result) => result.id).toList();
  }

  static int _defaultIndex(String id) {
    final int index = UpdateMirrors.defaultOrder.indexOf(id);
    return index < 0 ? UpdateMirrors.defaultOrder.length : index;
  }

  static List<String> _completeOrder(List<String> stored) {
    final List<String> order = <String>[];
    for (final String id in <String>[
      ...stored,
      ...UpdateMirrors.defaultOrder,
    ]) {
      if (!order.contains(id)) {
        order.add(id);
      }
    }
    return order;
  }

  static bool _isFresh(SharedPreferences prefs) {
    final int probedAt = prefs.getInt(_cProbedAt) ?? 0;
    if (probedAt <= 0) {
      return false;
    }
    final int elapsed = DateTime.now().millisecondsSinceEpoch - probedAt;
    return elapsed >= 0 && elapsed < _cacheWindow.inMilliseconds;
  }

  /// Alamat yang diambil oleh probe harus sesuai bentuk dengan unduhan sebenarnya, jika tidak, pengukuran delay byte pertama dan unduhan nyata
  /// Ini bukan hal yang sama. Penamaan aset ditentukan oleh [UpdateManifest.assetName].
  static String _assetUrl(String version, {String? androidAbiToken}) {
    final UpdateTarget target = UpdateTarget.current(
      isWindows: Platform.isWindows,
      isMacos: Platform.isMacOS,
      isLinux: Platform.isLinux,
      isIos: Platform.isIOS,
    );
    final String file = UpdateManifest.assetName(
      version: version,
      target: target,
      androidAbi: androidAbiToken ?? 'arm64-v8a',
    );
    return 'https://github.com/$projectRepoOwner/$projectRepoName/'
        'releases/download/v$version/$file';
  }

  static Future<MirrorProbeResult> _probe(String id, String url) async {
    final HttpClient client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 5);
    final Stopwatch stopwatch = Stopwatch()..start();
    try {
      final HttpClientRequest request = await client
          .getUrl(Uri.parse(url))
          .timeout(_probeTimeout);
      request.headers.set(HttpHeaders.userAgentHeader, 'ApexDrama-App');
      request.headers.set(
        HttpHeaders.rangeHeader,
        'bytes=0-${_probeBytes - 1}',
      );
      final HttpClientResponse response = await request.close().timeout(
        _probeTimeout,
      );
      if (response.statusCode != HttpStatus.ok &&
          response.statusCode != HttpStatus.partialContent) {
        await response.drain<void>().catchError((Object _) => response);
        return MirrorProbeResult.failed(id);
      }
      final String? mime = response.headers.contentType?.mimeType;
      if (mime == 'text/html') {
        await response.drain<void>().catchError((Object _) => response);
        return MirrorProbeResult.failed(id);
      }
      final Duration ttfb = stopwatch.elapsed;
      final Completer<void> done = Completer<void>();
      int received = 0;
      late StreamSubscription<List<int>> subscription;
      subscription = response.listen(
        (List<int> chunk) {
          received += chunk.length;
          if (received >= _probeBytes && !done.isCompleted) {
            unawaited(subscription.cancel());
            done.complete();
          }
        },
        onDone: () {
          if (!done.isCompleted) {
            done.complete();
          }
        },
        onError: (Object error) {
          if (!done.isCompleted) {
            done.completeError(error);
          }
        },
        cancelOnError: true,
      );
      await done.future.timeout(_probeTimeout);
      return MirrorProbeResult(
        id: id,
        ok: received > 0,
        ttfb: ttfb,
        total: stopwatch.elapsed,
      );
    } catch (_) {
      return MirrorProbeResult.failed(id);
    } finally {
      client.close(force: true);
    }
  }
}

/// Hasil speedtest satu mirror.
class MirrorProbeResult {
  const MirrorProbeResult({
    required this.id,
    required this.ok,
    this.ttfb,
    this.total = Duration.zero,
  });

  final String id;
  final bool ok;

  /// Waktu kedatangan header; saat total waktu sama, gunakan ini untuk pengurutan sekunder.
  final Duration? ttfb;

  /// Total waktu untuk mendapatkan data probe 512KB.
  final Duration total;

  static MirrorProbeResult failed(String id) {
    return MirrorProbeResult(id: id, ok: false);
  }
}
