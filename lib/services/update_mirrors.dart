/// Perakitan URL dan pengurutan mirror unduhan paket pembaruan.
///
/// Format ketiga mirror berbeda:
/// - xget：`github.com/owner/repo/...` → `xget.xi-xu.me/gh/owner/repo/...`；
/// - ghfast / gh-proxy: prefix + URL asli lengkap.
///
/// Urutan default hanya dipakai sebelum speedtest startup selesai; hasil speedtest oleh
/// Ditulis ke cache oleh `update_mirror_probe.dart`.
class UpdateMirrors {
  const UpdateMirrors._();

  static const String xgetId = 'xget';
  static const String ghfastId = 'ghfast';
  static const String ghProxyId = 'gh-proxy';

  /// Urutan unduhan default: pengujian menunjukkan gh-proxy memiliki latensi byte pertama terendah, diikuti xget, dan ghfast paling lambat.
  /// Hasil pengukuran kecepatan saat memulai akan ditimpa oleh hasil pengukuran aktual.
  static const List<String> defaultOrder = <String>[
    ghProxyId,
    xgetId,
    ghfastId,
  ];

  /// Urutan pengujian kecepatan di background terpisah dari urutan unduhan default, untuk menghindari perubahan urutan default mempengaruhi "yang pertama
  /// Deviasi dari 'mirror yang diuji'.
  static const List<String> probeOrder = <String>[
    xgetId,
    ghfastId,
    ghProxyId,
  ];

  static const Map<String, String> _prefixes = <String, String>{
    ghfastId: 'https://ghfast.top/',
    ghProxyId: 'https://gh-proxy.com/',
  };

  static const String _xgetPrefix = 'https://xget.xi-xu.me/gh';

  /// Gabungkan alamat unduhan berdasarkan id mirror; alamat non-GitHub tidak akan menghasilkan tautan xget.
  static String? url(String id, String assetUrl) {
    if (id == xgetId) {
      return _xgetUrl(assetUrl);
    }
    final String? prefix = _prefixes[id];
    return prefix == null ? null : '$prefix$assetUrl';
  }

  /// Hasilkan kandidat alamat unduhan: urutkan berdasarkan [order], mirror yang tidak terdaftar ditambahkan di akhir,
  /// Tautan resmi selalu menjadi pilihan terakhir.
  static List<String> candidates(String assetUrl, {List<String>? order}) {
    final List<String> ids = <String>[];
    for (final String id in <String>[...?order, ...defaultOrder]) {
      if (!ids.contains(id)) {
        ids.add(id);
      }
    }
    final List<String> urls = <String>[];
    for (final String id in ids) {
      final String? url = UpdateMirrors.url(id, assetUrl);
      if (url != null) {
        urls.add(url);
      }
    }
    urls.add(assetUrl);
    return urls;
  }

  /// Mirror hostname → mirror id; kembalikan null jika bukan mirror yang dikenal.
  static String? idForHost(String host) {
    for (final MapEntry<String, String> entry in _prefixes.entries) {
      if (Uri.parse(entry.value).host == host) {
        return entry.key;
      }
    }
    return Uri.parse('$_xgetPrefix/').host == host ? xgetId : null;
  }

  static String? _xgetUrl(String assetUrl) {
    final Uri? uri = Uri.tryParse(assetUrl);
    if (uri == null || uri.host != 'github.com') {
      return null;
    }
    if (uri.path.isEmpty || uri.path == '/') {
      return null;
    }
    final String query = uri.hasQuery ? '?${uri.query}' : '';
    return '$_xgetPrefix${uri.path}$query';
  }
}
