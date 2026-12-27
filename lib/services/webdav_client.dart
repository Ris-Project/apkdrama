import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'watch_sync_document.dart';

/// Konfigurasi koneksi WebDAV (WebDAV umum: Jianguoyun / Nextcloud / Synology dll).
class WebDavConfig {
  const WebDavConfig({
    required this.serverUrl,
    required this.username,
    required this.password,
    this.remoteDir = defaultRemoteDir,
  });

  /// Secara default terisi alamat WebDAV resmi Jianguoyun; penyedia lain bisa diubah sendiri.
  static const String defaultServerUrl = 'https://dav.jianguoyun.com/dav/';
  static const String defaultRemoteDir = 'ApexDrama';

  /// 1.2.x dan versi sebelumnya; direlokasi otomatis saat membaca konfigurasi lama ke
  /// [defaultRemoteDir], untuk menghindari pengguna lama menyinkronkan ke dua folder berbeda.
  static const String legacyDefaultRemoteDir = 'apexduanju';

  final String serverUrl;
  final String username;
  final String password;
  final String remoteDir;

  /// Akun untuk Basic auth: normalisasi karakter full-width dan hapus spasi awal/akhir.
  ///
  /// Dengan IM Tionghoa sangat mudah terketik karakter `＠` fullwidth (U+FF20), dan Jianguoyun menganggapnya US-ASCII
  /// Decode auth header and directly return 400 'Unable to decode byte array…'.
  String get authUsername => normalizeWebDavCredential(username).trim();

  String get authPassword => normalizeWebDavCredential(password);

  /// Setelah dinormalisasi masih ada karakter non-ASCII: sebagian besar layanan WebDAV tidak dapat menanganinya.
  bool get hasUnsupportedCredential {
    return !_isAscii(authUsername) || !_isAscii(authPassword);
  }

  bool get isConfigured =>
      serverUrl.trim().isNotEmpty &&
      authUsername.isNotEmpty &&
      authPassword.isNotEmpty;

  WebDavConfig copyWith({
    String? serverUrl,
    String? username,
    String? password,
    String? remoteDir,
  }) {
    return WebDavConfig(
      serverUrl: serverUrl ?? this.serverUrl,
      username: username ?? this.username,
      password: password ?? this.password,
      remoteDir: remoteDir ?? this.remoteDir,
    );
  }

  /// Server otomatis menambahkan trailing slash (`https://dav.jianguoyun.com/dav` → `.../dav/`).
  String get normalizedServerUrl {
    final String raw = serverUrl.trim();
    return raw.endsWith('/') ? raw : '$raw/';
  }

  /// URI direktori remote (tanpa garis miring di akhir).
  Uri get directoryUri => _buildUri();

  /// Sinkronkan file dengan URI lengkap.
  Uri get fileUri => _buildUri(fileName: SyncDocument.fileName);

  Uri _buildUri({String? fileName}) {
    final Uri base = Uri.parse(normalizedServerUrl);
    final List<String> segments = <String>[
      ...base.pathSegments.where((String segment) => segment.isNotEmpty),
      ...remoteDir
          .split('/')
          .map((String segment) => segment.trim())
          .where((String segment) => segment.isNotEmpty),
      ?fileName,
    ];
    return base.replace(path: '/${segments.join('/')}');
  }
}

/// ASCII fullwidth (U+FF01-U+FF5E) → halfwidth, spasi fullwidth / non-breaking space → spasi biasa,
/// dan menghapus zero-width character yang umum ada hasil copy-paste. Untuk input akun / sandi.
String normalizeWebDavCredential(String input) {
  final StringBuffer buffer = StringBuffer();
  for (final int rune in input.runes) {
    if (rune >= 0xFF01 && rune <= 0xFF5E) {
      buffer.writeCharCode(rune - 0xFEE0);
    } else if (rune == 0x3000 || rune == 0x00A0) {
      buffer.write(' ');
    } else if (rune == 0x200B ||
        rune == 0x200C ||
        rune == 0x200D ||
        rune == 0xFEFF) {
      // Karakter lebar nol: buang langsung.
    } else {
      buffer.writeCharCode(rune);
    }
  }
  return buffer.toString();
}

bool _isAscii(String value) {
  for (final int rune in value.runes) {
    if (rune > 0x7F) {
      return false;
    }
  }
  return true;
}

