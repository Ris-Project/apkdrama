import 'dart:async';
import 'dart:io';

import 'update_integrity.dart';
import 'update_stall_watch.dart';

/// Tahapan unduhan langsung: UI mengganti teks petunjuk berdasarkan ini.
enum UpdatePhase { downloading, verifying }

/// Satu ronde unduhan paralel.
///
/// Semua kandidat dimulai bersamaan; tiap jalur setelah selesai dihitung SHA-256 dulu baru diserahkan ke [IntegrityGate], yang pertama
/// Kandidat yang lolos verifikasi di-rename jadi file resmi dan ditulis penanda tervalidasi, stream lain dibatalkan. Tanpa kandidat
/// Saat lolos verifikasi mengembalikan null, dan tidak menyisakan file apa pun.
class UpdateRace {
  UpdateRace({
    required List<String> urls,
    required this.savePath,
    required this.gate,
    this.onProgress,
    this.onPhase,
  }) {
    _urls = urls;
    for (int i = 0; i < urls.length; i++) {
      _pending[i] = UpdateIntegrity.operatorOf(urls[i]);
    }
  }

  late final List<String> _urls;
  final String savePath;
  final IntegrityGate gate;
  final void Function(double progress)? onProgress;
  final void Function(UpdatePhase phase)? onPhase;
  final Completer<String?> _winner = Completer<String?>();

  /// Kandidat yang belum menghasilkan hasil: nomor urut → sumber asal. Saat meringkas juga dianggap 'belum hasil',
  /// Jika tidak, akan salah dikenal sebagai 'kandidat tersisa tidak cukup' dan dinyatakan kalah lebih cepat.
  final Map<int, String> _pending = <int, String>{};

  bool _verifying = false;

  /// Sudah ada pemenang dan sedang mengganti nama: tidak boleh dikalahkan karena 'tidak ada kandidat lagi'.
  bool _committing = false;

  double _best = 0;

  String partPath(int i) => '$savePath.$i.part';

  /// Jalankan putaran ini: path resmi dari kandidat pertama yang lolos validasi, atau null.
  Future<String?> run(HttpClient client, {required Duration stallTimeout}) async {
    if (_urls.isEmpty) {
      return null;
    }
    for (int i = 0; i < _urls.length; i++) {
      unawaited(_runOne(i, client, stallTimeout));
    }
    final String? result = await _winner.future;
    // Ineligible stream will finalize on receiving next data chunk; here fallback cleanup of half-done file.
    for (int i = 0; i < _urls.length; i++) {
      await _deletePart(partPath(i));
    }
    return result;
  }

  Future<void> _runOne(int i, HttpClient client, Duration stallTimeout) async {
    final String operator = _pending[i]!;
    final String partPath = this.partPath(i);
    final String? done = await _download(
      _urls[i],
      partPath,
      client,
      stallTimeout: stallTimeout,
      onProgress: (double value) {
        final double? report = _report(value);
        if (report != null) {
          onProgress?.call(report);
        }
      },
      isCancelled: () => _winner.isCompleted,
    );
    if (done == null) {
      _pending.remove(i);
      _settle();
      return;
    }
    if (!_verifying) {
      _verifying = true;
      onPhase?.call(UpdatePhase.verifying);
    }
    // Fallback cleanup after winner is written to disk may have deleted this file: treat as ineligible if hash can't be calculated.
    final String digest;
    try {
      digest = await UpdateIntegrity.sha256File(done);
    } catch (_) {
      await _deletePart(done);
      _pending.remove(i);
      _settle();
      return;
    }
    _pending.remove(i);
    if (_winner.isCompleted) {
      await _deletePart(done);
      _settle();
      return;
    }
    final ({String? promote, bool keep}) verdict = gate.offer(
      operator: operator,
      partPath: done,
      sha256: digest,
    );
    if (verdict.promote == null) {
      // Tidak diadopsi: yang ditahan tunggu untuk yang lain, yang tidak valid dihapus.
      if (!verdict.keep) {
        await _deletePart(done);
      }
      _settle();
      return;
    }
    _committing = true;
    // Pemicu keputusan ini hanya saksi: ketika yang diadopsi adalah yang tertahan sebelumnya, ini tidak disimpan.
    if (verdict.promote != done) {
      await _deletePart(done);
    }
    final bool committed = await _commit(verdict.promote!, digest);
    _committing = false;
    if (committed) {
      if (!_winner.isCompleted) {
        _winner.complete(savePath);
      }
      return;
    }
    _settle();
  }

