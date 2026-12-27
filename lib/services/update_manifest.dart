/// Daftar fallback lokal `updates.json`.
///
/// GitHub API di jaringan lokal bisa tidak terjangkau atau kena rate limit, saat itu baca dari repo
/// `updates.json` (lewat mirror xget / jsDelivr), lalu menurut penamaan aset Release
/// aturan menyusun alamat unduhan. Contoh struktur manifest:
///
/// ```json
/// {
///   "1.5.0": {
///     "date": "2026-11-18",
///     "notes": "## ...",
///     "downloads": {
///       "android-arm64": "https://github.com/...",
///       "windows-x64": "https://github.com/..."
///     }
///   }
/// }
/// ```
///
/// `downloads` opsional: bila ada dipakai lebih dulu, memudahkan koreksi alamat aset setelah rilis; tidak ada menurut
/// Disambung menurut aturan penamaan tetap [assetUrl].
class UpdateManifest {
  const UpdateManifest._();

  /// Nomor versi hanya menerima angka dan titik, hindari memperlakukan key deskriptif sebagai versi.
  static final RegExp _versionPattern = RegExp(r'^\d+(?:\.\d+)*$');

  /// Kandidat alamat: xget diutamakan (koneksi langsung tercepat di Cina), jsDelivr dengan fallback double node,
  /// GitHub raw URL adalah alamat resmi terakhir.
  static List<String> urls({required String owner, required String repo}) {
    return <String>[
      'https://xget.xi-xu.me/gh/$owner/$repo/raw/master/updates.json',
      'https://cdn.jsdelivr.net/gh/$owner/$repo@master/updates.json',
      'https://fastly.jsdelivr.net/gh/$owner/$repo@master/updates.json',
      'https://raw.githubusercontent.com/$owner/$repo/master/updates.json',
    ];
  }

  /// Ambil entri valid dengan nomor versi terbesar dari daftar; kembalikan null jika tidak ada entri valid.
  ///
  /// Item harus memiliki `notes` yang tidak kosong, dengan skrip pembaruan"updates.json kegagalan jika item hilang"
  /// Batasan harus konsisten.
  static UpdateManifestEntry? latest(Map<String, dynamic> json) {
    UpdateManifestEntry? best;
    for (final MapEntry<String, dynamic> item in json.entries) {
      if (!_versionPattern.hasMatch(item.key)) {
        continue;
      }
      final Object? raw = item.value;
      if (raw is! Map) {
        continue;
      }
      final Object? notes = raw['notes'];
      if (notes is! String || notes.trim().isEmpty) {
        continue;
      }
      final Object? date = raw['date'];
      final UpdateManifestEntry entry = UpdateManifestEntry(
        version: item.key,
        notes: notes.trim(),
        publishedAt: date is String ? DateTime.tryParse(date) : null,
        downloads: _stringMap(raw['downloads']),
      );
      if (best == null || isNewerVersion(entry.version, best.version)) {
        best = entry;
      }
    }
    return best;
  }

  /// Gabungkan alamat aset Release berdasarkan kesepakatan rilis.
  ///
  /// Android prefix pakai `v` (`ApexDrama-v1.5.1-arm64-v8a.apk`) , Windows
  /// Tanpa `v` (`ApexDrama-1.5.1-windows-x64-setup.exe`), macOS juga
  /// Tanpa `v` (`ApexDrama-1.5.1-macos-universal.zip`), Linux juga
  /// (`ApexDrama-1.5.1-linux-x64.tar.gz`), iOS menggunakan garis bawah untuk menghubungkan nomor versi
  /// IPA tidak ditandatangani (`ApexDrama-1.5.1_ios_unsigned.ipa`), dengan release.yml
  /// Penamaan produk konsisten. Arsitektur Android diberikan oleh [androidAbi], default arm64.
  static String assetUrl({
    required String owner,
    required String repo,
    required String version,
    required UpdateTarget target,
    String androidAbi = 'arm64-v8a',
  }) {
    final String file = assetName(
      version: version,
      target: target,
      androidAbi: androidAbi,
    );
    return 'https://github.com/$owner/$repo/releases/download/v$version/$file';
  }