/// Permintaan WebDAV gagal (jaringan / autentikasi / error server), message langsung bisa ditampilkan ke pengguna.
class WebDavException implements Exception {
  const WebDavException(this.message, {this.statusCode});

  final String message;
  final int? statusCode;

  @override
  String toString() => 'WebDavException($statusCode): $message';
}

/// File cloud yang dibaca sekali GET. [content] null berarti file tidak ada;
/// [etag] hanya terisi bila server memberi ETag kuat (ETag lemah tidak bisa dipakai untuk If-Match).
typedef WebDavFile = ({String? content, String? etag});

/// Client WebDAV minimal: hanya GET / PUT / MKCOL / PROPFIND yang dibutuhkan fitur ini,
/// Tidak menarik dependensi tambahan. Memakai basic authentication (Jianguoyun menuntut "sandi aplikasi").
class WebDavClient {
  WebDavClient({
    required this.config,
    http.Client? client,
    this.timeout = const Duration(seconds: 20),
  }) : _client = client ?? http.Client();

  final WebDavConfig config;
  final Duration timeout;
  final http.Client _client;

  String get _authorizationHeader {
    final String token = base64Encode(
      utf8.encode('${config.authUsername}:${config.authPassword}'),
    );
    return 'Basic $token';
  }

  /// Unduh file sinkron; file tidak ada (sinkron pertama) kembali null.
  ///
  /// JiaCloud mengembalikan 409 untuk GET ketika 'direktori jarak jauh tidak ada' (bukan 404), sehingga
  /// 409 juga dianggap 'file belum disinkronkan ke cloud', alur upload berikutnya akan buat direktori dulu dengan MKCOL.
  Future<String?> download() async => (await downloadFile()).content;

  /// Unduh file sinkron, sekaligus membawa ETag, untuk proteksi konkurensi selama unggah berikutnya.
  Future<WebDavFile> downloadFile() async {
    final http.Response response = await _send('GET', config.fileUri);
    if (response.statusCode == 404 || response.statusCode == 409) {
      return (content: null, etag: null);
    }
    _ensureOk(response, action: 'Baca file sinkronisasi cloud');
    final String? etag = response.headers[HttpHeaders.etagHeader]?.trim();
    return (
      content: utf8.decode(response.bodyBytes),
      // ETag lemah (W/"…") tidak bisa digunakan untuk If-Match, lebih baik tidak pakai kondisi daripanya salah menilai konflik.
      etag:
          etag != null &&
              etag.length >= 2 &&
              etag.startsWith('"') &&
              etag.endsWith('"')
          ? etag
          : null,
    );
  }

  /// Unggah file sinkron (penimpaan tulis).
  ///
  /// [basedOn] adalah versi file cloud yang menjadi dasar penggabungan ini: jika file tidak ada saat itu maka digunakan
  /// `If-None-Match: *` menjamin 'hanya ditulis jika masih baru', jika ada gunakan perbandingan ETag yang kuat
  /// (`If-Match`). Saat server mengembalikan 412, klien harus GET kembali dan menggabungkan.
  /// Jangan berikan [basedOn] atau server tidak memberikan ETag kembali ke PUT biasa.
  ///
  /// Tidak melakukan MKCOL di muka: Jianguoyun (Nutstore) mengembalikan 400 untuk MKCOL pada "direktori yang sudah ada", jadi membuat direktori lebih dulu
  /// Ubah upload yang seharusnya berhasil menjadi gagal. Coba PUT langsung, hanya jika server mengeluhkan direktori tidak ada
  /// Membuat direktori dan mencoba sekali lagi hanya saat (404/409).
  Future<void> upload(String content, {WebDavFile? basedOn}) async {
    final List<int> body = utf8.encode(content);
    final Map<String, String> conditions = <String, String>{
      if (basedOn != null && basedOn.content == null)
        HttpHeaders.ifNoneMatchHeader: '*',
      if (basedOn?.etag case final String etag) HttpHeaders.ifMatchHeader: etag,
    };
    http.Response response = await _put(body, conditions);
    if (response.statusCode == 404 || response.statusCode == 409) {
      await ensureDirectory();
      response = await _put(body, conditions);
    }
    _ensureOk(response, action: 'Unggah file sinkronisasi');
  }

