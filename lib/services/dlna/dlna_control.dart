import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'lan_http.dart';


/// Kegagalan kontrol DLNA: error jaringan, non-2xx, SOAP Fault semuanya dinormalisasi ke sini.
class DlnaException implements Exception {
  const DlnaException(this.message, {this.statusCode = 0});

  final String message;
  final int statusCode;

  @override
  String toString() => 'DlnaException($statusCode): $message';
}

/// Beberapa aksi yang dibutuhkan sisi kontrol screen casting; implementasinya bisa SOAP, juga bisa objek palsu dalam test.
abstract class CastTransport {
  Future<void> setAvTransportUri({
    required String uri,
    required String title,
    String mime,
  });

  Future<void> play();

  Future<void> pause();

  Future<void> stop();

  Future<void> seek(Duration position);

  /// Mengembalikan status PLAYING / PAUSED_PLAYBACK / STOPPED / TRANSITIONING dll.
  Future<String> transportState();

  /// Mengembalikan posisi pemutaran saat ini di perangkat; mengembalikan null jika tidak dapat dibaca.
  Future<Duration?> position();

  void close();
}

/// Client SOAP untuk UPnP AVTransport.
///
/// Hanya mencakup aksi yang dibutuhkan screen casting: set alamat, putar, pause, stop, seek, query status.
class DlnaControl implements CastTransport {
  DlnaControl({
    required this.avTransportUrl,
    http.Client? client,
  }) : _client = client ?? lanHttpClient();

  static const String avTransportService =
      'urn:schemas-upnp-org:service:AVTransport:1';

  final Uri avTransportUrl;
  final http.Client _client;
  static const Duration _timeout = Duration(seconds: 6);

  /// Tetapkan alamat screen casting dan mulai buffering TV. Beberapa TV tidak akan memainkan otomatis setelah menerima URI,
  /// Masih perlu memanggil [play] lagi.
  @override
  Future<void> setAvTransportUri({
    required String uri,
    required String title,
    String mime = 'video/mp4',
  }) {
    return _invoke('SetAVTransportURI', <String, String>{
      'InstanceID': '0',
      'CurrentURI': uri,
      'CurrentURIMetaData': buildDidlMetadata(title: title, uri: uri, mime: mime),
    });
  }

  @override
  Future<void> play() =>
      _invoke('Play', <String, String>{'InstanceID': '0', 'Speed': '1'});

  @override
  Future<void> pause() => _invoke('Pause', <String, String>{'InstanceID': '0'});

  @override
  Future<void> stop() => _invoke('Stop', <String, String>{'InstanceID': '0'});

  @override
  Future<void> seek(Duration position) => _invoke('Seek', <String, String>{
        'InstanceID': '0',
        'Unit': 'REL_TIME',
        'Target': formatDlnaTime(position),
      });

  @override
  Future<String> transportState() async =>
      _tag(await _invoke('GetTransportInfo', <String, String>{'InstanceID': '0'}), 'CurrentTransportState');

  @override
  Future<Duration?> position() async =>
      parseDlnaTime(_tag(
        await _invoke('GetPositionInfo', <String, String>{'InstanceID': '0'}),
        'RelTime',
      ));

  @override
  void close() => _client.close();

  Future<String> _invoke(String action, Map<String, String> args) async {
    final String body = buildSoapEnvelope(avTransportService, action, args);
    final http.Response response;
    try {
      response = await _client
          .post(
            avTransportUrl,
            headers: <String, String>{
              'Content-Type': 'text/xml; charset="utf-8"',
              'SOAPACTION': '"$avTransportService#$action"',
            },
            body: utf8.encode(body),
          )
          .timeout(_timeout);
    } on TimeoutException {
      throw const DlnaException('TV tidak merespons (habis waktu)');
    } catch (error) {
      throw DlnaException('Tidak bisa menyambung ke TV: $error');
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw DlnaException(
        _faultMessage(_decode(response)) ?? 'TV menolak operasi($action)',
        statusCode: response.statusCode,
      );
    }
    return _decode(response);
  }

  String _decode(http.Response response) =>
      // Beberapa perangkat jarang mengembalikan data dalam format GBK; bahasa Mandarin hanya digunakan untuk pesan error, kegagalan decoding tidak fatal.
      utf8.decode(response.bodyBytes, allowMalformed: true);

  String? _faultMessage(String body) {
    final RegExpMatch? match = RegExp(
      '<(?:\\w+:)?errorDescription[^>]*>(.*?)</(?:\\w+:)?errorDescription>',
      caseSensitive: false,
      dotAll: true,
    ).firstMatch(body);
    return match?.group(1)?.trim();
  }
}

/// Menyusun body permintaan SOAP. Urutan parameter konsisten dengan urutan input.
String buildSoapEnvelope(String service, String action, Map<String, String> args) {
  final StringBuffer buffer = StringBuffer()
    ..write('<?xml version="1.0" encoding="utf-8"?>')
    ..write(
      '<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" '
      's:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/">'
      '<s:Body><u:$action xmlns:u="$service">',
    );
  args.forEach((String key, String value) {
    buffer.write('<$key>${xmlEscape(value)}</$key>');
  });
  buffer.write('</u:$action></s:Body></s:Envelope>');
  return buffer.toString();
}

/// Metadata DIDL-Lite: memberi tahu TV bahwa alamat ini adalah video.
String buildDidlMetadata({
  required String title,
  required String uri,
  String mime = 'video/mp4',
}) {
  return '<?xml version="1.0" encoding="utf-8"?>'
      '<DIDL-Lite xmlns="urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/" '
      'xmlns:dc="http://purl.org/dc/elements/1.1/" '
      'xmlns:upnp="urn:schemas-upnp-org:metadata-1-0/upnp/">'
      '<item id="0" parentID="-1" restricted="1">'
      '<dc:title>${xmlEscape(title)}</dc:title>'
      '<upnp:class>object.item.videoItem</upnp:class>'
      '<res protocolInfo="http-get:*:$mime:*">${xmlEscape(uri)}</res>'
      '</item></DIDL-Lite>';
}

String xmlEscape(String value) => value
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&apos;');

/// DLNA memakai `HH:MM:SS` (posisi jam tidak dibatasi 24 jam).
String formatDlnaTime(Duration value) {
  final int total = value.inSeconds.clamp(0, 359999);
  final int hours = total ~/ 3600;
  final int minutes = (total % 3600) ~/ 60;
  final int seconds = total % 60;
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(hours)}:${two(minutes)}:${two(seconds)}';
}

/// Mem-parse `HH:MM:SS` / `H:MM:SS` / `MM:SS`; input ilegal (termasuk `NOT_IMPLEMENTED`) mengembalikan null.
Duration? parseDlnaTime(String value) {
  final List<String> chunks = value.trim().split(':');
  if (chunks.length < 2 || chunks.length > 3) {
    return null;
  }
  int seconds = 0;
  for (final String chunk in chunks) {
    final int? part = int.tryParse(chunk);
    if (part == null || part < 0) {
      return null;
    }
    seconds = seconds * 60 + part;
  }
  return Duration(seconds: seconds);
}

String _tag(String xml, String tag) {
  final RegExpMatch? match = RegExp(
    '<(?:\\w+:)?$tag[^>]*>(.*?)</(?:\\w+:)?$tag>',
    caseSensitive: false,
    dotAll: true,
  ).firstMatch(xml);
  return match?.group(1)?.trim() ?? '';
}