  /// Kandidat tersisa tidak akan memenuhi syarat verifikasi berapa pun lama menunggu: putuskan negatif.
  void _settle() {
    if (!_winner.isCompleted &&
        !_committing &&
        !gate.canStillSucceed(_pending.values)) {
      _winner.complete(null);
    }
  }

  /// Hanya dilaporkan jika lebih tinggi dari progress tercepat saat ini; -1 (panjang tidak diketahui) hanya dilaporkan saat belum ada progress yang diketahui.
  double? _report(double value) {
    if (value < 0 ? _best > 0 : value <= _best) {
      return null;
    }
    _best = value < 0 ? 0 : value;
    return value;
  }

  /// Unduh kandidat ke [partPath], kembali [partPath] setelah selesai; gagal, dibatalkan atau
  /// Jika dianggap macet kembalikan null (setengah jadi sudah dibersihkan). Tidak mengganti nama: penyimpanan file diatur oleh penentu.
  static Future<String?> _download(
    String url,
    String partPath,
    HttpClient client, {
    required Duration stallTimeout,
    required void Function(double progress) onProgress,
    required bool Function() isCancelled,
  }) async {
    final HttpClientResponse? response = await _open(url, client);
    if (response == null) {
      return null;
    }
    return _save(
      response,
      partPath,
      stallTimeout: stallTimeout,
      onProgress: onProgress,
      isCancelled: isCancelled,
    );
  }

  /// Sambungkan dan verifikasi kode status; gagal apa pun kembalikan null (response body sudah dikosongkan, koneksi bisa dipakai ulang).
  static Future<HttpClientResponse?> _open(
    String url,
    HttpClient client,
  ) async {
    try {
      final HttpClientRequest request = await client.getUrl(Uri.parse(url));
      request.headers.set(HttpHeaders.userAgentHeader, 'ApexDrama-App');
      request.followRedirects = true;
      final HttpClientResponse response = await request.close().timeout(
        const Duration(seconds: 20),
      );
      if (response.statusCode != HttpStatus.ok) {
        await response.drain<void>().catchError((Object _) => response);
        return null;
      }
      return response;
    } catch (_) {
      return null;
    }
  }

  /// Tulis respons ke [partPath] dengan timeout tanpa progress; setelah selesai kembalikan [partPath].
  static Future<String?> _save(
    HttpClientResponse response,
    String partPath, {
    required Duration stallTimeout,
    required void Function(double progress) onProgress,
    required bool Function() isCancelled,
  }) async {
    final IOSink sink;
    try {
      sink = File(partPath).openWrite();
    } catch (_) {
      return null;
    }
    final int? total = response.contentLength > 0
        ? response.contentLength
        : null;
    final Completer<void> done = Completer<void>();
    final StallWatch stall = StallWatch(stallTimeout, done);
    int received = 0;
    StreamSubscription<List<int>>? sub;
    try {
      stall.touch();
      sub = response.listen(
        (List<int> chunk) {
          if (isCancelled()) {
            sub?.cancel();
            if (!done.isCompleted) {
              done.complete();
            }
            return;
          }
          received += chunk.length;
          sink.add(chunk);
          stall.touch();
          onProgress(
            total == null ? -1 : (received / total).clamp(0.0, 1.0),
          );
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
      await done.future;
      await sub.cancel();
      sub = null;
      await sink.flush();
      await sink.close();
      // Ada kandidat lain yang sudah lolos verifikasi: buang file setengah selesai sendiri.
      if (isCancelled()) {
        await _deletePart(partPath);
        return null;
      }
      return partPath;
    } catch (_) {
      // stall timeout/gagal harus cancel subscribe, kalau tidak data terlambat akan ditulis ke
      // Sink yang ditutup akan melempar StateError yang tidak ditangani.
      await sub?.cancel();
      sub = null;
      await sink.close().catchError((Object _) => sink);
      await _deletePart(partPath);
      return null;
    } finally {
      stall.cancel();
    }
  }

  /// Ganti file yang sudah diverifikasi namun belum jadi menjadi nama file resmi, dan tulis marker verifikasi ([digest] adalah
  /// SHA-256 yang dihitung saat penilaian).
  Future<bool> _commit(String partPath, String digest) async {
    try {
      final File target = File(savePath);
      if (await target.exists()) {
        await target.delete();
      }
      await File(partPath).rename(savePath);
      await File('$savePath.sha256').writeAsString(digest);
      return true;
    } catch (_) {
      // Gagal mengganti nama (misal: file digunakan di Windows): jangan simpan di direktori sementara.
      await _deletePart(partPath);
      return false;
    }
  }

  static Future<void> _deletePart(String partPath) async {
    final File partial = File(partPath);
    if (await partial.exists()) {
      await partial.delete().catchError((Object _) => partial);
    }
  }
}
