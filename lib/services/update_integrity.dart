import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;

import 'update_manifest.dart';
import 'update_mirrors.dart';

/// Batas kepercayaan paket pembaruan: whitelist alamat unduhan, atribusi sumber, putusan verifikasi sebelum ke disk.
///
/// Mirror perantara hanya meneruskan byte, tidak dipercaya:
/// - Alamat unduhan hanya menerima Release versi tersebut di repo ini ([allowedDownloadUrl]). Di manifest,
///   nilai override `downloads` juga harus melewati gerbang ini: begitu alamat bisa menunjuk ke tempat lain, semua mirror ikut
///   Mem-proxy file yang sama apa adanya, "keduanya konsisten" jadi kehilangan makna;
/// - Setelah semua kandidat terunduh diserahkan ke [IntegrityGate] untuk diputuskan: ada digest dari GitHub memakai itu,
///   Tidak ada maka menuntut sumber byte dari dua penyedia yang mengelola independen konsisten;
/// - Sebelum dibuka nama file juga harus mengikuti penamaan konvensi platform ini ([isExpectedAssetName]).
class UpdateIntegrity {
  const UpdateIntegrity._();

  static const Set<String> _hosts = <String>{'github.com', 'www.github.com'};

  static final RegExp _safeFileName = RegExp(
    r'^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$',
  );

  static final RegExp _digest = RegExp(r'^sha256:([0-9A-Fa-f]{64})$');

  /// Daftar putih alamat unduhan: https, host GitHub, path Rilis versi repositori ini.
  ///
  /// Jika dilewatkan, kembalikan as-is; jika tidak, kembalikan null, dan pemanggil akan fallback ke halaman rilis atau menggabungkan sesuai aturan penamaan
  /// Alamat tetap.
  static String? allowedDownloadUrl(
    String url, {
    required String owner,
    required String repo,
    required String version,
  }) {
    final Uri? uri = Uri.tryParse(url);
    if (uri == null ||
        uri.scheme != 'https' ||
        !_hosts.contains(uri.host.toLowerCase()) ||
        uri.hasQuery ||
        uri.hasFragment) {
      return null;
    }
    final List<String> segments = uri.pathSegments;
    if (segments.length < 4 ||
        segments[0] != owner ||
        segments[1] != repo ||
        segments[2] != 'releases') {
      return null;
    }
    final List<String> rest = segments.sublist(3);
    // Halaman rilis: /releases/latest, /releases/tag/v<versi>.
    final bool isLatest = rest.length == 1 && rest[0] == 'latest';
    final bool isTagPage =
        rest.length == 2 && rest[0] == 'tag' && rest[1] == 'v$version';
    // Paket instalasi: /releases/download/v<versi>/<nama file>.
    final bool isAsset =
        rest.length == 3 &&
        rest[0] == 'download' &&
        rest[1] == 'v$version' &&
        isSafeFileName(rest[2]);
    return isLatest || isTagPage || isAsset ? url : null;
  }

  /// apakah ini adalah URL paket instalasi di bawah `/releases/download/` (halaman rilis tidak dihitung).
  static bool isReleaseAsset(String url) {
    final List<String> segments = Uri.tryParse(url)?.pathSegments ??
        const <String>[];
    // <owner>/<repo>/releases/download/<tag>/<nama file>
    return segments.length >= 6 &&
        segments[segments.length - 4] == 'releases' &&
        segments[segments.length - 3] == 'download';
  }

  /// Field `digest` di asset GitHub (`sha256:<hex>`) → heksadesimal kecil; 
  /// Mengembalikan null jika hilang atau format tidak sesuai.
  static String? parseDigest(Object? digest) {
    if (digest is! String) {
      return null;
    }
    final RegExpMatch? match = _digest.firstMatch(digest.trim());
    return match?.group(1)?.toLowerCase();
  }

  /// Sumber kandidat alamat: tautan resmi dan mirror masing-masing dihitung terpisah, sisanya berdasarkan nama host.
  static String operatorOf(String url) {
    final Uri? uri = Uri.tryParse(url);
    final String host = uri?.host ?? '';
    if (host.isEmpty) {
      return url;
    }
    if (_hosts.contains(host)) {
      return 'official';
    }
    return UpdateMirrors.idForHost(host) ?? host;
  }

  /// Apakah bisa digunakan sebagai nama file untuk penyimpanan: hanya huruf, angka, dan `._-` yang diizinkan, memblok pemisah path,
  /// Sembunyikan file dan `..`.
  static bool isSafeFileName(String name) => _safeFileName.hasMatch(name);

