import 'dart:convert';
import 'dart:io';

import 'package:apexduanju/app_state/update_channel_prefs.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:shared_preferences/shared_preferences.dart';

import 'device_profile.dart';
import 'update_integrity.dart';
import 'update_manifest.dart';

/// Cek pembaruan lewat GitHub Release.
///
/// Repo Release (publik): Ris-Project/apkdrama — menyimpan paket instalasi semua platform
/// (Android APK / Windows zip dll) dan catatan pembaruan (Bahasa Indonesia),
/// Kode ada di repo ini. Saat repo belum punya release, API mengembalikan 404, dianggap tidak ada pembaruan.
class UpdateService {
  const UpdateService._();

  /// Linux sudah memiliki pembaruan dalam aplikasi (unduh `linux-x64.tar.gz`, yang
  /// `data/update.sh` mengganti direktori instalasi), tidak lagi seperti sebelumnya yang dinonaktifkan sepenuhnya; keempat platform
  /// Jalankan set yang sama pemeriksaannya.
  static bool get isSupported => true;

  static const String _owner = 'Ris-Project';
  static const String _repo = 'apkdrama';
  static const String _latestUrl =
      'https://api.github.com/repos/$_owner/$_repo/releases/latest';
  static const String _releasesUrl =
      'https://api.github.com/repos/$_owner/$_repo/releases?per_page=20';

  /// Rate limit GitHub anonymous API: hanya 60 per jam per IP. Startup, klik manual, 
  /// Setiap retry akan mengkonsumsi satu kesempatan, dan shared exit (perusahaan/NAT/operator/proxy) mudah penuh.
  /// Setelah mencapai batas, selalu 403. Jadi hasil di-cache [_cacheWindow] menit, gunakan cache langsung dalam jendela,
  /// Tidak mengirimkan permintaan lagi.
  static const Duration _cacheWindow = Duration(minutes: 10);

  /// Batas permintaan untuk API resmi dan daftar mirror: kegagalan harus segera kembali ke jalur fallback, tidak boleh membiarkan
  /// Periksa pemulaiian yang terlalu lama.
  static const Duration _apiTimeout = Duration(seconds: 8);
  static const Duration _manifestTimeout = Duration(seconds: 8);
  static const int _maxManifestBytes = 512 * 1024;

  static const String _cCheckedAt = 'update.checkedAt';
  static const String _cVersion = 'update.version';
  static const String _cNotes = 'update.notes';
  static const String _cUrl = 'update.downloadUrl';
  static const String _cPublishedAt = 'update.publishedAt';
  static const String _cIsPrerelease = 'update.isPrerelease';
  static const String _cSha256 = 'update.sha256';

  /// Kunci cache diisolasi per kanal: kanal stabil mempertahankan nama kunci asli (kompatibel dengan data lama), kanal pra-rilis
  /// Satukan dengan suffix `.prerelease`, kedua channel tidak saling mempengaruhi.
  static String _cacheKey(String base, UpdateChannel channel) =>
      channel == UpdateChannel.prerelease ? '$base.prerelease' : base;

  /// Memeriksa semua kunci cache untuk pembaruan (dua saluran), ini adalah satu-satunya sumber kebenaran untuk logika pembersihan.
  static const List<String> _cacheBases = <String>[
    _cCheckedAt,
    _cVersion,
    _cNotes,
    _cUrl,
    _cPublishedAt,
    _cIsPrerelease,
    _cSha256,
  ];

