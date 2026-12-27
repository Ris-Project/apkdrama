import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:apexduanju/services/webdav_client.dart';

const String _password =
    'test'
    '-only'
    '-fixture';

const WebDavConfig _config = WebDavConfig(
  serverUrl: 'https://dav.jianguoyun.com/dav',
  username: 'user@example.com',
  password: _password,
);

WebDavClient _client(
  Future<http.Response> Function(http.Request request) handler,
) {
  return WebDavClient(config: _config, client: MockClient(handler));
}

void main() {
  test('download → 404 kembali null (file tidak ada)', () async {
    final WebDavClient client = _client(
      (http.Request _) async => http.Response('', 404),
    );
    expect(await client.download(), isNull);
  });

  test('download → 409 juga dianggap file tidak ada (direktori Jianguoyun hilang)', () async {
    final WebDavClient client = _client(
      (http.Request _) async => http.Response('', 409),
    );
    expect(await client.download(), isNull);
  });

  test('download → 401 dipetakan menjadi petunjuk sandi aplikasi salah', () async {
    final WebDavClient client = _client(
      (http.Request _) async => http.Response('', 401),
    );
    await expectLater(
      client.download(),
      throwsA(
        isA<WebDavException>()
            .having((WebDavException e) => e.statusCode, 'statusCode', 401)
            .having(
              (WebDavException e) => e.message,
              'message',
              contains('sandi aplikasi'),
            ),
      ),
    );
  });

  test('ensureDirectory menerima 405 (direktori sudah ada)', () async {
    final WebDavClient client = _client(
      (http.Request _) async => http.Response('', 405),
    );
    await expectLater(client.ensureDirectory(), completes);
  });

  test('upload memakai PUT menulis ke <server>/<direktori remote>/watch-sync.json', () async {
    late http.Request sent;
    final WebDavClient client = WebDavClient(
      config: _config.copyWith(remoteDir: 'ApexDrama'),
      client: MockClient((http.Request request) async {
        sent = request;
        return http.Response('', 201);
      }),
    );
    await client.upload('{"ok":true}');

    expect(sent.method, 'PUT');
    expect(sent.url.pathSegments, <String>[
      'dav',
      'ApexDrama',
      'watch-sync.json',
    ]);
    expect(sent.headers['Authorization'], startsWith('Basic '));
    expect(sent.headers['Content-Type'], contains('application/json'));
  });

  test('Direktori sudah ada: upload langsung PUT, tidak memanggil MKCOL lagi', () async {
    final List<String> calls = <String>[];
    final WebDavClient client = _client((http.Request request) async {
      calls.add(request.method);
      return http.Response('', 201);
    });
    await client.upload('{}');
    expect(calls, <String>['PUT']);
  });

  test('PUT kena 409 (direktori hilang) membuat direktori dan retry sekali', () async {
    final List<String> calls = <String>[];
    bool putRetried = false;
    final WebDavClient client = _client((http.Request request) async {
      calls.add(request.method);
      if (request.method == 'PUT' && !putRetried) {
        putRetried = true;
        return http.Response('', 409);
      }
      return http.Response('', request.method == 'MKCOL' ? 201 : 201);
    });
    await client.upload('{}');
    expect(calls, <String>['PUT', 'MKCOL', 'PUT']);
  });

  test('400 pada PUT membawa penjelasan aksi, memudahkan pelacakan', () async {
    final WebDavClient client = _client(
      (http.Request _) async => http.Response('', 400),
    );
    await expectLater(
      client.upload('{}'),
      throwsA(
        isA<WebDavException>()
            .having((WebDavException e) => e.statusCode, 'statusCode', 400)
            .having(
              (WebDavException e) => e.message,
              'message',
              contains('Unggah file sinkronisasi gagal'),
            ),
      ),
    );
  });

  test('downloadFile membawa balik ETag kuat, untuk proteksi paralel saat upload', () async {
    final WebDavClient client = _client(
      (http.Request _) async => http.Response(
        '{}',
        200,
        headers: <String, String>{'etag': '"abc123"'},
      ),
    );
    final WebDavFile file = await client.downloadFile();
    expect(file.content, '{}');
    expect(file.etag, '"abc123"');
  });

  test('downloadFile membuang ETag lemah (tidak bisa dipakai If-Match)', () async {
    final WebDavClient client = _client(
      (http.Request _) async => http.Response(
        '{}',
        200,
        headers: <String, String>{'etag': 'W/"abc123"'},
      ),
    );
    expect((await client.downloadFile()).etag, isNull);
  });

  test('Upload file yang sudah ada membawa If-Match membandingkan ETag', () async {
    late http.Request sent;
    final WebDavClient client = _client((http.Request request) async {
      sent = request;
      return http.Response('', 204);
    });
    await client.upload(
      '{}',
      basedOn: (content: '{"old":true}', etag: '"abc123"'),
    );
    expect(sent.headers['if-match'], '"abc123"');
    expect(sent.headers.containsKey('if-none-match'), isFalse);
  });

  test('Pembuatan pertama memakai If-None-Match: * mencegah menimpa file yang baru ditulis perangkat lain', () async {
    late http.Request sent;
    final WebDavClient client = _client((http.Request request) async {
      sent = request;
      return http.Response('', 201);
    });
    await client.upload('{}', basedOn: (content: null, etag: null));
    expect(sent.headers['if-none-match'], '*');
    expect(sent.headers.containsKey('if-match'), isFalse);
  });

  test('Tanpa basedOn tetap mempertahankan PUT tanpa syarat semula', () async {
    late http.Request sent;
    final WebDavClient client = _client((http.Request request) async {
      sent = request;
      return http.Response('', 201);
    });
    await client.upload('{}');
    expect(sent.headers.containsKey('if-match'), isFalse);
    expect(sent.headers.containsKey('if-none-match'), isFalse);
  });

  test('Konflik 412 dilempar apa adanya, lapisan sinkronisasi yang memutuskan retry', () async {
    final WebDavClient client = _client(
      (http.Request _) async => http.Response('', 412),
    );
    await expectLater(
      client.upload('{}', basedOn: (content: '{}', etag: '"abc123"')),
      throwsA(
        isA<WebDavException>().having(
          (WebDavException e) => e.statusCode,
          'statusCode',
          412,
        ),
      ),
    );
  });

  test('Header basic auth di-encode menurut username:password', () async {
    late http.Request sent;
    final WebDavClient client = _client((http.Request request) async {
      sent = request;
      return http.Response('{}', 200);
    });
    await client.download();
    final String expected =
        'Basic ${base64Encode(utf8.encode('user@example.com:$_password'))}';
    expect(sent.headers['Authorization'], expected);
  });

  test('＠ fullwidth dan spasi fullwidth otomatis jadi halfwidth di header autentikasi', () async {
    late http.Request sent;
    final WebDavClient client = WebDavClient(
      config: const WebDavConfig(
        serverUrl: 'https://dav.jianguoyun.com/dav',
        username: 'user＠example.com',
        password: 'pass　word',
      ),
      client: MockClient((http.Request request) async {
        sent = request;
        return http.Response('{}', 200);
      }),
    );
    await client.download();
    final String token = sent.headers['Authorization']!.split(' ').last;
    expect(utf8.decode(base64Decode(token)), 'user@example.com:pass word');
  });

  test('Setelah normalisasi masih ada kredensial non-ASCII langsung melaporkan error yang terbaca', () async {
    final WebDavClient client = WebDavClient(
      config: const WebDavConfig(
        serverUrl: 'https://dav.jianguoyun.com/dav',
        username: '用户@example.com',
        password: _password,
      ),
      client: MockClient((http.Request _) async {
        fail('不应发出请求');
      }),
    );
    await expectLater(
      client.download(),
      throwsA(
        isA<WebDavException>().having(
          (WebDavException e) => e.message,
          'message',
          contains('tidak dikenal'),
        ),
      ),
    );
  });
}