  /// Apakah nama file adalah aset rilis yang disepakati untuk platform ini, dan nomor versinya cocok dengan versi yang akan diperbarui.
  static bool isExpectedAssetName(
    String name, {
    required String version,
    required UpdateTarget target,
  }) {
    if (!isSafeFileName(name)) {
      return false;
    }
    // Android membawa awalan v, desktop tidak; setelah nomor versi tidak boleh langsung diikuti angka atau titik,
    // Kalau tidak, versi 1.9.2 akan cocok dengan paket 1.9.20.
    final String escaped = RegExp.escape(version);
    final bool named =
        RegExp('^ApexDrama-v$escaped(?![0-9.])').hasMatch(name) ||
        RegExp('^ApexDrama-$escaped(?![0-9.])').hasMatch(name);
    if (!named) {
      return false;
    }
    // Windows dan macOS menggunakan .zip, harus dibedakan berdasarkan identifikasi platform, jika tidak file kedua platform
    // Paket saling izinkan.
    final String lower = name.toLowerCase();
    return switch (target) {
      UpdateTarget.android => lower.endsWith('.apk'),
      UpdateTarget.windows =>
        lower.contains('-windows') &&
            (lower.endsWith('.exe') ||
                lower.endsWith('.zip') ||
                lower.endsWith('.msix')),
      UpdateTarget.linux =>
        lower.contains('-linux') && lower.endsWith('.tar.gz'),
      UpdateTarget.macos =>
        lower.contains('-macos') && lower.endsWith('.zip'),
      UpdateTarget.ios =>
        lower.contains('_ios') && lower.endsWith('.ipa'),
    };
  }

  /// SHA-256 file (heksadesimal kecil). Dihitung di isolate terpisah agar tidak membekukan UI.
  static Future<String> sha256File(String path) =>
      Isolate.run(() => _hashFile(path));

  static String _hashFile(String path) {
    final _HashSink sink = _HashSink();
    final Sink<List<int>> hash = crypto.sha256.startChunkedConversion(sink);
    final RandomAccessFile file = File(path).openSync();
    try {
      final Uint8List buffer = Uint8List(256 * 1024);
      while (true) {
        final int read = file.readIntoSync(buffer);
        if (read <= 0) {
          break;
        }
        hash.add(
          read == buffer.length
              ? buffer
              : Uint8List.sublistView(buffer, 0, read),
        );
      }
    } finally {
      file.closeSync();
    }
    hash.close();
    return sink.digest!.toString();
  }
}

/// Putusan verifikasi sebelum ke disk. Tiap jalur kandidat setelah selesai melaporkan sumber dan digest, ia memutuskan siapa yang boleh
/// Di-rename menjadi file resmi:
/// - Saat konstruksi diberi [expectedSha256] (digest aset dari GitHub API): cocok langsung diadopsi,
///   tidak cocok maka batal;
/// - Tidak diberi: yang datang lebih dulu ditahan, baru diadopsi setelah sumber lain yang mengelola independen melaporkan digest sama seperti
///   yang satu itu; kalau tidak ada yang konsisten terus menunggu kandidat berikutnya untuk diputuskan.
class IntegrityGate {
  IntegrityGate(this.expectedSha256);

  /// Hash tepercaya; null berarti tidak ada, beralih ke 'keduanya konsisten'.
  final String? expectedSha256;

  final Map<String, ({String partPath, String sha256})> _held =
      <String, ({String partPath, String sha256})>{};

  /// Sudah diputuskan pemenangnya; semua kandidat setelahnya dibatalkan untuk menghindari seri 2:2.
  bool _decided = false;

  /// Laporkan kandidat selesai diunduh. `promote` tidak kosong berarti path ini bisa disimpan (mungkin sebelumnya ditahan
  /// salinan itu, sementara salinan ini sekarang hanya sebagai saksi); `keep` bernilai true berarti simpan dulu salinan ini,
  /// Jika tidak, akan dihapus oleh pemanggil—kecuali untuk dokumen ini yang merupakan `promote` itu sendiri.
  ({String? promote, bool keep}) offer({
    required String operator,
    required String partPath,
    required String sha256,
  }) {
    if (_decided) {
      return (promote: null, keep: false);
    }
    final String? expected = expectedSha256;
    if (expected != null) {
      _decided = expected == sha256;
      return expected == sha256
          ? (promote: partPath, keep: false)
          : (promote: null, keep: false);
    }
    for (final MapEntry<String, ({String partPath, String sha256})> entry
        in _held.entries) {
      if (entry.key != operator && entry.value.sha256 == sha256) {
        _decided = true;
        return (promote: entry.value.partPath, keep: false);
      }
    }
    if (_held.containsKey(operator)) {
      return (promote: null, keep: false);
    }
    _held[operator] = (partPath: partPath, sha256: sha256);
    return (promote: null, keep: true);
  }

  /// Jika kandidat masih berjalan di [pendingOperators], lanjungkan menunggu hasilnya.
  bool canStillSucceed(Iterable<String> pendingOperators) {
    final Set<String> pending = pendingOperators.toSet();
    if (expectedSha256 != null) {
      return pending.isNotEmpty;
    }
    if (pending.isEmpty) {
      return false;
    }
    return <String>{..._held.keys, ...pending}.length >= 2;
  }

  /// Path setengah jadi yang terblokir, dibersihkan saat penutupan.
  Iterable<String> get leftovers =>
      _held.values.map((({String partPath, String sha256}) e) => e.partPath);
}

class _HashSink implements Sink<crypto.Digest> {
  crypto.Digest? digest;

  @override
  void add(crypto.Digest data) {
    digest = data;
  }

  @override
  void close() {}
}