  /// Hapus cache pemeriksaan pembaruan untuk kedua channel (tidak termasuk preferensi channel itu sendiri dan cache kecepatan mirror).
  /// Dipanggil saat mengganti saluran pembaruan, agar pemeriksaan berikutnya segera menggunakan saluran baru tanpa menungu jendela 10 menit.
  static Future<void> clearCache() async {
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      for (final String base in _cacheBases) {
        await prefs.remove(base);
        await prefs.remove('$base.prerelease');
      }
    } catch (_) {
      // Tidak bisa dihapus hanya berarti masih menggunakan cache lama, tidak memblok switch.
    }
  }

  /// Periksa versi terbaru.
  ///
  /// Mengembalikan [UpdateInfo] jika ada versi baru untuk diperbarui; mengembalikan null jika sudah versi terbaru
  /// (Termasuk repositori yang belum memiliki release); kesalahan jaringan seperti repositori tidak dapat diakses dilemparkan [UpdateException] apa adanya,
  /// Pesan teks petunjuk ditentukan oleh pemanggil.
  ///
  /// [channel] saat channel pra-rilis, ubah pencarian ke daftar `/releases` (termasuk pra-rilis dan rilis resmi
  /// Versi dicampur, pilih nomor versi murni angka terbesar), ketika API daftar tidak dapat diakses kembali ke jalur daftar stabil,
  /// Memastikan pengguna pra-rilis tetap menerima notifikasi versi stabil meski terbatas jaringannya.
  ///
  /// [useCache] saat true, di [_cacheWindow] pemeriksaan berulang langsung menggunakan hasil sebelumnya,
  /// Hindari membuang kuota API anonim pada koneksi yang gagal.
  static Future<UpdateInfo?> check(
    String currentVersion, {
    bool useCache = true,
    UpdateChannel channel = UpdateChannel.stable,

    /// Untuk injeksi tes; default API resmi terbaru (saluran stabil).
    String? apiUrl,

    /// Untuk injeksi tes; alamat daftar `/releases` untuk saluran pra-rilis.
    String? releasesUrl,

    /// Untuk injeksi tes; default [UpdateManifest.urls].
    List<String>? manifestUrls,

    /// Untuk injeksi tes; default ditentukan oleh platform saat ini menggunakan dart:io. Proses tes selalu di host
    /// Platform, hanya dengan ini aset pemfilteran untuk Linux/macOS bisa tercover.
    @visibleForTesting UpdateTarget? targetOverride,

    /// Untuk injeksi tes; token arsitektur paket yang dipilih berdasarkan ABI perangkat Android. Defaultnya periksa perangkat
    /// Saluran, jika tidak ditemukan (bukan Android, tidak ada saluran) gunakan perilaku historis arm64.
    @visibleForTesting String? androidAbiTokenOverride,
  }) async {
    if (!isSupported) {
      return null;
    }
    final UpdateTarget target = targetOverride ?? _currentTarget();
    // Android memilih paket berdasarkan ABI perangkat: ambil sekali lalu lewatkan tiga path. Deteksi gagal (tidak ada
    //binding murni pengujian satuan, paket lama tanpa saluran ini, dll) hanya kembali ke perilaku default arm64,
    // Jangan pernah memperlambat pemeriksaan pembaruan itu sendiri.
    String? androidAbiToken = androidAbiTokenOverride;
    if (androidAbiToken == null && target == UpdateTarget.android) {
      try {
        androidAbiToken = await deviceAndroidAbiToken();
      } on Object {
        androidAbiToken = null;
      }
    }
    if (useCache) {
      final UpdateInfo? cached = await _readCache(currentVersion, channel);
      if (cached != null) {
        return cached;
      }
      final bool? cachedNoUpdate = await _readCacheSaysLatest(
        currentVersion,
        channel,
      );
      if (cachedNoUpdate == true) {
        return null;
      }
    }

    // Saluran stabil: API resmi 'latest' diutamakan, jika gagal baca updates.json dari mirror domestik.
    // Saluran pra-rilis: daftar `/releases` diutamakan, kegagalan kembali ke daftar (daftar hanya menampung
    // Versi stabil yang sudah dirilis resmi tidak akan secara tidak sengaja mempromosikan versi pre-release).
    final String primaryUrl = channel == UpdateChannel.prerelease
        ? (releasesUrl ?? _releasesUrl)
        : (apiUrl ?? _latestUrl);
    try {
      final UpdateInfo? info = channel == UpdateChannel.prerelease
          ? await _checkViaReleasesList(
              currentVersion,
              primaryUrl,
              channel,
              target,
              androidAbiToken: androidAbiToken,
            )
          : await _checkViaApi(
              currentVersion,
              primaryUrl,
              channel,
              target,
              androidAbiToken: androidAbiToken,
            );
      return info;
    } catch (error) {
      // Gagal pada API / daftar pra-rilis resmi: kembali ke daftar mirror domestik.
      // UpdateException keeps original text (rate limiting etc. already translated), other exceptions translated to
      // Teks jaringan umum; dua bagian sebelumnya ditulis ulang untuk fallback, mudah terlewatkan saat mengubah strategi.
      final (bool reached, UpdateInfo? info) = await _checkViaManifest(
        currentVersion,
        channel: channel,
        target: target,
        manifestUrls: manifestUrls,
        androidAbiToken: androidAbiToken,
      );
      if (reached) {
        return info;
      }
      if (error is UpdateException) {
        rethrow;
      }
      throw const UpdateException('Jaringan bermasalah, coba lagi nanti');
    }
  }

  /// Target pembaruan untuk platform saat ini. Pemfilteran aset selalu mengacu pada ini, bukan dengan menanyakan langsung di berbagai tempat
  /// `Platform`——pengujian bergantung pada `targetOverride` dari [check] untuk menimpa cabang ini.
  static UpdateTarget _currentTarget() {
    return UpdateTarget.current(
      isWindows: Platform.isWindows,
      isMacos: Platform.isMacOS,
      isLinux: Platform.isLinux,
      isIos: Platform.isIOS,
    );
  }

  /// Pemeriksaan API GitHub resmi. 404 dianggap sebagai repositori belum memiliki release, langsung kembalikan null.
  static Future<UpdateInfo?> _checkViaApi(
    String currentVersion,
    String apiUrl,
    UpdateChannel channel,
    UpdateTarget target, {
    String? androidAbiToken,
  }) async {
    final HttpClient client = HttpClient()..connectionTimeout = _apiTimeout;
    try {
      final HttpClientRequest request = await client
          .getUrl(Uri.parse(apiUrl))
          .timeout(_apiTimeout);
      request.headers.set(
        HttpHeaders.acceptHeader,
        'application/vnd.github+json',
      );
      request.headers.set(HttpHeaders.userAgentHeader, 'ApexDrama-App');
      final HttpClientResponse response = await request.close().timeout(
        _apiTimeout,
      );
      // 404: repository belum memiliki release apa pun — jalur normal, bukan error.
      if (response.statusCode == HttpStatus.notFound) {
        return null;
      }
      if (response.statusCode == HttpStatus.forbidden) {
        // Rate limiting adalah penyebab utama 403: terjemahkan sisa waktu tunggu ke bahasa manusia, bukan 'server mengembalikan 403'.
        throw UpdateException(_rateLimitMessage(response));
      }
      if (response.statusCode != HttpStatus.ok) {
        throw UpdateException('Server mengembalikan ${response.statusCode}');
      }
      final String body = await response
          .transform(utf8.decoder)
          .join()
          .timeout(_apiTimeout);
      final Map<String, dynamic> json =
          jsonDecode(body) as Map<String, dynamic>;

      final String tag = (json['tag_name'] as String?)?.trim() ?? '';
      final String latest = tag.replaceFirst(RegExp('^v'), '');
      final bool newer =
          latest.isNotEmpty &&
          UpdateManifest.isNewerVersion(latest, currentVersion);
      final List<dynamic>? assets = json['assets'] as List<dynamic>?;
      final String url = _trustedUrl(
        _pickApkUrl(assets, target, androidAbiToken: androidAbiToken),
        version: latest,
        fallback: _releasePageUrl(),
      );
      final UpdateInfo info = UpdateInfo(
        version: latest,
        notes: (json['body'] as String?)?.trim() ?? '',
        downloadUrl: url,
        sha256: _digestOf(assets, url),
        publishedAt: DateTime.tryParse(json['published_at'] as String? ?? ''),
      );
      await _writeCache(info, newer: newer, channel: channel);
      return newer ? info : null;
    } finally {
      client.close(force: true);
    }
  }

  /// Channel pra-rilis: periksa daftar di `/releases`, pilih entri dengan nomor versi murni angka terbesar.
  ///
  /// Daftar diurut menurut waktu pembuatan terbalik, prerelease dan rilis resmi bercampur (saat menjadi rilis resi, nomor versi tidak diubah, rilis
  /// Versi adalah pra-rilis yang pernah diterbitkan), jadi bandingkan nomor versi bukan urutan daftar atau
  /// prerelease tag selection; entries with non-pure-numeric tags (like historical manual tags) are skipped.
  /// Pindai 20 item daftar secara lengkap, tidak berhenti lebih awal jika versi saat ini ditemukan — daftar diurut berdasarkan waktu,
  /// Versi tidak menjamin monoton, berhenti lebih dini berisiko melewatkan deteksi.
  static Future<UpdateInfo?> _checkViaReleasesList(
    String currentVersion,
    String apiUrl,
    UpdateChannel channel,
    UpdateTarget target, {
    String? androidAbiToken,
  }) async {
    final HttpClient client = HttpClient()..connectionTimeout = _apiTimeout;
    try {
      final HttpClientRequest request = await client
          .getUrl(Uri.parse(apiUrl))
          .timeout(_apiTimeout);
      request.headers.set(
        HttpHeaders.acceptHeader,
        'application/vnd.github+json',
      );
      request.headers.set(HttpHeaders.userAgentHeader, 'ApexDrama-App');
      final HttpClientResponse response = await request.close().timeout(
        _apiTimeout,
      );
      if (response.statusCode == HttpStatus.forbidden) {
        throw UpdateException(_rateLimitMessage(response));
      }
      if (response.statusCode != HttpStatus.ok) {
        throw UpdateException('Server mengembalikan ${response.statusCode}');
      }
      final String body = await response
          .transform(utf8.decoder)
          .join()
          .timeout(_apiTimeout);
      final Object? decoded = jsonDecode(body);
      if (decoded is! List) {
        throw const UpdateException('Format data server tidak wajar');
      }

      // Hanya nomor versi murni angka (tag hapus prefix v) yang ikut dibandingkan.
      final RegExp versionPattern = RegExp(r'^\d+(?:\.\d+)*$');
      Map<String, dynamic>? best;
      String? bestVersion;
      for (final Object? item in decoded) {
        if (item is! Map) {
          continue;
        }
        final Map<String, dynamic> entry = item.cast<String, dynamic>();
        final String tag =
            (entry['tag_name'] as String?)?.trim() ?? '';
        final String version = tag.replaceFirst(RegExp('^v'), '');
        if (!versionPattern.hasMatch(version)) {
          continue;
        }
        if (bestVersion == null ||
            UpdateManifest.isNewerVersion(version, bestVersion)) {
          best = entry;
          bestVersion = version;
        }
      }
      if (best == null || bestVersion == null) {
        // list kosong atau tidak ada item yang bisa dibandingkan: lempar error untuk check() gunakan fallback stable,
        // gunakan semantics yang sama dengan 'fallback daftar saat API tidak terjangkau'.
        throw const UpdateException('Tidak ada versi yang bisa dibandingkan di daftar');
      }
      final bool newer = UpdateManifest.isNewerVersion(
        bestVersion,
        currentVersion,
      );
      final List<dynamic>? assets = best['assets'] as List<dynamic>?;
      final String picked = _pickApkUrl(
        assets,
        target,
        androidAbiToken: androidAbiToken,
      );
      final String tagPage =
          'https://github.com/$_owner/$_repo/releases/tag/v$bestVersion';
      // Saat aset tidak cocok, _pickApkUrl fallback ke /releases/latest — halaman latest
      // Jangan pernah include pre-release package, pengguna akan 'klik tapi tidak bisa diunduh'. Untuk pre-release, kembalikan ke
      // Halaman Rilis untuk versi ini.
      final String url = picked == _releasePageUrl()
          ? tagPage
          : _trustedUrl(picked, version: bestVersion, fallback: tagPage);
      final UpdateInfo info = UpdateInfo(
        version: bestVersion,
        notes: (best['body'] as String?)?.trim() ?? '',
        downloadUrl: url,
        sha256: _digestOf(assets, url),
        publishedAt: DateTime.tryParse(
          best['published_at'] as String? ?? '',
        ),
        isPrerelease: best['prerelease'] == true,
      );
      await _writeCache(info, newer: newer, channel: channel);
      return newer ? info : null;
    } finally {
      client.close(force: true);
    }
  }

  /// Fallback domestik: baca `updates.json` dari mirror.
  ///
  /// Mengembalikan `(apakah daftar terbaca, info pembaruan)`. Saat daftar tercapai tapi versi tidak lebih baru dari yang saat ini,
  /// Item kedua adalah null——ini hasil normal, tidak boleh throw error lagi.
  static Future<(bool, UpdateInfo?)> _checkViaManifest(
    String currentVersion, {
    required UpdateChannel channel,
    required UpdateTarget target,
    List<String>? manifestUrls,
    String? androidAbiToken,
  }) async {
    final Map<String, dynamic>? json = await _fetchManifest(manifestUrls);
    if (json == null) {
      return (false, null);
    }
    final UpdateManifestEntry? entry = UpdateManifest.latest(json);
    if (entry == null) {
      return (true, null);
    }
    final bool newer = UpdateManifest.isNewerVersion(
      entry.version,
      currentVersion,
    );
    // Daftar berasal dari mirror, nilai `downloads` di dalamnya tidak dapat dipercaya: hanya percaya versi repositori ini
    // Aset Release, jika tidak ikuti aturan penamaan untuk menggabungkan.
    final String built = UpdateManifest.assetUrl(
      owner: _owner,
      repo: _repo,
      version: entry.version,
      target: target,
      androidAbi: androidAbiToken ?? 'arm64-v8a',
    );
    // Daftar eksplisit `downloads.android-arm64` hanya berlaku untuk perangkat arm64; 32-bit
    // Perangkat melewati ini, gunakan armeabi address yang disusun dari ABI.
    final bool arm64ExplicitMismatch =
        target == UpdateTarget.android &&
        androidAbiToken == 'armeabi-v7a';
    final UpdateInfo info = UpdateInfo(
      version: entry.version,
      notes: entry.notes,
      downloadUrl: _trustedUrl(
        (arm64ExplicitMismatch ? null : entry.downloadFor(target: target)) ??
            built,
        version: entry.version,
        fallback: built,
      ),
      publishedAt: entry.publishedAt,
    );
    await _writeCache(info, newer: newer, channel: channel);
    return (true, newer ? info : null);
  }

  /// Alamat unduhan melewati daftar putih (lihat [UpdateIntegrity.allowedDownloadUrl]); tidak sesuai
  /// Kembali ke [fallback] (halaman rilis atau alamat tetap yang disusun menurut aturan penamaan).
  static String _trustedUrl(
    String url, {
    required String version,
    required String fallback,
  }) {
    return UpdateIntegrity.allowedDownloadUrl(
          url,
          owner: _owner,
          repo: _repo,
          version: version,
        )
        ?? fallback;
  }

  /// Ringkasan GitHub untuk aset yang dipilih; kembali ke halaman rilis atau null jika aset tidak memiliki digest.
  static String? _digestOf(List<dynamic>? assets, String url) {
    if (assets == null) {
      return null;
    }
    for (final dynamic asset in assets) {
      if (asset is Map && asset['browser_download_url'] == url) {
        return UpdateIntegrity.parseDigest(asset['digest']);
      }
    }
    return null;
  }

  /// Coba mirror daftar secara berurutan: xget yang paling segar dan biasanya tercepat di dalam negeri, gagal lalu fallback ke
  /// jsDelivr / raw。
  ///
  /// Jangan gunakan konkurensi "jawab cepat": `@master` jsDelivr memiliki cache, yang pertama mungkin kembali daftar lama,
  /// akan melewatkan versi yang baru dirilis.
  static Future<Map<String, dynamic>?> _fetchManifest(
    List<String>? injectedUrls,
  ) async {
    final List<String> urls =
        injectedUrls ?? UpdateManifest.urls(owner: _owner, repo: _repo);
    for (final String url in urls) {
      final Map<String, dynamic>? json = await _fetchJson(url);
      if (json != null) {
        return json;
      }
    }
    return null;
  }

  /// Alamat daftar tunggal: 6s koneksi, 8s baca timeout; bukan 200 / bukan JSON / terlalu besar dianggap gagal.
  static Future<Map<String, dynamic>?> _fetchJson(String url) async {
    final HttpClient client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 6);
    try {
      final HttpClientRequest request = await client
          .getUrl(Uri.parse(url))
          .timeout(_manifestTimeout);
      request.headers.set(HttpHeaders.userAgentHeader, 'ApexDrama-App');
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      final HttpClientResponse response = await request.close().timeout(
        _manifestTimeout,
      );
      if (response.statusCode != HttpStatus.ok) {
        await response.drain<void>().catchError((Object _) => response);
        return null;
      }
      if (response.contentLength > _maxManifestBytes) {
        await response.drain<void>().catchError((Object _) => response);
        return null;
      }
      final String body = await response
          .transform(utf8.decoder)
          .join()
          .timeout(_manifestTimeout);
      final Object? decoded = jsonDecode(body);
      if (decoded is Map<String, dynamic>) {
        return decoded;
      }
      if (decoded is Map) {
        return decoded.cast<String, dynamic>();
      }
      return null;
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  /// Pesan untuk 403:  sertakan waktu reset kuota dari GitHub (x-ratelimit-reset).
  static String _rateLimitMessage(HttpClientResponse response) {
    final String? resetHeader = response.headers.value('x-ratelimit-reset');
    final int resetSeconds = int.tryParse(resetHeader ?? '') ?? 0;
    if (resetSeconds <= 0) {
      return 'Permintaan API GitHub terlalu sering, coba lagi nanti';
    }
    final int now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final int waitMinutes = ((resetSeconds - now) / 60).ceil();
    if (waitMinutes <= 0) {
      return 'Permintaan API GitHub terlalu sering, silakan coba lagi';
    }
    return 'API GitHub dibatasi, coba lagi dalam $waitMinutes menit';
  }

  /// Baca cache: jika ada dalam jendela dan benar-benar ada pembaruan, kembalikan [UpdateInfo].
  static Future<UpdateInfo?> _readCache(
    String currentVersion,
    UpdateChannel channel,
  ) async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    if (!_isFresh(prefs, channel)) {
      return null;
    }
    final String version =
        prefs.getString(_cacheKey(_cVersion, channel)) ?? '';
    final String url = prefs.getString(_cacheKey(_cUrl, channel)) ?? '';
    // "Sudah Terbaru" cache hanya menulis nomor versi, tidak menulis alamat unduhan. Tidak bisa dianggap sebagai pembaruan.
    // Hasil: setelah pengguna downgrade, nomor versi lama masih lebih besar dari versi saat ini, akan muncul popup tanpa alamat unduhan
    // Pembaruan palsu.
    if (version.isEmpty ||
        url.isEmpty ||
        !UpdateManifest.isNewerVersion(version, currentVersion)) {
      return null;
    }
    // Alamat di cache juga harus melalui whitelist: cache atau data kotor yang ditulis oleh versi lama tidak bisa melewati
    // Pemeriksaan alamat unduhan.
    final String? trustedUrl = UpdateIntegrity.allowedDownloadUrl(
      url,
      owner: _owner,
      repo: _repo,
      version: version,
    );
    if (trustedUrl == null) {
      return null;
    }
    return UpdateInfo(
      version: version,
      notes: prefs.getString(_cacheKey(_cNotes, channel)) ?? '',
      downloadUrl: trustedUrl,
      // Cache ditulis sendiri; masih di-parse sekali dalam format ringkasan, nilai kotor tidak boleh dijadikan dasar validasi.
      sha256: UpdateIntegrity.parseDigest(
        'sha256:${prefs.getString(_cacheKey(_cSha256, channel)) ?? ''}',
      ),
      publishedAt: DateTime.tryParse(
        prefs.getString(_cacheKey(_cPublishedAt, channel)) ?? '',
      ),
      isPrerelease: prefs.getBool(_cacheKey(_cIsPrerelease, channel)) ?? false,
    );
  }

  /// Baca cache: jika dalam jendela dan pemeriksaan sebelumnya menandai 'sudah terbaru', kembalikan true.
  ///
  /// Versi cache tidak boleh dianggap valid jika lebih baru dari versi saat ini: ini adalah penanda yang ditulis oleh versi yang lebih tinggi (pengguna
  /// Versi saat ini harus diperiksa ulang saat di-downgrade atau menjalankan paket uji.
  static Future<bool?> _readCacheSaysLatest(
    String currentVersion,
    UpdateChannel channel,
  ) async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    if (!_isFresh(prefs, channel)) {
      return null;
    }
    final String version =
        prefs.getString(_cacheKey(_cVersion, channel)) ?? '';
    if (version.isEmpty) {
      return null;
    }
    return !UpdateManifest.isNewerVersion(version, currentVersion);
  }

  static bool _isFresh(SharedPreferences prefs, UpdateChannel channel) {
    final int checkedAt =
        prefs.getInt(_cacheKey(_cCheckedAt, channel)) ?? 0;
    if (checkedAt <= 0) {
      return false;
    }
    final int elapsed =
        DateTime.now().millisecondsSinceEpoch - checkedAt;
    return elapsed >= 0 && elapsed < _cacheWindow.inMilliseconds;
  }

  static Future<void> _writeCache(
    UpdateInfo info, {
    required bool newer,
    required UpdateChannel channel,
  }) async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    final String kCheckedAt = _cacheKey(_cCheckedAt, channel);
    final String kVersion = _cacheKey(_cVersion, channel);
    final String kNotes = _cacheKey(_cNotes, channel);
    final String kUrl = _cacheKey(_cUrl, channel);
    final String kPublishedAt = _cacheKey(_cPublishedAt, channel);
    final String kIsPrerelease = _cacheKey(_cIsPrerelease, channel);
    await prefs.setInt(kCheckedAt, DateTime.now().millisecondsSinceEpoch);
    if (!newer) {
      // Sudah versi terbaru: simpan nomor versi untuk pengecekan, tapi tidak dianggap sebagai hasil yang dapat diperbarui.
      await prefs.setString(
        kVersion,
        info.version.isEmpty ? '0.0.0' : info.version,
      );
      await prefs.remove(kNotes);
      await prefs.remove(kUrl);
      await prefs.remove(kPublishedAt);
      await prefs.remove(kIsPrerelease);
      return;
    }
    await prefs.setString(kVersion, info.version);
    await prefs.setString(kNotes, info.notes);
    await prefs.setString(kUrl, info.downloadUrl);
    final String kSha256 = _cacheKey(_cSha256, channel);
    final String? digest = info.sha256;
    if (digest == null) {
      await prefs.remove(kSha256);
    } else {
      await prefs.setString(kSha256, digest);
    }
    await prefs.setString(
      kPublishedAt,
      info.publishedAt?.toIso8601String() ?? '',
    );
    await prefs.setBool(kIsPrerelease, info.isPrerelease);
  }

  /// Pilih aset unduhan platform saat ini dari release assets (percabangan menurut [target]):
  /// - Windows: installer exe dengan nama `windows-x64` diutamakan, kemudian zip/msix dengan nama sama;
  /// - macOS: `.zip`, nama yang mengandung `macos` diutamakan;
  /// - Linux: `.tar.gz`, nama yang mengandung `linux-x64` diutamakan;
  /// - iOS: `.ipa`, nama yang mengandung `ios` diutamakan;
  /// - Android: `.apk`, pilih arsitektur ber ABI perangkat ([androidAbiToken]), unknown
  ///   Pertahankan perilaku lama dengan arm64-v8a diutamakan;
  /// Jika tidak ada, kembali ke halaman release (pilih manual di browser).
  static String _pickApkUrl(
    List<dynamic>? assets,
    UpdateTarget target, {
    String? androidAbiToken,
  }) {
    if (assets == null || assets.isEmpty) {
      return _releasePageUrl();
    }
    return switch (target) {
      UpdateTarget.windows => _pickWindowsAssetUrl(assets),
      UpdateTarget.macos => _pickMacosAssetUrl(assets),
      UpdateTarget.linux => _pickLinuxAssetUrl(assets),
      UpdateTarget.ios => _pickIosAssetUrl(assets),
      UpdateTarget.android =>
        _pickAndroidApkUrl(assets, abiToken: androidAbiToken),
    };
  }

  /// Filter aset Linux: hanya mengenali tar.gz dengan nama yang mengandung `linux-x64` (konvensi penamaan rilis
  /// `ApexDrama-<versi>-linux-x64.tar.gz`), tidak ditemukan akan kembali ke halaman rilis.
  ///
  /// Tidak bisa longgar seperti "semua tar.gz dianggap valid": paket sumber di repo juga termasuk
  /// tar.gz, downloaded package will be unextractable with no install directory. Windows / macOS users
  /// aset dengan suffix berbeda, tidak akan terpilih secara alami.
  ///
  /// Setelah mendapatkan alamat, diunduh oleh [UpdatePrompt], lalu diberikan ke `data/update.sh` yang terdapat dalam paket.
  /// Ganti direktori instalasi—Linux tidak memiliki 'installer sistem' yang dapat digabungkan.
  static String _pickLinuxAssetUrl(List<dynamic> assets) {
    for (final dynamic asset in assets) {
      final Map<String, dynamic> a = asset as Map<String, dynamic>;
      final String name = (a['name'] as String?) ?? '';
      final String url = (a['browser_download_url'] as String?) ?? '';
      if (url.isEmpty || !name.endsWith('.tar.gz')) {
        continue;
      }
      if (name.toLowerCase().contains('linux-x64')) {
        return url;
      }
    }
    return _releasePageUrl();
  }

  /// macOS asset filtering: hanya mengenali zip dengan nama mengandung `macos` (konvensi penamaan rilis
  /// `ApexDrama-<versi>-macos-universal.zip`), tidak ditemukan akan kembali ke halaman rilis.
  ///
  /// Di sini tidak bisa seperti Windows yang menerima 'zip apa saja' sebagai fallback: repositori merilis secara bersamaan
  /// `ApexDrama-<versi>-windows-x64.zip`, pencocokan longgar akan memasang paket Windows ke macOS
  /// Pengguna, file yang diunduh tidak bisa dibuka sama sekali.
  ///
  /// Tidak masuk ke instalasi otomatis dalam aplikasi: mengganti .app yang sedang berjalan perlu membunuh diri sendiri dulu lalu memulai proses pembantu,
  /// Tidak efisien dalam skenario distribusi. Setelah mendapatkan alamat, [UpdatePrompt] membuka web, dan pengguna menariknya sendiri ke dalam
  /// "Aplikasi".
  static String _pickMacosAssetUrl(List<dynamic> assets) {
    for (final dynamic asset in assets) {
      final Map<String, dynamic> a = asset as Map<String, dynamic>;
      final String name = (a['name'] as String?) ?? '';
      final String url = (a['browser_download_url'] as String?) ?? '';
      if (url.isEmpty || !name.endsWith('.zip')) {
        continue;
      }
      if (name.toLowerCase().contains('macos')) {
        return url;
      }
    }
    return _releasePageUrl();
  }

  /// Hanya untuk pengujian: ekspos [filter aset macOS][_pickMacosAssetUrl].
  ///
  /// `_pickApkUrl` mengikuti cabang [UpdateTarget], proses pengujian berjalan di host,
  /// Tidak bisa mencakup macOS dengan platform default, jadi dikelompokkan secara terpisah.
  @visibleForTesting
  static String pickMacosAssetUrlForTest(List<dynamic> assets) =>
      _pickMacosAssetUrl(assets);

  /// iOS asset filtering: hanya mengenali ipa dengan nama mengandung `ios` (konvensi penamaan rilis
  /// `ApexDrama-<versi>_ios_unsigned.ipa`), tidak ditemukan akan kembali ke halaman rilis.
  ///
  /// Sama seperti macOS tidak bisa longgar: APK di cabang Android akan masuk ke iOS
  /// Pengguna, file yang diunduh tidak dapat diinstal.
  ///
  /// Tidak masuk ke instalasi otomatis dalam aplikasi: paket adalah IPA yang tidak ditandatangani, harus melalui SideStore / AltStore
  /// Tunggu tanda tangan instalasi (lihat tombol instalasi langsung di [UpdatePrompt]).
  static String _pickIosAssetUrl(List<dynamic> assets) {
    for (final dynamic asset in assets) {
      final Map<String, dynamic> a = asset as Map<String, dynamic>;
      final String name = (a['name'] as String?) ?? '';
      final String url = (a['browser_download_url'] as String?) ?? '';
      if (url.isEmpty || !name.endsWith('.ipa')) {
        continue;
      }
      if (name.toLowerCase().contains('ios')) {
        return url;
      }
    }
    return _releasePageUrl();
  }

  /// Hanya untuk pengujian: ekspos [filter aset iOS][_pickIosAssetUrl], alasan sama dengan macOS.
  @visibleForTesting
  static String pickIosAssetUrlForTest(List<dynamic> assets) =>
      _pickIosAssetUrl(assets);

  /// Filter aset Windows: installer exe dengan nama mengandung `windows-x64` diutamakan (setelah selesai mengunduh
  /// langsung menjalankan instalasi), kedua paket portabel zip/msix dengan nama sama, ketiga file dengan ekstensi apa pun yang cocok
  /// aset, jika tidak ada keduanya akan fallback ke halaman release.
  ///
  /// Tidak bisa hanya "windows-x64 pertama yang dikembalikan": Rilis memiliki zip portabel sekaligus,
  /// Urutan daftar berubah maka akan diunduh sebagai zip, lalu harus diekstrak manual untuk menemukan installer-nya.
  static String _pickWindowsAssetUrl(List<dynamic> assets) {
    String? windowsAny;
    String? any;
    for (final dynamic asset in assets) {
      final Map<String, dynamic> a = asset as Map<String, dynamic>;
      final String name = (a['name'] as String?) ?? '';
      final String url = (a['browser_download_url'] as String?) ?? '';
      if (url.isEmpty || !_isWindowsAssetName(name)) {
        continue;
      }
      final String lowerName = name.toLowerCase();
      if (lowerName.contains('windows-x64')) {
        if (lowerName.endsWith('.exe')) {
          return url;
        }
        windowsAny ??= url;
      } else {
        any ??= url;
      }
    }
    return windowsAny ?? any ?? _releasePageUrl();
  }

  /// Hanya untuk pengujian: ekspos [filter aset Windows][_pickWindowsAssetUrl], alasan sama dengan macOS.
  @visibleForTesting
  static String pickWindowsAssetUrlForTest(List<dynamic> assets) =>
      _pickWindowsAssetUrl(assets);

  static bool _isWindowsAssetName(String name) {
    return name.endsWith('.zip') ||
        name.endsWith('.msix') ||
        name.endsWith('.exe');
  }

  /// Filter aset Android: pilih paket arsitektur berdasarkan ABI perangkat (`abiToken`) .
  /// - Diketahui 32-bit (`armeabi-v7a`): paket armeabi diutamakan, tidak pernah beri paket arm64
  ///   (tidak bisa dipasang), fallback ke halaman release jika tidak ada yang cocok;
  /// - arm64 atau ABI unknown: paket arm64 diutamakan, lalu sembarang .apk (armeabi bisa di
  ///   (kompatibel di perangkat arm64), pertahankan perilaku lama.
  static String _pickAndroidApkUrl(
    List<dynamic> assets, {
    String? abiToken,
  }) {
    final bool is32BitOnly = abiToken == 'armeabi-v7a';
    final String preferredToken =
        is32BitOnly ? 'armeabi-v7a' : 'arm64-v8a';
    String? any;
    for (final dynamic asset in assets) {
      final Map<String, dynamic> a = asset as Map<String, dynamic>;
      final String name = (a['name'] as String?) ?? '';
      final String url = (a['browser_download_url'] as String?) ?? '';
      if (url.isEmpty || !name.endsWith('.apk')) {
        continue;
      }
      if (name.contains(preferredToken)) {
        return url;
      }
      // Perangkat 32-bit hanya menerima paket armeabi: tidak ada match lebih baik kembali ke halaman daripada memberi paket arm64.
      if (is32BitOnly && name.contains('arm64-v8a')) {
        continue;
      }
      any ??= url;
    }
    return any ?? _releasePageUrl();
  }

  /// Hanya untuk pengujian: ekspos [filter aset Android][_pickAndroidApkUrl], alasan sama dengan macOS.
  @visibleForTesting
  static String pickAndroidApkUrlForTest(
    List<dynamic> assets, {
    String? abiToken,
  }) => _pickAndroidApkUrl(assets, abiToken: abiToken);

  static String _releasePageUrl() =>
      'https://github.com/$_owner/$_repo/releases/latest';
}