  Future<http.Response> _put(List<int> body, Map<String, String> conditions) {
    return _send(
      'PUT',
      config.fileUri,
      body: body,
      contentType: 'application/json; charset=utf-8',
      headers: conditions,
    );
  }

  /// Pastikan direktori remote ada: 201 berhasil dibuat, 200/400/405 dianggap sebagai 'direktori sudah ada'.
  Future<void> ensureDirectory() async {
    final http.Response response = await _send('MKCOL', config.directoryUri);
    if (response.statusCode == 201 ||
        response.statusCode == 200 ||
        response.statusCode == 400 ||
        response.statusCode == 405) {
      return;
    }
    if (response.statusCode == 409) {
      throw const WebDavException('Direktori induk remote tidak ada, periksa alamat server atau tingkat direktori');
    }
    _ensureOk(response, action: 'Buat direktori remote');
  }

  /// Uji koneksi: PROPFIND direktori. 407/404 berarti autentikasi telah lulus tetapi direktori perlu dibuat, dianggap berhasil.
  Future<void> testConnection() async {
    final http.Response response = await _send(
      'PROPFIND',
      config.directoryUri,
      headers: const <String, String>{'Depth': '0'},
    );
    if (response.statusCode == 404 || response.statusCode == 207) {
      return;
    }
    _ensureOk(
      response,
      allowStatusCodes: const <int>{200, 301, 302},
      action: 'Uji koneksi',
    );
  }

  Future<http.Response> _send(
    String method,
    Uri uri, {
    List<int>? body,
    String? contentType,
    Map<String, String>? headers,
  }) async {
    if (config.hasUnsupportedCredential) {
      throw const WebDavException('Akun atau sandi mengandung karakter tidak dikenal, gunakan input Inggris / half-width(@ full-width dikonversi otomatis)');
    }
    final http.Request request = http.Request(method, uri);
    request.headers['Authorization'] = _authorizationHeader;
    request.headers['User-Agent'] = 'ApexDrama-WebDAV/1.0';
    if (headers != null) {
      request.headers.addAll(headers);
    }
    if (contentType != null) {
      request.headers['Content-Type'] = contentType;
    }
    if (body != null) {
      request.bodyBytes = body;
    }
    try {
      final http.Response response = await _client
          .send(request)
          .then(http.Response.fromStream)
          .timeout(timeout);
      return response;
    } on TimeoutException {
      throw const WebDavException('Koneksi habis waktu, periksa jaringan atau alamat server');
    } on SocketException catch (error) {
      throw WebDavException('Tidak bisa menyambung ke server: ${error.message}');
    } on HandshakeException {
      throw const WebDavException('Verifikasi sertifikat HTTPS gagal, pastikan alamat server benar');
    } on http.ClientException catch (error) {
      throw WebDavException('Permintaan jaringan gagal: ${error.message}');
    }
  }

  /// Saat error server sertakan sekeping body respons agar mudah dilacak (Jianguoyun mengembalikan penjelasan berbentuk teks).
  String _bodySnippet(http.Response response) {
    try {
      final String text = utf8
          .decode(response.bodyBytes, allowMalformed: true)
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      if (text.isEmpty) {
        return '';
      }
      final String clipped = text.length > 320 ? text.substring(0, 320) : text;
      return ': $clipped';
    } catch (_) {
      return '';
    }
  }

  void _ensureOk(
    http.Response response, {
    Set<int> allowStatusCodes = const <int>{200, 201, 204},
    String action = 'Permintaan WebDAV',
  }) {
    final int code = response.statusCode;
    if (allowStatusCodes.contains(code)) {
      return;
    }
    if (kDebugMode) {
      debugPrint(
        'WebDAV $action → HTTP $code ${response.request?.url} ${response.body}',
      );
    }
    switch (code) {
      case 401:
        throw const WebDavException(
          'Akun atau sandi salah. Untuk Jianguoyun gunakan"sandi aplikasi", bukan sandi login web',
          statusCode: 401,
        );
      case 403:
        throw const WebDavException('Server menolak akses, periksa izin akun atau direktori remote', statusCode: 403);
      case 507:
        throw const WebDavException('Ruang cloud tidak cukup, file sinkronisasi tidak bisa diunggah', statusCode: 507);
      default:
        throw WebDavException(
          '$action gagal(HTTP $code)'
          '${response.request?.url.path ?? ''}${_bodySnippet(response)}',
          statusCode: code,
        );
    }
  }
}
