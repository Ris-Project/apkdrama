import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show SystemNavigator;
import 'package:open_filex/open_filex.dart';
import 'package:url_launcher/url_launcher.dart';

import 'apk_installer.dart';
import 'external_link.dart';
import 'update_downloader.dart';
import 'update_integrity.dart';
import 'update_manifest.dart' show UpdateTarget;
import 'update_service.dart';

/// Seluruh alur unduhan langsung dalam aplikasi: dialog progres → tersimpan ke disk dan lolos verifikasi integritas →
/// Diserahkan ke platform untuk instalasi / membuka; saat paket terpercaya tidak didapat fallback ke unduhan web.
class UpdateInApp {
  const UpdateInApp._();

  static Future<void> start(
    BuildContext context,
    UpdateInfo update,
    void Function(String message) snack,
  ) async {
    // Saat aset tidak cocok, downloadUrl adalah halaman rilis: yang kembali adalah HTML, langsung dibuka sebagai halaman web.
    if (!UpdateIntegrity.isReleaseAsset(update.downloadUrl)) {
      snack('Versi ini tidak punya paket unduhan langsung, halaman unduhan web dibuka');
      openWeb(update.downloadUrl);
      return;
    }
    final ValueNotifier<double> progress = ValueNotifier<double>(0);
    final ValueNotifier<UpdatePhase> phase = ValueNotifier<UpdatePhase>(
      UpdatePhase.downloading,
    );
    unawaited(
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _progressDialog(update, progress, phase),
      ),
    );

