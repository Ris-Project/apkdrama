import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:openhongguo/openhongguo.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../services/diagnostic_log.dart';
import '../../services/runtime_config.dart';
import 'signer_circuit.dart';

/// Singleton client SDK sisi buah.
///
/// Kunjungan pertama membuat perangkat anonim (model default Xiaomi 14), profil perangkat dipersistensi SDK,
/// Permintaan berikutnya reuse perangkat yang sama. Semua repository berbagi satu instance ini.
class OpenhongguoService {
  OpenhongguoService._();

  static final OpenhongguoService instance = OpenhongguoService._();

  /// Ingat profil perangkat yang diambil alih oleh [DeviceRotation], gunakan kembali saat startup berikutnya.
  static const String _profilePreference = 'sdk.playbackDeviceDirectory.v1';
  static const String _profilePrefix = 'apex-playback-device-';
  static final RegExp _profileName = RegExp('^$_profilePrefix[a-zA-Z0-9_-]+\$');

  OpenhongguoClient? _client;

  /// Apakah klien dibuat dengan layanan penandatanganan saat ini; ganti yang lain jika tidak cocok dengan status circuit breaker (lihat [client]).
  bool _clientUsesSigner = false;

  /// Status patah layanan penandatanganan: setelah kegagalan, kembali ke penandatanganan bawaan untuk sementara, setelah periode pendinginan selesai, otomatis kembali mengecek.
  static final SignerCircuit _signerCircuit = SignerCircuit(now: () => now());

  /// apakah sementara kembali ke penandatanganan bawaan (untuk ditampilkan di halaman pengaturan).
  static bool get signerFallbackActive => _signerCircuit.onBuiltin;

  /// Untuk pengujian: ganti pembuatan clock dan SDK client, serta penundaan pelepasan client lama.
  @visibleForTesting
  static DateTime Function() now = DateTime.now;
  @visibleForTesting
  static Future<OpenhongguoClient> Function(ClientOptions options)? createClient;
  @visibleForTesting
  static Duration retireDelay = defaultRetireDelay;

  /// Berapa lama setelah klien lama diganti dilepaskan.
  static const Duration defaultRetireDelay = Duration(seconds: 60);

  /// Gagal memanggil layanan penandatanganan: mulai dari [SignerCircuit.defaultCooldown] saat terjadi patah, baru yang dibuat selama periode tersebut
  /// Klien menggunakan tanda tangan bawaan; setelah periode pending habis, pengambilan alamat pertama akan memeriksa kembali layanan tanda tangan.
  static void activateSignerFallback({
    SignerFailurePhase phase = SignerFailurePhase.other,
    Duration? elapsed,
  }) {
    final Duration cooldown = _signerCircuit.trip();
    DiagnosticLog.instance.record('signer_fallback', <String, Object>{
      'phase': phase,
      'attempt': _signerCircuit.failures,
      'cooldown_s': cooldown.inSeconds,
      'elapsed_ms': ?elapsed?.inMilliseconds,
    });
  }

  /// Kembalikan ke layanan penandatanganan (dipanggil setelah memperbarui konfigurasi di halaman Pengaturan).
  static void clearSignerFallback() {
    _signerCircuit.reset();
  }

  /// Pemetaan alamat berhasil: menggunakan klien dengan layanan tanda tangan, artinya sudah pulih, counter circuit breaker direset.
  static void noteResolveSucceeded(OpenhongguoClient client) {
    if (identical(instance._client, client) &&
        instance._clientUsesSigner &&
        _signerCircuit.failures > 0) {
      _signerCircuit.reset();
      DiagnosticLog.instance.record('signer_recovered');
    }
  }

  /// Selama periode circuit breaker, permintaan alamat masih ditolak oleh server: jalan dengan signature bawaan juga tidak bisa, biarkan permintaan alamat berikutnya segera
  /// Nanti akan mencoba layanan penandatanganan. Hanya mengenali alamat—jika antarmuka direktori mengembalikan kosong, mungkin hanya karena tidak ada konten.
  static void noteResolveRejected() {
    _signerCircuit.builtinRejected();
  }

