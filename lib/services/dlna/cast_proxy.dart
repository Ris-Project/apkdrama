import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'cast_media.dart';
import 'cast_token.dart';
import 'cenc/cenc_layout.dart';
import 'cenc/cenc_media.dart';
import 'lan_host.dart';
import 'mp4_range.dart';

part 'cast_proxy_cenc.dart';
part 'cast_proxy_upstream.dart';

/// Tarik dari sumber gagal: alamat kedaluwarsa (403), jaringan tidak terjangkau dll. Disertai sebab yang bisa ditampilkan.
class CastUpstreamException implements Exception {
  const CastUpstreamException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Layanan forward screen casting di mesin ini: TV menarik stream dari `http://<IP LAN>:<port>/cast/<token>`.
///
/// Kenapa harus ada:
/// - CDN video hanya menerima UA client resmi, UA TV sendiri ditolak, mesin ini menarik ulang dari sumber sebagai perantara;
/// - Drama terenkripsi tidak bisa didekode di TV, mesin ini menarik dari sumber menurut Range lalu meneruskan sambil mendekripsi (lihat cenc/).
///
/// Hanya meloloskan path token acak; setiap [start] mengganti token, berhenti langsung menutup port.
class CastProxyServer {
  CastProxyServer({this.addressResolver, HttpClient? client})
      : _clientFactory = client == null ? null : (() => client);

  /// Hanya untuk pengujian suntikan; digunakan untuk menyuntikkan alamat LAN (secara default deteksi alamat keluar host ke perangkat target).
  final Future<String?> Function()? addressResolver;
  final HttpClient Function()? _clientFactory;

  HttpServer? _server;
  HttpClient? _client;
  CastMedia? _media;
  String? _token;
  String _userAgent = '';
  CencLayout? _layout;

  /// Alasan gagal fallback terakhir; direset setelah berhasil sekali. Kontrol menampilkan ini ke pengguna.
  String? lastError;

  /// Urutan pemulaiian: [start] ada beberapa await di tengah, [stop] bisa muncul di tengah. Setiap langkah kembali
  /// Periksa semua nomor urut, jika tidak cocok matikan listener baru dibuka untuk tidak meninggalkan port yang tidak terkelola.
  int _session = 0;

  bool get isRunning => _server != null;

  /// Teruskan pemulaiian dan kembalikan alamat lokal yang bisa diserahkan ke TV.
  ///
  /// [towardHost] adalah alamat TV, digunakan untuk menentukan IP ekstrasi mesin ini di LAN.
  /// Enkripsi aliran di sini mengambil kembali `moov` dan memverifikasi, jika struktur tidak dikenali langsung lempar [StateError],
  /// Jangan biarkan TV mengunduh alamat yang pasti gagal.
  ///
  /// Sumber daya (HTTP client, listener) sementara disimpan di variabel lokal, setiap langkah await dicek ulang
  /// Urutan pemulaiian: semua siap baru diserahkan ke field; ada [stop] yang masuk di tengah (atau pemulaiian baru),
  /// Ini hanya menutup apa yang dibukanya sendiri, tidak akan mempengaruhi sesi lain.
  Future<String> start({
    required CastMedia media,
    required String userAgent,
    String? towardHost,
  }) async {
    await stop();
    final int session = _session;
    final HttpClient client = (_clientFactory ?? HttpClient.new)()
      ..connectionTimeout = const Duration(seconds: 8)
      ..idleTimeout = const Duration(seconds: 2)
      ..autoUncompress = false;
    HttpServer? server;
    try {
      final String? host =
          await (addressResolver?.call() ?? resolveLanHost(towardHost));
      _ensureSession(session);
      if (host == null) {
        throw StateError('Belum terhubung ke LAN, hubungkan dulu ke Wi-Fi yang sama dengan TV');
      }
      final List<Uri> candidates = _candidates(media);
      final CencLayout? layout = media.encrypted
          ? await loadCencLayout(
              fetch: (int start, int end) => _rangeFetch(
                client, userAgent, candidates, start, end),
              key: decodeContentKey(media.contentKeyHex),
            )
          : null;
      _ensureSession(session);
      server = await HttpServer.bind(InternetAddress.anyIPv4, 0);
      _ensureSession(session);
      final String token = castToken();
      _userAgent = userAgent;
      _media = media;
      _token = token;
      _layout = layout;
      _client = client;
      _server = server;
      lastError = null;
      server.listen((HttpRequest request) {
        unawaited(_handle(request).catchError((Object error) {
          lastError = 'Penerusan terputus: $error';
        }));
      });
      return 'http://$host:${server.port}/cast/$token.${media.extension}';
    } catch (_) {
      client.close(force: true);
      await server?.close(force: true);
      rethrow;
    }
  }