  /// Nama file aset (tanpa path). Aturan penamaan hanya ditulis di sini: alamat unduhan, Release
  /// Filter aset dan al probe pengukuran kecepatan mirror disusun berdasarkan ini untuk menghindari perbedaan jika ditulis di tiga tempat.
  static String assetName({
    required String version,
    required UpdateTarget target,
    String androidAbi = 'arm64-v8a',
  }) {
    return switch (target) {
      UpdateTarget.windows => 'ApexDrama-$version-windows-x64-setup.exe',
      UpdateTarget.macos => 'ApexDrama-$version-macos-universal.zip',
      UpdateTarget.linux => 'ApexDrama-$version-linux-x64.tar.gz',
      UpdateTarget.ios => 'ApexDrama-${version}_ios_unsigned.ipa',
      UpdateTarget.android => 'ApexDrama-v$version-$androidAbi.apk',
    };
  }

  /// Perbandingan versi semantik: bandingkan per segmen angka, isi 0 jika jumlah segmen kurang.
  /// 1.10 > 1.9; 1.0.1 > 1.0;  karakter ilegal diperlakukan sebagai 0.
  static bool isNewerVersion(String candidate, String current) {
    final List<int> a = _versionSegments(candidate);
    final List<int> b = _versionSegments(current);
    final int len = a.length > b.length ? a.length : b.length;
    for (int i = 0; i < len; i++) {
      final int x = i < a.length ? a[i] : 0;
      final int y = i < b.length ? b[i] : 0;
      if (x != y) {
        return x > y;
      }
    }
    return false;
  }

  static List<int> _versionSegments(String version) {
    return version
        .split('.')
        .map((String part) => int.tryParse(part.trim()) ?? 0)
        .toList();
  }

  static Map<String, String> _stringMap(Object? raw) {
    final Map<String, String> result = <String, String>{};
    if (raw is Map) {
      for (final MapEntry<dynamic, dynamic> item in raw.entries) {
        final Object? key = item.key;
        final Object? value = item.value;
        if (key is String && value is String && value.trim().isNotEmpty) {
          result[key] = value.trim();
        }
      }
    }
    return result;
  }
}

/// Info versi tunggal di dalam manifest.
class UpdateManifestEntry {
  const UpdateManifestEntry({
    required this.version,
    required this.notes,
    required this.publishedAt,
    required this.downloads,
  });

  final String version;
  final String notes;
  final DateTime? publishedAt;

  /// URL unduh eksplisit opsional, key-nya adalah `android-arm64` / `windows-x64` /
  /// `macos-universal` / `linux-x64`。
  final Map<String, String> downloads;

  /// Alamat unduh eksplisit untuk platform saat ini; mengembalikan null jika tidak dikonfigurasi, pemanggil menggabungkannya menurut aturan penamaan.
  String? downloadFor({required UpdateTarget target}) {
    return downloads[target.manifestKey];
  }
}

/// Lima platform target pembaruan. Penamaan aset rilis dan key `downloads` di `updates.json`
/// semuanya bercabang menurut ini; Android adalah nilai default, mempertahankan konsistensi dengan perilaku historis.
enum UpdateTarget {
  android('android-arm64'),
  windows('windows-x64'),
  macos('macos-universal'),
  linux('linux-x64'),
  ios('ios');

  const UpdateTarget(this.manifestKey);

  /// key untuk platform tersebut di `downloads` dari `updates.json`.
  final String manifestKey;

  /// Menurut cabang platform dart:io; yang lain kembali ke Android.
  /// iOS harus memiliki cabang terpisah: fallback ke Android akan menghasilkan URL APK, sementara di Release
  /// Hanya IPA yang tidak ditandatangani, tidak dapat diinstal oleh pengguna atau alat side-loading.
  static UpdateTarget current({
    required bool isWindows,
    required bool isMacos,
    required bool isLinux,
    required bool isIos,
  }) {
    if (isWindows) {
      return UpdateTarget.windows;
    }
    if (isMacos) {
      return UpdateTarget.macos;
    }
    if (isLinux) {
      return UpdateTarget.linux;
    }
    if (isIos) {
      return UpdateTarget.ios;
    }
    return UpdateTarget.android;
  }
}