  /// Untuk pengujian: Hapus status circuit breaker dan cache klien, pulihkan kait jam dll ke default.
  @visibleForTesting
  static void resetForTest() {
    _signerCircuit.reset();
    instance._client = null;
    instance._clientUsesSigner = false;
    instance._creating = null;
    now = DateTime.now;
    createClient = null;
    retireDelay = defaultRetireDelay;
  }

  /// Penjaga create/release terakhir, hindari beberapa klien dibuat saat sentuhan pertama bersamaan.
  Future<OpenhongguoClient>? _creating;

  /// Klien baru yang dibuat apakah harus menyertakan layanan tanda tangan: alamat telah dikonfigurasi, dan tidak dalam pendinginan pembongkaran (circuit breaker).
  static bool get _wantsSigner =>
      !_signerCircuit.onBuiltin &&
      RuntimeConfig.signerUrl.value.trim().isNotEmpty;

  /// Mendapatkan klien yang tersedia; pemanggilan pertama akan mendaftarkan perangkat anonim.
  ///
  /// Ketika status circuit breaker tidak cocok dengan klien saat ini (baru gagal signature, atau periode pendingangan habis) ganti dulu:
  /// Klien baru yang dibuat memutuskan apakah menyertakan layanan tanda tangan berdasarkan status saat ini, jadi setelah pendinginan selesai
  /// Permintaan adalah yang untuk mengecek ulang tanda tangan layanan.
  Future<OpenhongguoClient> client() {
    final OpenhongguoClient? existing = _client;
    if (existing != null && _clientUsesSigner != _wantsSigner) {
      _client = null;
      _clientUsesSigner = false;
      _retire(existing);
    }
    final OpenhongguoClient? current = _client;
    if (current != null) {
      return Future<OpenhongguoClient>.value(current);
    }
    return _creating ??= _createClient().whenComplete(() => _creating = null);
  }

  /// Bindkan rotator perangkat singleton ini: setelah berhasil, langsung ambil alih klien saat ini.
  static DeviceRotation rotation() => DeviceRotation(
        currentClient: () => instance.client(),
        adopt: instance._adopt,
      );

  /// Klien yang bergantian tanpa layanan tanda tangan (lihat [DeviceRotation]).
  void _adopt(OpenhongguoClient client) {
    _client = client;
    _clientUsesSigner = false;
  }

  /// Lokasi profil mengikuti direktori default SDK (pada Android adalah no_backup yang tidak di-backup).
  static Future<Directory> deviceRoot() async {
    final Directory support = Platform.isWindows
        ? await getApplicationCacheDirectory()
        : await getApplicationSupportDirectory();
    final String base = Platform.isAndroid
        ? '${support.parent.path}${Platform.pathSeparator}no_backup'
        : support.path;
    return Directory('$base${Platform.pathSeparator}openhongguo');
  }

  static File profileFile(Directory directory) => File(
        '${directory.path}${Platform.pathSeparator}anonymous.json',
      );