  void _ensureSession(int session) {
    if (session != _session) {
      throw StateError('Cast dibatalkan');
    }
  }

  Future<void> stop() async {
    ++_session;
    _token = null;
    _media = null;
    _layout = null;
    final HttpServer? server = _server;
    final HttpClient? client = _client;
    _server = null;
    _client = null;
    client?.close(force: true);
    if (server != null) {
      try {
        await server.close(force: true);
      } catch (_) {
        // Sudah ditutup / port sudah dilepaskan, tidak perlu ditangani.
      }
    }
  }

  /// Mengambil dari sumber berdasar Range dan membaca seluruh segmen: untuk layout loading. Klien, UA, dan alamat kandidat semuanya dari
  /// Dikirim oleh pemanggil, tidak membaca field sesi—field yang dipelajari saat loading mungkin sudah diubah oleh sesi lain.
  Future<RangeChunk> _rangeFetch(
    HttpClient client,
    String userAgent,
    List<Uri> candidates,
    int start,
    int end,
  ) async {
    final HttpClientResponse response = await _openUpstream(
      client,
      userAgent,
      candidates,
      'bytes=$start-$end',
      requirePartial: true,
    );
    final BytesBuilder buffer = BytesBuilder(copy: true);
    await for (final List<int> chunk in response) {
      buffer.add(chunk);
    }
    return RangeChunk(buffer.takeBytes(), _totalOf(response) ?? end + 1);
  }

  Future<void> _handle(HttpRequest request) async {
    final CastMedia? media = _media;
    final String? token = _token;
    final String method = request.method;
    if (media == null ||
        token == null ||
        _client == null ||
        !isCastPath(request.uri.path, token) ||
        (method != 'GET' && method != 'HEAD')) {
      await _reply(request.response, HttpStatus.notFound);
      return;
    }
    final CencLayout? layout = _layout;
    lastError = null;
    try {
      if (layout != null) {
        await _serveDecrypted(request, media, layout);
      } else {
        await _relay(request, media);
      }
    } on CastUpstreamException catch (error) {
      lastError = error.message;
      await _recover(request.response);
    } catch (error) {
      lastError = 'Penerusan terputus: $error';
      await _recover(request.response);
    }
  }

  /// Aliran teks biasa: teruskan byte apa adanya, hanya injeksi UA resmi dan lewatkan Range.
  Future<void> _relay(HttpRequest request, CastMedia media) async {
    final HttpClientResponse response = await _openUpstream(
      _client!,
      _userAgent,
      _candidates(media),
      request.headers.value(HttpHeaders.rangeHeader),
    );
    final HttpResponse out = request.response;
    out.statusCode = response.statusCode;
    for (final String name in _forwardHeaders) {
      final String? value = response.headers.value(name);
      if (value != null) {
        out.headers.set(name, value);
      }
    }
    if (request.method == 'HEAD') {
      await response.listen((_) {}).cancel();
      await out.close();
      return;
    }
    // TV terputus di tengah jalan: matikan upstream, tidak mempengaruhi permintaan berikutnya.
    final StreamSubscription<List<int>> subscription = response.listen(
      (List<int> chunk) {
        try {
          out.add(chunk);
        } catch (_) {
          // Perangkat terputus di tengah jalan: respons sudah ditutup, matikan upstream (lihat out.done di bawah).
        }
      },
      onError: (Object error) {
        lastError = 'Penerusan terputus: $error';
        unawaited(out.close().catchError((Object _) {}));
      },
      onDone: () => unawaited(out.close().catchError((Object _) {})),
    );
    unawaited(out.done.whenComplete(subscription.cancel).catchError((Object _) {}));
  }

  /// Saat gagal mengambil dari sumber asli, coba kembalikan 502; jika respons sudah mulai ditulis, maka berhenti.
  static Future<void> _recover(HttpResponse response) async {
    try {
      await _reply(response, HttpStatus.badGateway);
    } catch (_) {
      // Respon sudah mulai ditulis, tidak bisa mengubah status kode lagi.
    }
  }

  static Future<void> _reply(HttpResponse response, int status) async {
    response.statusCode = status;
    await response.close();
  }

  static const List<String> _forwardHeaders = <String>[
    HttpHeaders.contentTypeHeader,
    HttpHeaders.contentLengthHeader,
    HttpHeaders.contentRangeHeader,
    HttpHeaders.acceptRangesHeader,
    HttpHeaders.lastModifiedHeader,
    HttpHeaders.etagHeader,
    HttpHeaders.contentEncodingHeader,
  ];

  static List<Uri> _candidates(CastMedia media) => <Uri>[
        media.upstream,
        if (media.backupUpstream != null) media.backupUpstream!,
      ];
}
