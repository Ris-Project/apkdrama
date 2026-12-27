import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'update_download_race.dart';
import 'update_integrity.dart';
import 'update_manifest.dart' show UpdateTarget;
import 'update_mirror_probe.dart';
import 'update_mirrors.dart';

export 'update_download_race.dart' show UpdatePhase;

/// Mengunduh paket pembaruan dari dalam aplikasi.
///
/// Setelah start [UpdateMirrorProbe] akan melakukan speedtest tiga mirror di latar belakang; saat mengunduh semua alamat kandidat
/// (mirror + tautan langsung resmi) dimulai bersamaan. Paket instalasi hampir 30-45 MB, bottleneck di bandwidth relay bukan
/// bandwidth pengguna, paralel jauh lebih cepat daripada retry satu per satu.
///
/// Mirror hanya meneruskan byte, tidak dipercaya: kandidat selesai diunduh dihitung dulu SHA-256, lolos [IntegrityGate]
/// baru di-rename menjadi file resmi — ada digest dari GitHub memakai itu, tidak ada menuntut dua penyedia independen
/// mengelola sumber byte konsisten. Tanpa kandidat lolos verifikasi mengembalikan null, pemanggil degradasi menjadi membuka
/// Unduhan web.
///
/// Format mirror lihat [UpdateMirrors].
class UpdateDownloader {
  const UpdateDownloader._();

  /// Prefix nama file yang disimpan: `<temporary directory>/apexduanju-update-<asset name>`.
  static const String filePrefix = 'apexduanju-update-';

  /// URL kandidat unduhan: diurutkan berdasarkan [order] (urut kecepatan), tautan resmi selalu di akhir.
  static List<String> candidateUrls(String assetUrl, {List<String>? order}) {
    return UpdateMirrors.candidates(assetUrl, order: order);
  }

  /// Apakah file unduhan dapat diserahkan ke sistem untuk diinstal: nama file harus sesuai dengan kesepakatan platform dan versi ini
  /// Penamaan aset (setelah menghapus prefix, diberikan ke [UpdateIntegrity.isExpectedAssetName]).
  /// Periksa lagi sebelum membuka, file yang disimpan di halaman rilis, script skin tidak akan lolos.
  static bool isOpenablePackage(
    String path, {
    required String version,
    required UpdateTarget target,
  }) {
    final String name = path.split(RegExp(r'[\\/]')).last;
    if (!name.startsWith(filePrefix)) {
      return false;
    }
    return UpdateIntegrity.isExpectedAssetName(
      name.substring(filePrefix.length),
      version: version,
      target: target,
    );
  }

  /// Unduh stream ke direktori sementara, kembalikan path lengkap file jika berhasil.
  ///
  /// [onProgress] parameter 0.0~1.0 (jika server tidak mengembalikan panjang, lapor -1 untuk menunjukkan tidak pasti),
  /// Ambil yang tercepat dari semua stream konkuren. Tunggu tunggal kandidat 15s, berurutan [stallTimeout].
  /// Hanya dianggap macet jika tidak menerima data; hanya mengembalikan null setelah calon lolos verifikasi.
  ///
  /// [expectedSha256] adalah ringkasan aset yang diberikan oleh GitHub API: jika disediakan, hanya akan mengenali yang sesuai
  /// Kandidat; tidak dikirim maka meminta dua sumber independen memiliki byte yang sama (lihat [IntegrityGate]).
  /// [onPhase] dipanggil sekali saat kandidat pertama selesai, mulai verifikasi.
  static Future<String?> download(
    String assetUrl, {
    String? fileName,
    void Function(double progress)? onProgress,
    void Function(UpdatePhase phase)? onPhase,
    String? expectedSha256,
    HttpClient? client,

    /// Durasi berapa lama tidak menerima data seingga kandidat dianggap macet; untuk injeksi tes.
    Duration stallTimeout = const Duration(seconds: 30),

    /// Untuk injeksi tes; direktori sistem sementara default.
    Directory? directory,

    /// Untuk injeksi tes; default relay + tautan resmi (lihat [candidateUrls]).
    List<String>? urls,
  }) async {
    final String name = fileName ?? assetUrl.split('/').last.split('?').first;
    // Nama file berasal dari bagian akhir alamat: blok terlebih dahulu pembatas path dan `..`, pemanggil harus menekan sebelum membuka
    // Validasi nama sesuai konvensi platform.
    if (!UpdateIntegrity.isSafeFileName(name)) {
      return null;
    }
    final Directory dir = directory ?? await getTemporaryDirectory();
    final String savePath =
        '${dir.path}${Platform.pathSeparator}$filePrefix$name';
    if (await _reuseVerified(savePath, expectedSha256: expectedSha256)) {
      onProgress?.call(1);
      return savePath;
    }

    final List<String>? order =
        urls == null ? await UpdateMirrorProbe.preferredOrder() : null;
    final List<String> candidates =
        urls ?? candidateUrls(assetUrl, order: order);
    final UpdateRace race = UpdateRace(
      urls: candidates,
      savePath: savePath,
      gate: IntegrityGate(expectedSha256),
      onProgress: onProgress,
      onPhase: onPhase,
    );
    final HttpClient http = client ?? HttpClient();
    http.connectionTimeout = const Duration(seconds: 15);
    try {
      return await race.run(http, stallTimeout: stallTimeout);
    } finally {
      // force close cuts off connection still transmitting for unselected stream.
      if (client == null) {
        http.close(force: true);
      }
    }
  }

  /// Saat ada file dengan nama yang sama di direktori sementara, hanya yang memiliki tanda 'telah diverifikasi' dan isinya sesuai dengan tanda
  /// Dapat digunakan kembali (ketika gagal otorisasi instalasi, pengguna tidak perlu mengunduh ulang saat mengklik pembaruan lagi). Versi lama yang diunduh
  /// Paket tidak bermarka, konten diubah berarti marka tidak cocok; ada [expectedSha256] marka juga
  /// Harus konsisten, jika tidak, hapus dan unduh ulang.
  static Future<bool> _reuseVerified(
    String savePath, {
    String? expectedSha256,
  }) async {
    final File cached = File(savePath);
    final File marker = File('$savePath.sha256');
    try {
      if (await cached.exists() && await cached.length() > 0) {
        final String? recorded =
            await marker.exists() ? await marker.readAsString() : null;
        final String? expected = expectedSha256;
        if (recorded != null &&
            (expected == null || recorded == expected) &&
            recorded ==
                await UpdateIntegrity.sha256File(savePath)) {
          return true;
        }
      }
    } catch (_) {
      // Jika gagal dibaca, anggap saja tidak diverifikasi.
    }
    await cached.delete().catchError((Object _) => cached);
    await marker.delete().catchError((Object _) => marker);
    return false;
  }
}
