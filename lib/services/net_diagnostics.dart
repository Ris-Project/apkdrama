import 'dart:async';
import 'dart:io';

import 'diagnostic_log.dart';
import 'runtime_config.dart';
import 'watch_sync_service.dart';
import 'webdav_client.dart';

import '../data/remote/openhongguo_service.dart';

/// Kategori operasi permintaan jaringan: saat masuk log diagnostik hanya boleh enum (tidak bisa menyimpan string asli),
/// Di sini diberikan set minimal yang perlu dibedakan saat troubleshooting.
enum NetOp {
  /// Aliran channel beranda.
  discover,

  /// Halaman hasil pencarian.
  search,

  /// Kata saran pencarian.
  suggest,

  /// Kata kunci populer dan "rekomendasi pencarian" di halaman pencarian.
  searchHome,

  /// Halaman landing channel (pilihan kategori).
  category,

  /// Hasil filter.
  filter,

  /// Panel filter.
  filterPanel,

  /// Detail episode.
  detail,

  /// Kalender baru.
  newReleases,

  /// Daftar episode.
  episodes,

  /// Mendapatkan alamat pemutaran.
  resolve,

  /// danmaku (komentar berjalan).
  danmaku,

  /// Sinkronisasi WebDAV.
  sync,
}

/// Kategori semantik error jaringan: nilainya adalah nama enum yang tersimpan ke disk, mengubah nama mengubah cara membaca log historis.
enum NetErrorKind {
  transport,
  anonymousLimited,
  deviceRejected,
  rateLimited,
  authRequired,
  challengeRequired,
  signerUnavailable,
  contentUnavailable,

  /// Server merespon normal tapi list kosong (mungkin terkait kebijakan akses / wilayah).
  empty,

  /// Gagal meminta WebDAV.
  webdav,

  /// Format dokumen sinkronisasi cloud tidak dapat diparse.
  format,
  unknown,
}

/// Memetakan `ApiException.code` (wire code SDK) menjadi enum log.
NetErrorKind netErrorKindFromApiCode(String code) {
  switch (code) {
    case 'TRANSPORT':
      return NetErrorKind.transport;
    case 'ANONYMOUS_LIMITED':
      return NetErrorKind.anonymousLimited;
    case 'DEVICE_REJECTED':
      return NetErrorKind.deviceRejected;
    case 'RATE_LIMITED':
      return NetErrorKind.rateLimited;
    case 'AUTHENTICATION_REQUIRED':
      return NetErrorKind.authRequired;
    case 'CHALLENGE_REQUIRED':
      return NetErrorKind.challengeRequired;
    case 'SIGNER_UNAVAILABLE':
      return NetErrorKind.signerUnavailable;
    case 'CONTENT_UNAVAILABLE':
      return NetErrorKind.contentUnavailable;
    default:
      return NetErrorKind.unknown;
  }
}

/// Mencatat satu kegagalan layer jaringan. Field sengaja seluruhnya enum / boolean / angka:
/// Log diagnostik tidak menerima teks error mentah, menghindari tautan atau info akun ikut ke laporan ekspor.
void recordNetError({required NetOp op, required Object error}) {
  final NetErrorKind kind;
  final bool retryable;
  int? status;
  switch (error) {
    case ApiException api:
      kind = netErrorKindFromApiCode(api.code);
      retryable = api.retryable;
    case WebDavException dav:
      kind = NetErrorKind.webdav;
      retryable = true;
      status = dav.statusCode;
    case WatchSyncFormatException _:
      kind = NetErrorKind.format;
      retryable = false;
    default:
      kind = NetErrorKind.unknown;
      retryable = false;
  }
  DiagnosticLog.instance.record('net_error', {
    'op': op,
    'kind': kind,
    'retryable': retryable,
    'status': ?status,
  });
}

/// Saat feed beranda fallback data demo dicatat satu entri, kind menjelaskan kategori sebab fallback.
void recordFeedFallback({required NetErrorKind kind}) {
  DiagnosticLog.instance.record('feed_fallback', {'kind': kind});
}

/// First screen daftar mengembalikan 0 entri: server hanya tidak menemukan konten, bukan gangguan jaringan.
/// Dicatat satu entri terpisah, memudahkan statistik "filter tanpa hasil" dan "permintaan filter gagal" terpisah.
void recordEmptyPage(NetOp op) {
  DiagnosticLog.instance.record('empty_page', {'op': op});
}

/// Host konten SDK (konsisten dengan protocol.Host pada fork openhongguo): probe masukan
/// tujuan. Saat mengubah host di dalam fork perlu mengubah sini bersamaan, kalau tidak probe salah mengukur objek.
const String sdkApiHost = 'api5-normal-sinfonlinea.fqnovel.com';

/// Probe DNS + path root HTTPS untuk satu host, mengembalikan satu baris kesimpulan.
///
/// Hanya mengembalikan kesimpulan dan nama tipe pengecualian, tidak mengembalikan detail alamat atau body respons: teks masukan bisa langsung ditempel ke
/// Issue publik. Root path kemungkinan besar 404 — mendapat status kode HTTP apa pun sudah membuktikan
/// Lapisan transport tersambung, yang diperhatikan probe adalah "bisa tersambung" bukan hasil bisnis.
Future<String> _defaultNetProbe(String host) async {
  final StringBuffer out = StringBuffer();
  try {
    final List<InternetAddress> addresses = await InternetAddress.lookup(
      host,
    ).timeout(const Duration(seconds: 5));
    out.write('dns=ok(${addresses.length})');
  } catch (error) {
    out.write('dns=fail(${error.runtimeType})');
  }
  final HttpClient client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 5);
  try {
    final HttpClientRequest request = await client
        .getUrl(Uri.parse('https://$host/'))
        .timeout(const Duration(seconds: 5));
    final HttpClientResponse response = await request.close().timeout(
      const Duration(seconds: 5),
    );
    await response.drain<void>();
    out.write(',https=${response.statusCode}');
  } catch (error) {
    out.write(',https=fail(${error.runtimeType})');
  } finally {
    client.close(force: true);
  }
  return '$host ${out.toString()}';
}

/// Merangkum kondisi jaringan untuk masukan: apakah variabel lingkungan proxy ada (hanya lapor ada/tidak, tidak melaporkan nilainya) +
/// Kesimpulan probing host SDK dan host layanan tanda tangan.
///
/// [prober] bisa di-inject probe palsu untuk test; produksi memakai [_defaultNetProbe].
Future<String> summarizeNetwork({
  Future<String> Function(String host)? prober,
}) async {
  final Future<String> Function(String) probe = prober ?? _defaultNetProbe;
  final Map<String, String> env = Platform.environment;
  final List<String> lines = <String>[
    'proxy_env: http_proxy=${env.containsKey('http_proxy')} '
        'https_proxy=${env.containsKey('https_proxy')} '
        'HTTP_PROXY=${env.containsKey('HTTP_PROXY')} '
        'HTTPS_PROXY=${env.containsKey('HTTPS_PROXY')}',
  ];
  final List<String> hosts = <String>[
    sdkApiHost,
    Uri.parse(RuntimeConfig.defaultSignerUrl).host,
  ];
  for (final String host in hosts) {
    try {
      lines.add(await probe(host));
    } catch (error) {
      lines.add('$host probe=fail(${error.runtimeType})');
    }
  }
  return lines.join('\n');
}