    final String? path = await UpdateDownloader.download(
      update.downloadUrl,
      // GitHub memberikan summary maka ikuti; tidak maka downloader meminta kedua sumber independen harus konsisten.
      expectedSha256: update.sha256,
      onProgress: (double value) => progress.value = value,
      onPhase: (UpdatePhase value) => phase.value = value,
    );
    if (!context.mounted) {
      return;
    }
    Navigator.of(context, rootNavigator: true).pop(); // Tutup kotak progres
    await _installDownloaded(context, update, path, snack);
  }

  static AlertDialog _progressDialog(
    UpdateInfo update,
    ValueNotifier<double> progress,
    ValueNotifier<UpdatePhase> phase,
  ) {
    return AlertDialog(
      title: ValueListenableBuilder<UpdatePhase>(
        valueListenable: phase,
        builder: (BuildContext context, UpdatePhase value, _) => Text(
          value == UpdatePhase.verifying
              ? 'Memverifikasi v${update.version}'
              : 'Mengunduh v${update.version}',
        ),
      ),
      content: ValueListenableBuilder<double>(
        valueListenable: progress,
        builder: (BuildContext context, double value, _) => Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            LinearProgressIndicator(value: value < 0 ? null : value),
            const SizedBox(height: 12),
            Text(
              value < 0 ? 'Menyambung…(server tidak mengirim ukuran)' : '${(value * 100).toStringAsFixed(0)}%',
              style: const TextStyle(fontSize: 12),
            ),
          ],
        ),
      ),
    );
  }

  /// Penanganan hasil unduhan: tidak menerima paket (gagal diunduh atau tidak lulus verifikasi) kembali ke unduhan web; menerima
  /// Harus memastikan nama file sesuai dengan penamaan versi platform ini, baru diberikan ke proses instalasi platform.
  static Future<void> _installDownloaded(
    BuildContext context,
    UpdateInfo update,
    String? path,
    void Function(String message) snack,
  ) async {
    if (path == null) {
      snack('Unduhan langsung gagal atau tidak lolos verifikasi integritas, halaman unduhan web dibuka');
      openWeb(update.downloadUrl);
      return;
    }
    final bool openable = UpdateDownloader.isOpenablePackage(
      path,
      version: update.version,
      target: UpdateTarget.current(
        isWindows: Platform.isWindows,
        isMacos: Platform.isMacOS,
        isLinux: Platform.isLinux,
        isIos: Platform.isIOS,
      ),
    );
    if (!openable) {
      snack('Paket instalasi tidak sesuai ketentuan rilis, instalasi dibatalkan dan halaman unduhan web dibuka');
      openWeb(update.downloadUrl);
      return;
    }
    if (Platform.isLinux) {
      // Linux tidak ada "system installer" yang bisa digabungkan: tar.gz tidak bisa seperti APK yang memanggil
      // Di antarmuka instalasi, open_filex juga hanya akan diberikan ke manajer arsip. Ganti dengan yang
      // `data/update.sh` replaces installation directory, this process exits then it continues the rest.
      await _installLinux(context, update, path, snack);
      return;
    }
    // Jika Android tidak memberikan izin 'Instal Aplikasi Tidak Dikenal', sistem akan secara diam-diam menahan instalasi
    // (open_filex masih mengembalikan done), jadi harus memeriksa otorisasi terlebih dahulu dan membawa ke pengaturan.
    if (Platform.isAndroid && !await ApkInstaller.canInstall()) {
      final bool opened = await ApkInstaller.openSettings();
      snack(
        opened
            ? 'Izinkan dulu"Instal aplikasi tidak dikenal", kembali lalu ketuk pembaruan lagi untuk memasang paket yang sudah diunduh'
            : 'Izinkan aplikasi ini memasang aplikasi tidak dikenal di Pengaturan sistem, lalu coba lagi',
      );
      return;
    }
    snack('Unduhan selesai, membuka…');
    // Android: APK memulai instalasi sistem; Windows: buka dengan cara default sistem
    // (zip file manager dapat menemukan lokasi, setelah mengirimkan installer exe, ini akan langsung dijalankan untuk instalasi).
    final OpenResult result = await OpenFilex.open(path);
    if (result.type != ResultType.done) {
      snack('Paket instalasi tidak bisa dibuka otomatis: ${result.message}');
    }
  }

  /// Buka alamat eksternal terkait pembaruan menggunakan browser sistem. Alamat di [UpdateService] sudah kedaluwarsa
  /// Daftar putih, blok scheme di sini: hanya http / https yang diberikan ke sistem.
  static void openWeb(String url) {
    final Uri? uri = externalUri(url);
    if (uri == null) {
      return;
    }
    unawaited(launchUrl(uri, mode: LaunchMode.externalApplication));
  }

  /// Lokasi skrip pembaruan: `<direktori instalasi>/data/update.sh`, oleh
  /// `linux/CMakeLists.txt` dimasukkan ke `data/` di bundle. Ekstrak manual dan jalankan vs menginstal ke
  /// di kedua metode instalasi, berada di direktori saudara file yang dapat dieksekusi.
  static String linuxUpdateScriptPath(String appDir) =>
      '$appDir${Platform.pathSeparator}data'
      '${Platform.pathSeparator}update.sh';

  /// Salin terlebih dahulu tar.gz yang diunduh ke direktori instalasi: update.sh hanya berfungsi pada sistem file yang sama
  /// rename, replacement is atomic (mv across filesystems is 'copy then delete', midway
  /// Kecelakaan akan meninggalkan setengah direktori).
  static String linuxStagedTarballPath(String appDir) =>
      '$appDir${Platform.pathSeparator}apexduanju.update.tar.gz';

  /// Pembaruan dalam aplikasi Linux: Konfirmasi → Salin paket → Jalankan `update.sh` (detached) → Keluar sendiri.
  ///
  /// Urutan kunci: skrip memverifikasi terlebih dahulu, ekstrak ke direktori sementara, tunggu proses ini keluar, baru kemudian lakukan
  /// Dua kali rename. Jadi 'paket rusak / disk penuh / direktori tidak memiliki izin' terjadi pada versi lama
  /// Selama masih utuh, jika pengguna membuka ulang aplikasi, versinya tetap sama.
  static Future<void> _installLinux(
    BuildContext context,
    UpdateInfo update,
    String tarballPath,
    void Function(String message) snack,
  ) async {
    final String appDir = File(Platform.resolvedExecutable).parent.path;
    final String scriptPath = linuxUpdateScriptPath(appDir);

    Future<void> webFallback(String message) async {
      if (context.mounted) {
        snack(message);
      }
      openWeb(update.downloadUrl);
    }

    if (!await File(scriptPath).exists()) {
      // Build yang dipotong (atau paket lama sebelum fitur ini rilis) tidak memiliki skrip pembaruan, hanya bisa kembali ke unduhan web.
      await webFallback('Skrip pembaru tidak ditemukan, halaman unduhan web dibuka');
      return;
    }
    if (!context.mounted) {
      return;
    }
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) => AlertDialog(
        title: const Text('Mulai ulang & pasang pembaruan'),
        content: const Text('Aplikasi akan menutup dan membuka ulang otomatis setelah instalasi selesai. Favorit dan riwayat tontonan tidak terpengaruh.'),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Batal'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Instal'),
          ),
        ],
      ),
    );
    if (confirmed != true) {
      return;
    }
    final String staged = linuxStagedTarballPath(appDir);
    try {
      await File(tarballPath).copy(staged);
    } catch (_) {
      // Saat diinstal ke lokasi yang memerlukan hak istimewa seperti /opt, akan sampai ke sini.
      await webFallback('Direktori instalasi tidak bisa ditulis, halaman unduhan web dibuka');
      return;
    }
    try {
      // detached: this process is about to exit, script must survive to take over subsequent steps.
      await Process.start(
        'bash',
        <String>[scriptPath, staged, appDir, '$pid'],
        mode: ProcessStartMode.detached,
      );
    } catch (_) {
      await webFallback('Pembaru gagal dijalankan, halaman unduhan web dibuka');
      return;
    }
    if (context.mounted) {
      snack('Memasang pembaruan, aplikasi akan segera dimulai ulang…');
    }
    // Tutup jendela dulu agar engine bisa berakhir dengan baik; jika versi embedder ini tidak memperhatikan penutupan jendela, atau setelah jendela ditutup proses
    // Masih terjebak, keluar paksa setelah 1.5 detik——skrip harus menunggu pid proses ini menghilang untuk bertindak.
    SystemNavigator.pop();
    await Future<void>.delayed(const Duration(milliseconds: 1500));
    exit(0);
  }
}