  Future<OpenhongguoClient> _createClient() async {
    final Directory? selected = await _rememberedProfile();
    // Mulai dari 0.2.1, permintaan pemutaran membawa tanda tangan argus/ladon asli, perangkat tidak lagi dibersihkan secara massal,
    // Batas perubahan perangkat dikembalikan ke default SDK 2 kali, hanya sebagai fallback untuk perangkat yang rusak secara tidak terduga.
    // Tunggu konfigurasi siap sebelum membuat klien: setelah klien dibuat, konfigurasi tidak akan dibaca lagi, menunggu di sini adalah kesalahan
    // Akan membuat seluruh sesi menggunakan tanda tangan bawaan (pengguna baru yang pertama kali boot paling mudah terkena).
    await RuntimeConfig.ready();
    // Layanan penandatanganan dikonfigurasi secara remote melalui runtime.json (signer.url): jika dikonfigurasi, serahkan kepadanya untuk menandatangani,
    // Jika tidak dikonfigurasi, lanjutkan dengan tanda tangan bawaan SDK.
    final String signer =
        _wantsSigner ? RuntimeConfig.signerUrl.value.trim() : '';
    final String token = RuntimeConfig.signerToken.value.trim();
    final String scope = RuntimeConfig.signerScope.value.trim();
    final Future<OpenhongguoClient> Function(ClientOptions options) create =
        createClient ?? (ClientOptions options) => OpenhongguoClient.create(options);
    final OpenhongguoClient client = await create(
      ClientOptions(
        deviceResets: 2,
        profilePath: selected == null ? null : profileFile(selected).path,
        signerUrl: signer.isEmpty ? null : signer,
        signerToken: token.isEmpty ? null : token,
        signerScope: scope.isEmpty ? null : scope,
      ),
    );
    _client = client;
    _clientUsesSigner = signer.isNotEmpty;
    return client;
  }

  /// Lepaskan klien saat ini, bangun ulang dengan konfigurasi terbaru saat akan digunakan lagi (dipanggil setelah halaman pengaturan diperbarui).
  static Future<void> resetClient() async {
    final OpenhongguoClient? previous = instance._client;
    instance._client = null;
    instance._clientUsesSigner = false;
    if (previous != null) {
      _retire(previous);
    }
  }

  /// Klien lama dilepasi setelah [retireDelay]: saat pergantian klien, mungkin masih ada permintaan dalam perjalanan di klien lama,
  /// Melepaskan segera akan membuat panggilan tersebut gagal.
  static void _retire(OpenhongguoClient client) {
    unawaited(
      Future<void>.delayed(retireDelay, () async {
        try {
          await client.release();
        } catch (_) {
          // Tidak apa-apa jika gagal melepaskan saat proses keluar atau channel tidak tersedia.
        }
      }),
    );
  }

  /// Membaca file yang terakhir diganti dan diambil; jika file sudah tidak ada, kembali ke file bawaan SDK.
  Future<Directory?> _rememberedProfile() async {
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      final String? name = prefs.getString(_profilePreference);
      if (name == null || !_profileName.hasMatch(name)) {
        return null;
      }
      final Directory root = await deviceRoot();
      final Directory directory =
          Directory('${root.path}${Platform.pathSeparator}$name');
      return await profileFile(directory).exists() ? directory : null;
    } catch (_) {
      // Pengaturan lokal tidak dapat dibaca tidak mempengaruhi penggunaan profil default.
      return null;
    }
  }

  /// Buang perangkat anonim saat ini, daftar ulang saat permintaan berikutnya.
  Future<void> resetDevice() async {
    final OpenhongguoClient? client = _client;
    if (client == null) {
      return;
    }
    await client.resetDevice();
  }

  /// Lepaskan klien asli; semua pemanggilan berikutnya akan gagal.
  Future<void> release() async {
    final OpenhongguoClient? client = _client;
    _client = null;
    await client?.release();
  }

  /// Mengubah SDK exception ke dalam exception App yang bermakna. [elapsed] adalah waktu yang dihabiskan untuk pemanggilan ini,
  /// Catat ke log diagnostik jika layanan penandatanganan gagal.
  static ApiException translate(Object error, {Duration? elapsed}) {
    if (error is OpenhongguoException) {
      // Layanan tanda tangan mati seharusnya tidak membuat pemutaran total gagal: kembali ke tanda tangan bawaan dulu, setelah cooldown coba lagi.
      if (error.code == ErrorCode.signerUnavailable) {
        activateSignerFallback(
          phase: signerFailurePhase(error.message),
          elapsed: elapsed,
        );
      }
      return ApiException(
        code: error.code.wire,
        message: error.message,
        // Penandatanganan tidak biasanya karena jaringan tidak stabil, resolve layer akan backoff retry (lihat
        // SdkPlaybackRepository._retryableResolve) , catat log diagnostik sesuai.
        retryable: error.code == ErrorCode.signerUnavailable
            ? true
            : error.retryable,
        retryAfterMs: error.retryAfterMs,
      );
    }
    return ApiException(
      code: 'UNKNOWN',
      message: error.toString(),
      retryable: false,
    );
  }
}

