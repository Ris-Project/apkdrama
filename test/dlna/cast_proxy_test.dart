import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:apexduanju/models/playback.dart';
import 'package:apexduanju/services/dlna/cast_media.dart';
import 'package:apexduanju/services/dlna/cast_proxy.dart';
import 'package:apexduanju/services/dlna/mp4_range.dart';
import 'package:flutter_test/flutter_test.dart';

import 'cenc_test_support.dart';

void main() {
  group('CastProxyServer (stream terenkripsi)', () {
    const List<int> key = <int>[
      0x30, 0x31, 0x32, 0x33, 0x34, 0x35, 0x36, 0x37, //
      0x38, 0x39, 0x61, 0x62, 0x63, 0x64, 0x65, 0x66,
    ];
    const String keyHex = '30313233343536373839616263646566';

    late HttpServer upstream;
    late CastProxyServer proxy;
    late Uint8List encryptedFile;
    late Uint8List expectedPlain;
    late int mediaOffset;
    String? seenAgent;

    setUp(() async {
      seenAgent = null;
      final int offset = cencTestFile(key, null).media;
      final (:Uint8List file, :Uint8List plain, :int media) = cencTestFile(
        key,
        null,
        chunkOffsets: <int>[offset, offset + 73 + 8],
      );
      encryptedFile = file;
      expectedPlain = plain;
      mediaOffset = media;
      upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      upstream.listen((HttpRequest request) async {
        seenAgent = request.headers.value(HttpHeaders.userAgentHeader);
        final HttpResponse out = request.response;
        out.headers
          ..set(HttpHeaders.contentTypeHeader, 'video/mp4')
          ..set(HttpHeaders.acceptRangesHeader, 'bytes');
        final String? range = request.headers.value(HttpHeaders.rangeHeader);
        if (range != null && range.startsWith('bytes=')) {
          final List<String> parts = range.substring(6).split('-');
          final int start = int.parse(parts[0]);
          final int end =
              int.parse(parts[1]).clamp(start, encryptedFile.length - 1);
          out.statusCode = HttpStatus.partialContent;
          out.headers
            ..set(HttpHeaders.contentLengthHeader, end - start + 1)
            ..set(
              HttpHeaders.contentRangeHeader,
              'bytes $start-$end/${encryptedFile.length}',
            );
          out.add(encryptedFile.sublist(start, end + 1));
        } else {
          out.headers.set(HttpHeaders.contentLengthHeader, encryptedFile.length);
          out.add(encryptedFile);
        }
        await out.close();
      });
      proxy = CastProxyServer(addressResolver: () async => '127.0.0.1');
    });

    tearDown(() async {
      await proxy.stop();
      await upstream.close(force: true);
    });

    Future<({int status, Uint8List bytes, HttpHeaders headers})> request(
      String url, {
      String method = 'GET',
      String? range,
    }) async {
      final HttpClient client = HttpClient();
      try {
        final HttpClientRequest req = await client.openUrl(method, Uri.parse(url));
        if (range != null) {
          req.headers.set(HttpHeaders.rangeHeader, range);
        }
        final HttpClientResponse res = await req.close();
        final BytesBuilder body = BytesBuilder(copy: false);
        await for (final List<int> chunk in res) {
          body.add(chunk);
        }
        return (status: res.statusCode, bytes: body.takeBytes(), headers: res.headers);
      } finally {
        client.close(force: true);
      }
    }

    test('Paket utuh maupun penarikan Range sembarang sama-sama mendapat plaintext dengan header tanpa penanda enkripsi', () async {
      final String url = await proxy.start(
        media: CastMedia(
          upstream: Uri.parse('http://127.0.0.1:${upstream.port}/video.mp4'),
          contentKeyHex: keyHex,
        ),
        userAgent: 'TestAgent/1.0',
      );
      final whole = await request(url);
      expect(whole.status, HttpStatus.ok);
      expect(whole.bytes.length, encryptedFile.length);
      expect(whole.bytes.sublist(mediaOffset), orderedEquals(expectedPlain));
      final String head = utf8.decode(whole.bytes.sublist(0, mediaOffset), allowMalformed: true);
      expect(head, contains('avc1'));
      expect(head, isNot(contains('encv')));
      expect(seenAgent, 'TestAgent/1.0');

      final partial = await request(url, range: 'bytes=10-80');
      expect(partial.status, HttpStatus.partialContent);
      expect(
        partial.headers.value(HttpHeaders.contentRangeHeader),
        'bytes 10-80/${encryptedFile.length}',
      );
      expect(partial.bytes, orderedEquals(whole.bytes.sublist(10, 81)));

      final headRes = await request(url, method: 'HEAD');
      expect(headRes.status, HttpStatus.ok);
      expect(headRes.headers.contentLength, encryptedFile.length);

      final invalidRange = await request(url, range: 'bytes=999999-');
      expect(invalidRange.status, HttpStatus.requestedRangeNotSatisfiable);
    });

    test('Token tidak cocok mengembalikan 404', () async {
      final String url = await proxy.start(
        media: CastMedia(
          upstream: Uri.parse('http://127.0.0.1:${upstream.port}/video.mp4'),
          contentKeyHex: keyHex,
        ),
        userAgent: 'TestAgent/1.0',
      );
      final Uri bad = Uri.parse(url).replace(path: '/cast/wrong.mp4');
      final res = await request(bad.toString());
      expect(res.status, HttpStatus.notFound);
    });
  });

  group('CastProxyServer (stream plaintext)', () {
    late HttpServer upstream;
    late CastProxyServer proxy;
    const String body = '0123456789abcdef';
    String? seenRange;
    String? seenAgent;

    setUp(() async {
      upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      upstream.listen((HttpRequest request) async {
        final HttpResponse out = request.response;
        out.headers.set(HttpHeaders.contentTypeHeader, 'video/mp4');
        final String? range = request.headers.value(HttpHeaders.rangeHeader);
        seenRange = range;
        seenAgent = request.headers.value(HttpHeaders.userAgentHeader);
        if (range == 'bytes=2-4') {
          out.statusCode = HttpStatus.partialContent;
          out.headers.set(HttpHeaders.contentRangeHeader, 'bytes 2-4/16');
          out.write(body.substring(2, 5));
        } else {
          out.write(body);
        }
        await out.close();
      });
      proxy = CastProxyServer(addressResolver: () async => '127.0.0.1');
    });

    tearDown(() async {
      await proxy.stop();
      await upstream.close(force: true);
    });

    Future<HttpClientResponse> get(String url, {String? range}) async {
      final HttpClient client = HttpClient();
      final HttpClientRequest req = await client.getUrl(Uri.parse(url));
      if (range != null) {
        req.headers.set(HttpHeaders.rangeHeader, range);
      }
      final HttpClientResponse res = await req.close();
      res.drain<void>().ignore();
      return res;
    }

    test('Meneruskan byte dan Range apa adanya, dan meng-inject UA', () async {
      final String url = await proxy.start(
        media: CastMedia(upstream: Uri.parse('http://127.0.0.1:${upstream.port}/v.mp4')),
        userAgent: 'RelayAgent/1.0',
      );
      final HttpClientResponse res = await get(url, range: 'bytes=2-4');
      expect(res.statusCode, HttpStatus.partialContent);
      expect(res.headers.value(HttpHeaders.contentRangeHeader), 'bytes 2-4/16');
      expect(seenRange, 'bytes=2-4');
      expect(seenAgent, 'RelayAgent/1.0');
    });

    test('Alamat utama tak terjangkau fallback ke alamat cadangan', () async {
      // Cari dulu port yang pasti tidak dipantau sebagai 'alamat utama yang tidak berlaku'.
      final ServerSocket probe = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final int deadPort = probe.port;
      await probe.close();
      final String url = await proxy.start(
        media: CastMedia(
          upstream: Uri.parse('http://127.0.0.1:$deadPort/v.mp4'),
          backupUpstream: Uri.parse('http://127.0.0.1:${upstream.port}/v.mp4'),
        ),
        userAgent: 'RelayAgent/1.0',
      );
      final HttpClientResponse res = await get(url);
      expect(res.statusCode, HttpStatus.ok);
      expect(proxy.lastError, isNull);
    });
  });

  group('Parse header permintaan Range', () {
    test('Penulisan umum dan penulisan ilegal', () {
      expect(parseRangeHeader(null, 100), (start: 0, end: 99, valid: true));
      expect(parseRangeHeader('', 100), (start: 0, end: 99, valid: true));
      expect(parseRangeHeader('bytes=0-', 100), (start: 0, end: 99, valid: true));
      expect(parseRangeHeader('bytes=10-19', 100), (start: 10, end: 19, valid: true));
      expect(parseRangeHeader('bytes=90-500', 100), (start: 90, end: 99, valid: true));
      expect(parseRangeHeader('bytes=-10', 100), (start: 90, end: 99, valid: true));
      expect(parseRangeHeader('bytes=-500', 100), (start: 0, end: 99, valid: true));
      expect(parseRangeHeader('bytes=100-', 100).valid, isFalse);
      expect(parseRangeHeader('bytes=5-1', 100).valid, isFalse);
      expect(parseRangeHeader('bytes=0-1,5-9', 100).valid, isFalse);
      expect(parseRangeHeader('items=0-1', 100).valid, isFalse);
    });
  });

  group('Strategi pemilihan stream', () {
    test('Mengecualikan bytevc2 dan DASH tersegmentasi, plaintext diprioritaskan di atas terenkripsi, kualitas sama H.264 prioritas', () {
      const PlaybackBundle bundle = PlaybackBundle(
        episodeId: '1',
        contentKeyHex: '00112233445566778899aabbccddeeff',
        streams: <StreamInfo>[
          StreamInfo(definition: '1080p', url: 'https://a/1', backupUrl: '', codec: 'bytevc2', height: 1080, protected: true, encryption: 'cenc-aes-ctr'),
          StreamInfo(definition: '1080p', url: 'https://a/2', backupUrl: '', codec: 'h264', height: 1080, dash: true, protected: true, encryption: 'cenc-aes-ctr'),
          StreamInfo(definition: '1080p', url: 'https://a/3', backupUrl: '', codec: 'bytevc1', height: 1080, protected: true, encryption: 'cenc-aes-ctr'),
          StreamInfo(definition: '720p', url: 'https://a/4', backupUrl: '', codec: 'h264', height: 720, protected: true, encryption: 'cenc-aes-ctr'),
        ],
      );
      expect(pickCastStream(bundle)?.url, 'https://a/4');
      expect(pickCastStream(bundle, preferred: '1080p')?.url, 'https://a/3');
    });

    test('HLS (plaintext maupun terenkripsi) sama-sama tidak di-cast: proxy tidak meneruskan segmen, dipaksa cast pasti gagal', () {
      const PlaybackBundle bundle = PlaybackBundle(
        episodeId: '1',
        contentKeyHex: '00112233445566778899aabbccddeeff',
        streams: <StreamInfo>[
          StreamInfo(definition: '1080p', url: 'https://a/hls', backupUrl: '', codec: 'h264', height: 1080, hls: true),
          StreamInfo(definition: '720p', url: 'https://a/enc-hls', backupUrl: '', codec: 'h264', height: 720, hls: true, protected: true, encryption: 'cenc-aes-ctr'),
        ],
      );
      expect(pickCastStream(bundle), isNull);
      expect(castMediaFor(bundle), isNull);
    });
  });
}