/// Info pembaruan yang tersedia.
class UpdateInfo {
  const UpdateInfo({
    required this.version,
    required this.notes,
    required this.downloadUrl,
    this.sha256,
    this.publishedAt,
    this.isPrerelease = false,
  });

  /// Nomor versi baru (tag tanpa prefix v), misalnya 1.0.1.
  final String version;

  /// Isi penjelasan Release (Markdown asli, UI ditampilkan sebagai teks biasa per baris).
  final String notes;

  /// Alamat unduhan (buka di browser): Android adalah APK, Windows adalah zip/msix/exe
  /// Paket instalasi; jika tidak ada aset yang cocok, kembali ke halaman release.
  final String downloadUrl;

  /// SHA-256 dari GitHub API untuk asset ini (heksadesimal kecil) , sumber tepercaya untuk verifikasi download.
  /// dasarnya; dari mirror list, atau fallback ke halaman rilis adalah null.
  final String? sha256;

  final DateTime? publishedAt;

  /// apakah ini adalah Prerelease Release GitHub (hanya true untuk saluran pra-rilis).
  final bool isPrerelease;
}

/// Gagal pemeriksaan (jaringan tak terjangkau / layanan bermasalah).
class UpdateException implements Exception {
  const UpdateException(this.message);

  final String message;

  @override
  String toString() => message;
}