/// Rotasi perangkat anonim: pakai satu profil sementara mendaftarkan perangkat baru, baru mengambil alih sebagai perangkat saat ini setelah lolos verifikasi.
///
/// Kegunaan: saat perangkat yang sama berulang kali me-resolve stream yang tidak bisa didekode (tipikal semua kualitas bytevc2),
/// Ganti perangkat sering bisa mendapat tingkat codec lain yang dialokasikan server. Jumlah pendaftaran terbatas, jadi hanya pada
/// Mengambil alih setelah terbukti ada manfaat, dengan cooldown dan penjaga paralel.
class DeviceRotation {
  DeviceRotation({
    required this.currentClient,
    required this.adopt,
    DateTime Function()? now,
    Future<OpenhongguoClient> Function(ClientOptions options)? create,
    Future<Directory> Function()? rootDirectory,
    Future<void> Function(String name)? remember,
  })  : _now = now ?? DateTime.now,
        _create = create ?? OpenhongguoClient.create,
        _rootDirectory = rootDirectory ?? OpenhongguoService.deviceRoot,
        _rememberName = remember ?? _rememberBuiltin;

  /// Dalam satu jendela waktu yang sama, tidak mencoba mengganti perangkat lagi: setiap pergantian harus mendaftarkan perangkat anonim baru.
  static const Duration cooldown = Duration(minutes: 1);

  /// Ambil klien yang aktif saat ini.
  final Future<OpenhongguoClient> Function() currentClient;

  /// Ambalih klien baru yang telah diverifikasi.
  final void Function(OpenhongguoClient client) adopt;

  final DateTime Function() _now;
  final Future<OpenhongguoClient> Function(ClientOptions options) _create;
  final Future<Directory> Function() _rootDirectory;
  final Future<void> Function(String name) _rememberName;

  /// Pemutaran seputaran yang sedang berjalan: permintaan konkurensi lain menggunakan putaran yang sama, hindari pendaftaran banyak perangkat secara bersamaan.
  Future<bool>? _running;
  DateTime? _lastAttempt;

  /// Direktori arsip yang dibuat dan dikelola oleh instance ini, akan dihapus saat rotasi berikutnya.
  Directory? _owned;

  /// Jalankan [verify] di perangkat baru, kembalikan hasilnya.
  ///
  /// Mengembalikan null jika tidak ada pergantian kali ini (pending, sedang beralih, atau validasi gagal); pemanggil harus
  /// Lanjutkan dengan hasil yang ada, bukan menganggapnya sebagai kesalahan.
  Future<T?> rotate<T>(
    Future<T?> Function(OpenhongguoClient client) verify,
  ) async {
    final Future<bool>? running = _running;
    if (running != null) {
      if (!await running) {
        return null;
      }
      // Peralihan sudah berhasil: verifikasi langsung di perangkat baru, tidak mendaftar perangkat kedua.
      try {
        return await verify(await currentClient());
      } catch (_) {
        return null;
      }
    }
    final DateTime? last = _lastAttempt;
    if (last != null && _now().difference(last) < cooldown) {
      return null;
    }
    final Future<T?> attempt = _verifyAndAdopt(verify);
    _running = attempt.then(
      (T? value) => value != null,
      onError: (Object _) => false,
    );
    try {
      return await attempt;
    } finally {
      _running = null;
      _lastAttempt = _now();
    }
  }

  Future<T?> _verifyAndAdopt<T>(
    Future<T?> Function(OpenhongguoClient client) verify,
  ) async {
    OpenhongguoClient? candidate;
    Directory? directory;
    bool adopted = false;
    try {
      await currentClient();
      final Directory root = await _rootDirectory();
      await root.create(recursive: true);
      directory = await root.createTemp(OpenhongguoService._profilePrefix);
      final String profilePath =
          OpenhongguoService.profileFile(directory).path;
      // Saat verifikasi matikan SDK device switch: hanya uji device baru ini.
      candidate = await _create(
        ClientOptions(profilePath: profilePath, deviceResets: 0),
      );
      final T? result = await verify(candidate);
      if (result == null) {
        return null;
      }
      // Hanya setelah verifikasi baru diambil: konfigurasi dibuat ulang, SDK retry direset.
      await candidate.release();
      candidate = await _create(ClientOptions(profilePath: profilePath));
      adopt(candidate);
      adopted = true;
      await _dropOwned();
      _owned = directory;
      await _rememberName(directory.path.split(Platform.pathSeparator).last);
      return result;
    } catch (_) {
      // Pemutaran hanya memberi 'satu kesempatan lagi', setiap kegagalan akan kembali ke hasil yang sudah ada dari pemanggil.
      return null;
    } finally {
      if (!adopted) {
        await _retire(candidate);
        if (directory != null) {
          await _delete(directory);
        }
      }
    }
  }

  /// Arsip yang sebelumnya dikelola oleh instance ini sudah tidak digunakan: dihapus agar tidak terus bertambah di disk.
  Future<void> _dropOwned() async {
    final Directory? previous = _owned;
    _owned = null;
    if (previous != null) {
      await _delete(previous);
    }
  }

  Future<void> _retire(OpenhongguoClient? client) async {
    try {
      await client?.release();
    } catch (_) {
      // Gagal merilis klien lama tidak mempengaruhi perangkat baru.
    }
  }

  Future<void> _delete(Directory directory) async {
    try {
      await directory.delete(recursive: true);
    } catch (_) {
      // Direktori tidak bisa dihapus yang tersisa di disk tidak berbahaya.
    }
  }

  /// Ingat profil ini, gunakan langsung saat startup berikutnya, jika tidak akan kembali ke perangkat lama setiap startup.
  static Future<void> _rememberBuiltin(String name) async {
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      await prefs.setString(OpenhongguoService._profilePreference, name);
    } catch (_) {
      // Tidak bisa diingat hanya mempengaruhi startup berikutnya, tidak mempengaruhi hasil yang sudah diambil saat ini.
    }
  }
}

/// Pengecualian bisnis seragam: membawa kode error SDK, apakah bisa di-retry dan saran lama tunggu.
class ApiException implements Exception {
  const ApiException({
    required this.code,
    required this.message,
    required this.retryable,
    this.retryAfterMs,
  });

  final String code;
  final String message;
  final bool retryable;
  final int? retryAfterMs;

  /// Teks petunjuk untuk pengguna.
  String get userMessage {
    switch (code) {
      case 'RATE_LIMITED':
        return 'Permintaan terlalu sering, tunggu sebentar lalu coba lagi';
      case 'ANONYMOUS_LIMITED':
        // API anonim server mengembalikan hasil kosong: kebanyakan karena fluktuasi server (terlihat juga 502,
        // Gagal registrasi interface transport), bukan karena limit device, jadi teks tetap netral.
        return 'Konten gagal diambil untuk sementara, coba lagi nanti';
      case 'DEVICE_REJECTED':
        return 'Konten gagal diambil untuk sementara, coba lagi nanti';
      case 'AUTHENTICATION_REQUIRED':
      case 'CHALLENGE_REQUIRED':
        return 'Konten ini belum mendukung akses anonim';
      case 'CONTENT_UNAVAILABLE':
        return 'Konten sudah dihapus atau belum tersedia';
      case 'TRANSPORT':
        return 'Jaringan bermasalah, periksa koneksi lalu coba lagi';
      default:
        return 'Gagal memuat, silakan coba lagi';
    }
  }

  @override
  String toString() => 'ApiException($code): $message';
}
