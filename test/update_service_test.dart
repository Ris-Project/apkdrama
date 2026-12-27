import 'dart:convert';
import 'dart:io';

import 'package:apexduanju/app_state/update_channel_prefs.dart';
import 'package:apexduanju/services/update_manifest.dart';
import 'package:apexduanju/services/update_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Alamat aset Release di bawah satu tag repo ini (betul-betul bentuk yang dikembalikan API nyata).
String gh(String tag, String name) =>
    'https://github.com/Ris-Project/apkdrama/releases/download/$tag/$name';

const String releasePage =
    'https://github.com/Ris-Project/apkdrama/releases/latest';

const String apkDigest =
    'sha256:89af5211e781c5bd478f4d44bd809ba214b07ee89e69947bc8cde7ad1de297ce';

void main() {
  late HttpServer server;
  late String base;

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    base = 'http://127.0.0.1:${server.port}';
  });

  tearDown(() async {
    await server.close(force: true);
  });

  // Linux awalnya menonaktifkan pembaruan dalam aplikasi; sekarang sama dengan dua platform desktop lainnya untuk memeriksa pembaruan.
  // Hanya ganti ekstensi aset menjadi tar.gz. Sambil itu, perhatikan "jangan singkat" dan "pilih aset yang tepat".
  test('Linux meminta Release dan memilih linux-x64 tar.gz', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    try {
      int requests = 0;
      server.listen((HttpRequest request) {
        requests++;
        final String body = jsonEncode(<String, dynamic>{
          'tag_name': 'v1.5.1',
          'body': 'linux',
          'assets': <Map<String, String>>[
            <String, String>{
              'name': 'ApexDrama-v1.5.1-arm64-v8a.apk',
              'browser_download_url': gh(
                'v1.5.1',
                'ApexDrama-v1.5.1-arm64-v8a.apk',
              ),
              'digest': apkDigest,
            },
            <String, String>{
              'name': 'ApexDrama-1.5.1-windows-x64-setup.exe',
              'browser_download_url': gh(
                'v1.5.1',
                'ApexDrama-1.5.1-windows-x64-setup.exe',
              ),
            },
            // Paket sumber juga tar.gz, pencocokan longgar akan memilih yang salah: harus mengenali linux-x64.
            <String, String>{
              'name': 'ApexDrama-1.5.1-source.tar.gz',
              'browser_download_url': gh(
                'v1.5.1',
                'ApexDrama-1.5.1-source.tar.gz',
              ),
            },
            <String, String>{
              'name': 'ApexDrama-1.5.1-linux-x64.tar.gz',
              'browser_download_url': gh(
                'v1.5.1',
                'ApexDrama-1.5.1-linux-x64.tar.gz',
              ),
              'digest': 'sha256:${apkDigest.substring(7).toUpperCase()}',
            },
          ],
        });
        request.response
          ..statusCode = HttpStatus.ok
          ..write(body);
        request.response.close();
      });
      final UpdateInfo? info = await UpdateService.check(
        '1.5.0',
        useCache: false,
        apiUrl: '$base/latest',
        manifestUrls: <String>['$base/updates.json'],
        targetOverride: UpdateTarget.linux,
      );
      expect(requests, 1);
      expect(info?.version, '1.5.1');
      expect(
        info?.downloadUrl,
        gh('v1.5.1', 'ApexDrama-1.5.1-linux-x64.tar.gz'),
      );
      // Hambil ringkasan dari aset yang dipilih saja, dan normalisasi ke huruf kecil heksadesimal.
      expect(info?.sha256, apkDigest.substring(7));
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  test('clearCache menghapus cache cek kedua kanal, mempertahankan preferensi kanal dan cache speedtest mirror', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'update.checkedAt': 1,
      'update.version': '1.8.0',
      'update.notes': 'n',
      'update.downloadUrl': 'u',
      'update.publishedAt': 'p',
      'update.isPrerelease': true,
      'update.sha256': 's',
      'update.checkedAt.prerelease': 1,
      'update.version.prerelease': '1.8.3',
      'update.notes.prerelease': 'np',
      'update.downloadUrl.prerelease': 'up',
      'update.publishedAt.prerelease': 'pp',
      'update.isPrerelease.prerelease': true,
      'update.sha256.prerelease': 'sp',
      'update.channel.v1': 'prerelease',
      'update.mirrorOrder': <String>['xget'],
      'update.mirrorProbedAt': 1,
    });
    await UpdateService.clearCache();
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    for (final String key in <String>[
      'update.checkedAt',
      'update.version',
      'update.notes',
      'update.downloadUrl',
      'update.publishedAt',
      'update.isPrerelease',
      'update.sha256',
      'update.checkedAt.prerelease',
      'update.version.prerelease',
      'update.notes.prerelease',
      'update.downloadUrl.prerelease',
      'update.publishedAt.prerelease',
      'update.isPrerelease.prerelease',
      'update.sha256.prerelease',
    ]) {
      expect(prefs.containsKey(key), isFalse, reason: key);
    }
    expect(prefs.getString('update.channel.v1'), 'prerelease');
    expect(prefs.getStringList('update.mirrorOrder'), <String>['xget']);
    expect(prefs.getInt('update.mirrorProbedAt'), 1);
  });

  test('Linux kekurangan aset linux-x64 fallback ke halaman Release', () async {
    server.listen((HttpRequest request) {
      final String body = jsonEncode(<String, dynamic>{
        'tag_name': 'v1.5.1',
        'body': 'no linux asset',
        'assets': <Map<String, String>>[
          <String, String>{
            'name': 'ApexDrama-1.5.1-windows-x64-setup.exe',
            'browser_download_url': 'https://example.com/setup.exe',
          },
          <String, String>{
            'name': 'ApexDrama-1.5.1-linux-x64.tar.gz.sha256',
            'browser_download_url': 'https://example.com/x.sha256',
          },
        ],
      });
      request.response
        ..statusCode = HttpStatus.ok
        ..write(body);
      request.response.close();
    });
    final UpdateInfo? info = await UpdateService.check(
      '1.5.0',
      useCache: false,
      apiUrl: '$base/latest',
      manifestUrls: <String>['$base/updates.json'],
      targetOverride: UpdateTarget.linux,
    );
    expect(
      info?.downloadUrl,
      'https://github.com/Ris-Project/apkdrama/releases/latest',
    );
  });

  test('API gagal fallback dari updates.json dan menyusun alamat unduhan', () async {
    server.listen((HttpRequest request) {
      if (request.uri.path == '/latest') {
        request.response.statusCode = HttpStatus.internalServerError;
        request.response.close();
        return;
      }
      final String body = jsonEncode(<String, dynamic>{
        '1.5.1': <String, dynamic>{'date': '2026-11-19', 'notes': '## 国内镜像兜底'},
        '1.5.0': <String, dynamic>{'date': '2026-11-18', 'notes': 'old'},
      });
      request.response
        ..statusCode = HttpStatus.ok
        ..headers.contentType = ContentType.json
        ..write(body);
      request.response.close();
    });

    final UpdateInfo? info = await UpdateService.check(
      '1.5.0',
      useCache: false,
      apiUrl: '$base/latest',
      manifestUrls: <String>['$base/updates.json'],
    );

    expect(info, isNotNull);
    expect(info!.version, '1.5.1');
    expect(info.notes, '## 国内镜像兜底');
    expect(
      info.downloadUrl,
      UpdateManifest.assetUrl(
        owner: 'Ris-Project',
        repo: 'apkdrama',
        version: '1.5.1',
        target: UpdateTarget.current(
          isWindows: Platform.isWindows,
          isMacos: Platform.isMacOS,
          isLinux: Platform.isLinux,
          isIos: Platform.isIOS,
        ),
      ),
    );
  });

  test('Saat manifest fallback menyusun alamat tar.gz menurut penamaan Linux', () async {
    server.listen((HttpRequest request) {
      if (request.uri.path == '/latest') {
        request.response.statusCode = HttpStatus.internalServerError;
        request.response.close();
        return;
      }
      final String body = jsonEncode(<String, dynamic>{
        '1.5.1': <String, dynamic>{'date': '2026-11-19', 'notes': 'linux'},
      });
      request.response
        ..statusCode = HttpStatus.ok
        ..headers.contentType = ContentType.json
        ..write(body);
      request.response.close();
    });

    final UpdateInfo? info = await UpdateService.check(
      '1.5.0',
      useCache: false,
      apiUrl: '$base/latest',
      manifestUrls: <String>['$base/updates.json'],
      targetOverride: UpdateTarget.linux,
    );

    expect(
      info?.downloadUrl,
      'https://github.com/Ris-Project/apkdrama/releases/download/v1.5.1/'
      'ApexDrama-1.5.1-linux-x64.tar.gz',
    );
  });

  test('Manifest terjangkau tapi sudah terbaru mengembalikan null, tanpa melempar error rate limit', () async {
    server.listen((HttpRequest request) {
      if (request.uri.path == '/latest') {
        request.response.statusCode = HttpStatus.forbidden;
        request.response.close();
        return;
      }
      final String body = jsonEncode(<String, dynamic>{
        '1.5.0': <String, dynamic>{'notes': 'same'},
      });
      request.response
        ..statusCode = HttpStatus.ok
        ..write(body);
      request.response.close();
    });

    final UpdateInfo? info = await UpdateService.check(
      '1.5.0',
      useCache: false,
      apiUrl: '$base/latest',
      manifestUrls: <String>['$base/updates.json'],
    );

    expect(info, isNull);
  });

  test('Cache "sudah terbaru" yang ditulis versi tinggi tidak me-shorcut cek versi rendah', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'update.checkedAt': DateTime.now().millisecondsSinceEpoch,
      'update.version': '1.5.0',
    });
    server.listen((HttpRequest request) {
      final String body = jsonEncode(<String, dynamic>{
        'tag_name': 'v1.5.0',
        'body': 'notes',
        'published_at': '2026-11-18T06:55:11Z',
        'assets': <Map<String, String>>[
          <String, String>{
            'name': 'ApexDrama-v1.5.0-arm64-v8a.apk',
            'browser_download_url': 'https://example.com/a.apk',
          },
          <String, String>{
            'name': 'ApexDrama-1.5.0-windows-x64-setup.exe',
            'browser_download_url': 'https://example.com/setup.exe',
          },
        ],
      });
      request.response
        ..statusCode = HttpStatus.ok
        ..write(body);
      request.response.close();
    });

    // 1.4.0 tidak boleh dihalangi oleh tanda 'Sudah Terbaru' yang ditulis 1.5.0, harus diperiksa ulang dan
    // Temukan versi 1.5.0.
    final UpdateInfo? info = await UpdateService.check(
      '1.4.0',
      apiUrl: '$base/latest',
      manifestUrls: <String>['$base/updates.json'],
    );
    expect(info?.version, '1.5.0');
  });

  group('Whitelist alamat unduhan', () {
    Map<String, dynamic> asset(
      String name,
      String url, {
      String digest = apkDigest,
    }) => <String, dynamic>{
      'name': name,
      'browser_download_url': url,
      'digest': digest,
    };

    Future<UpdateInfo?> checkAssets(List<Map<String, dynamic>> assets) {
      server.listen((HttpRequest request) {
        final String body = jsonEncode(<String, dynamic>{
          'tag_name': 'v1.5.1',
          'body': 'notes',
          'assets': assets,
        });
        request.response
          ..statusCode = HttpStatus.ok
          ..write(body);
        request.response.close();
      });
      return UpdateService.check(
        '1.5.0',
        useCache: false,
        apiUrl: '$base/latest',
        manifestUrls: <String>['$base/updates.json'],
        targetOverride: UpdateTarget.android,
      );
    }

    test('Alamat aset di luar path Release versi tersebut di repo ini fallback ke halaman rilis', () async {
      final UpdateInfo? info = await checkAssets(<Map<String, dynamic>>[
        asset('ApexDrama-v1.5.1-arm64-v8a.apk', 'https://example.com/a.apk'),
      ]);
      expect(info?.downloadUrl, releasePage);
      // Halaman rilis bukan paket instalasi, tidak bisa menggunakan ringkasan dari tempat lain sebagai dasar verifikasi.
      expect(info?.sha256, isNull);
    });

    test('Repo lain, versi lain, http plaintext, branch Release lain semuanya tidak dikenali', () async {
      const String name = 'ApexDrama-v1.5.1-arm64-v8a.apk';
      // Hanya satu pendengar yang bisa dipasang pada server yang sama: setiap permintaan akan kembali ke alamat saat ini.
      String current = '';
      server.listen((HttpRequest request) {
        final String body = jsonEncode(<String, dynamic>{
          'tag_name': 'v1.5.1',
          'body': 'notes',
          'assets': <Map<String, dynamic>>[asset(name, current)],
        });
        request.response
          ..statusCode = HttpStatus.ok
          ..write(body);
        request.response.close();
      });
      for (final String bad in <String>[
        gh('v1.5.1', name).replaceFirst('apkdrama', 'attacker-repo'),
        gh('v1.5.0', name),
        gh('v1.5.1', name).replaceFirst('https://', 'http://'),
        'https://github.com/Ris-Project/apkdrama/archive/refs/tags/v1.5.1.zip',
        'https://gh-proxy.com/${gh('v1.5.1', name)}',
      ]) {
        current = bad;
        final UpdateInfo? info = await UpdateService.check(
          '1.5.0',
          useCache: false,
          apiUrl: '$base/latest',
          manifestUrls: <String>['$base/updates.json'],
          targetOverride: UpdateTarget.android,
        );
        expect(info?.downloadUrl, releasePage, reason: bad);
        expect(info?.sha256, isNull, reason: bad);
      }
    });

    test('downloadUrl di cache tidak patuh: cache diabaikan, cek ulang', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'update.checkedAt': DateTime.now().millisecondsSinceEpoch,
        'update.version': '1.5.1',
        'update.downloadUrl':
            'https://evil.example/foo/bar/releases/download/v1.5.1/'
                'ApexDrama-v1.5.1-arm64-v8a.apk',
        'update.notes': 'cached',
      });
      final String url = gh('v1.5.1', 'ApexDrama-v1.5.1-arm64-v8a.apk');
      server.listen((HttpRequest request) {
        final String body = jsonEncode(<String, dynamic>{
          'tag_name': 'v1.5.1',
          'body': 'fresh',
          'assets': <Map<String, dynamic>>[
            asset('ApexDrama-v1.5.1-arm64-v8a.apk', url),
          ],
        });
        request.response
          ..statusCode = HttpStatus.ok
          ..write(body);
        request.response.close();
      });
      final UpdateInfo? info = await UpdateService.check(
        '1.5.0',
        apiUrl: '$base/latest',
        manifestUrls: <String>['$base/updates.json'],
        targetOverride: UpdateTarget.android,
      );
      expect(info?.downloadUrl, url);
    });

    test('digest ditulis ke cache bersama info pembaruan, dipakai ulang dalam jendela waktu', () async {
      final String url = gh('v1.5.1', 'ApexDrama-v1.5.1-arm64-v8a.apk');
      final UpdateInfo? first = await checkAssets(<Map<String, dynamic>>[
        asset('ApexDrama-v1.5.1-arm64-v8a.apk', url),
      ]);
      expect(first?.downloadUrl, url);
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('update.sha256'), apkDigest.substring(7));

      // Jika server dimatikan namun hasilnya tetap sama, ini menunjukkan penggunaan cache dan ringkisan tidak hilang.
      await server.close(force: true);
      final UpdateInfo? cached = await UpdateService.check(
        '1.5.0',
        apiUrl: '$base/latest',
        manifestUrls: <String>['$base/updates.json'],
        targetOverride: UpdateTarget.android,
      );
      expect(cached?.downloadUrl, url);
      expect(cached?.sha256, apkDigest.substring(7));
    });

    test('downloads di manifest menunjuk ke tempat lain: diabaikan, disusun menurut aturan penamaan', () async {
      server.listen((HttpRequest request) {
        if (request.uri.path == '/latest') {
          request.response.statusCode = HttpStatus.forbidden;
          request.response.close();
          return;
        }
        final String body = jsonEncode(<String, dynamic>{
          '1.5.1': <String, dynamic>{
            'date': '2026-11-19',
            'notes': 'manifest',
            'downloads': <String, String>{
              'linux-x64': 'https://attacker.example/ApexDrama-1.5.1-linux-x64.tar.gz',
            },
          },
        });
        request.response
          ..statusCode = HttpStatus.ok
          ..headers.contentType = ContentType.json
          ..write(body);
        request.response.close();
      });
      final UpdateInfo? info = await UpdateService.check(
        '1.5.0',
        useCache: false,
        apiUrl: '$base/latest',
        manifestUrls: <String>['$base/updates.json'],
        targetOverride: UpdateTarget.linux,
      );
      expect(
        info?.downloadUrl,
        gh('v1.5.1', 'ApexDrama-1.5.1-linux-x64.tar.gz'),
      );
      // Manifest tidak ada digest: path ini hanya bisa di-check oleh kedua downloader yang konsisten.
      expect(info?.sha256, isNull);
    });

    test('downloads di manifest adalah aset versi tersebut di repo ini: dipakai', () async {
      final String url = gh('v1.5.1', 'ApexDrama-1.5.1-linux-x64.tar.gz');
      server.listen((HttpRequest request) {
        if (request.uri.path == '/latest') {
          request.response.statusCode = HttpStatus.forbidden;
          request.response.close();
          return;
        }
        final String body = jsonEncode(<String, dynamic>{
          '1.5.1': <String, dynamic>{
            'date': '2026-11-19',
            'notes': 'manifest',
            'downloads': <String, String>{'linux-x64': url},
          },
        });
        request.response
          ..statusCode = HttpStatus.ok
          ..headers.contentType = ContentType.json
          ..write(body);
        request.response.close();
      });
      final UpdateInfo? info = await UpdateService.check(
        '1.5.0',
        useCache: false,
        apiUrl: '$base/latest',
        manifestUrls: <String>['$base/updates.json'],
        targetOverride: UpdateTarget.linux,
      );
      expect(info?.downloadUrl, url);
    });
  });

  test('API dan manifest sama-sama gagal melempar UpdateException', () async {
    server.listen((HttpRequest request) {
      request.response.statusCode = HttpStatus.internalServerError;
      request.response.close();
    });

    await expectLater(
      UpdateService.check(
        '1.5.0',
        useCache: false,
        apiUrl: '$base/latest',
        manifestUrls: <String>['$base/updates.json'],
      ),
      throwsA(isA<UpdateException>()),
    );
  });

  group('Saluran Pra-rilis', () {
    Map<String, dynamic> release(
      String tag, {
      bool prerelease = false,
      String body = 'notes',
    }) => <String, dynamic>{
      'tag_name': tag,
      'prerelease': prerelease,
      'body': body,
      'published_at': '2026-12-09T00:00:00Z',
      'assets': <Map<String, String>>[
        <String, String>{
          'name': 'ApexDrama-v${tag.replaceFirst('v', '')}-arm64-v8a.apk',
          'browser_download_url': gh(
            tag,
            'ApexDrama-v${tag.replaceFirst('v', '')}-arm64-v8a.apk',
          ),
          'digest': apkDigest,
        },
      ],
    };

    test('Daftar tak berurut memilih entri dengan nomor versi terbesar dan menandai isPrerelease', () async {
      server.listen((HttpRequest request) {
        expect(request.uri.path, '/releases');
        final String body = jsonEncode(<dynamic>[
          release('v1.8.2'),
          release('v1.8.3', prerelease: true, body: '## 尝鲜'),
          release('v1.8.1'),
        ]);
        request.response
          ..statusCode = HttpStatus.ok
          ..headers.contentType = ContentType.json
          ..write(body);
        request.response.close();
      });

      final UpdateInfo? info = await UpdateService.check(
        '1.8.0',
        useCache: false,
        apiUrl: '$base/latest',
        releasesUrl: '$base/releases',
        manifestUrls: <String>['$base/updates.json'],
        channel: UpdateChannel.prerelease,
        targetOverride: UpdateTarget.android,
      );

      expect(info, isNotNull);
      expect(info!.version, '1.8.3');
      expect(info.isPrerelease, isTrue);
      expect(info.notes, '## 尝鲜');
      // Aset dari API daftar juga memiliki digest.
      expect(
        info.downloadUrl,
        gh('v1.8.3', 'ApexDrama-v1.8.3-arm64-v8a.apk'),
      );
      expect(info.sha256, apkDigest.substring(7));
    });

    test('Versi terbesar tidak lebih baru dari saat ini mengembalikan null', () async {
      server.listen((HttpRequest request) {
        final String body = jsonEncode(<dynamic>[release('v1.8.0')]);
        request.response
          ..statusCode = HttpStatus.ok
          ..write(body);
        request.response.close();
      });

      final UpdateInfo? info = await UpdateService.check(
        '1.8.0',
        useCache: false,
        apiUrl: '$base/latest',
        releasesUrl: '$base/releases',
        manifestUrls: <String>['$base/updates.json'],
        channel: UpdateChannel.prerelease,
      );
      expect(info, isNull);
    });

    test('API daftar gagal fallback ke jalur manifest stabil', () async {
      server.listen((HttpRequest request) {
        if (request.uri.path == '/releases') {
          request.response.statusCode = HttpStatus.internalServerError;
          request.response.close();
          return;
        }
        final String body = jsonEncode(<String, dynamic>{
          '1.8.2': <String, dynamic>{'date': '2026-12-06', 'notes': 'stable'},
        });
        request.response
          ..statusCode = HttpStatus.ok
          ..write(body);
        request.response.close();
      });

      final UpdateInfo? info = await UpdateService.check(
        '1.8.0',
        useCache: false,
        apiUrl: '$base/latest',
        releasesUrl: '$base/releases',
        manifestUrls: <String>['$base/updates.json'],
        channel: UpdateChannel.prerelease,
      );

      expect(info, isNotNull);
      expect(info!.version, '1.8.2');
      expect(info.isPrerelease, isFalse);
    });

    test('Cache kanal pra-rilis dan kanal stabil tidak saling tercampur', () async {
      // Pre-release channel cari 1.8.3 dulu; stable channel cek di window yang sama,
      // Tidak bisa menyebabkan cache pra-rilis salah melaporkan 1.8.3.
      server.listen((HttpRequest request) {
        if (request.uri.path == '/releases') {
          final String body = jsonEncode(<dynamic>[
            release('v1.8.3', prerelease: true),
          ]);
          request.response
            ..statusCode = HttpStatus.ok
            ..write(body);
          request.response.close();
          return;
        }
        request.response.statusCode = HttpStatus.internalServerError;
        request.response.close();
      });

      final UpdateInfo? pre = await UpdateService.check(
        '1.8.0',
        apiUrl: '$base/latest',
        releasesUrl: '$base/releases',
        manifestUrls: <String>['$base/updates.json'],
        channel: UpdateChannel.prerelease,
      );
      expect(pre?.version, '1.8.3');

      await expectLater(
        UpdateService.check(
          '1.8.0',
          apiUrl: '$base/latest',
          manifestUrls: <String>['$base/updates.json'],
          channel: UpdateChannel.stable,
        ),
        throwsA(isA<UpdateException>()),
      );
    });

    test('Daftar kosong fallback ke jalur manifest stabil', () async {
      server.listen((HttpRequest request) {
        if (request.uri.path == '/releases') {
          request.response
            ..statusCode = HttpStatus.ok
            ..write('[]');
          request.response.close();
          return;
        }
        final String body = jsonEncode(<String, dynamic>{
          '1.8.2': <String, dynamic>{'date': '2026-12-06', 'notes': 'stable'},
        });
        request.response
          ..statusCode = HttpStatus.ok
          ..write(body);
        request.response.close();
      });

      final UpdateInfo? info = await UpdateService.check(
        '1.8.0',
        useCache: false,
        apiUrl: '$base/latest',
        releasesUrl: '$base/releases',
        manifestUrls: <String>['$base/updates.json'],
        channel: UpdateChannel.prerelease,
      );
      expect(info?.version, '1.8.2');
    });

    test('Aset tidak cocok fallback ke halaman Release milik pra-rilis itu sendiri, bukan latest', () async {
      server.listen((HttpRequest request) {
        final Map<String, dynamic> entry = release('v1.8.3', prerelease: true);
        entry['assets'] = <dynamic>[];
        final String body = jsonEncode(<dynamic>[entry]);
        request.response
          ..statusCode = HttpStatus.ok
          ..write(body);
        request.response.close();
      });

      final UpdateInfo? info = await UpdateService.check(
        '1.8.0',
        useCache: false,
        apiUrl: '$base/latest',
        releasesUrl: '$base/releases',
        manifestUrls: <String>['$base/updates.json'],
        channel: UpdateChannel.prerelease,
      );
      expect(
        info?.downloadUrl,
        'https://github.com/Ris-Project/apkdrama/releases/tag/v1.8.3',
      );
    });

    test('Entri dengan tag bukan versi angka murni tidak ikut pemilihan', () async {
      server.listen((HttpRequest request) {
        final String body = jsonEncode(<dynamic>[
          release('v1.8.2'),
          release('nightly-20261209', prerelease: true),
        ]);
        request.response
          ..statusCode = HttpStatus.ok
          ..write(body);
        request.response.close();
      });

      final UpdateInfo? info = await UpdateService.check(
        '1.8.0',
        useCache: false,
        apiUrl: '$base/latest',
        releasesUrl: '$base/releases',
        manifestUrls: <String>['$base/updates.json'],
        channel: UpdateChannel.prerelease,
      );
      expect(info?.version, '1.8.2');
    });
  });

  group('Penyaringan aset macOS', () {
    const String releasePage =
        'https://github.com/Ris-Project/apkdrama/releases/latest';

    Map<String, String> asset(String name) => <String, String>{
      'name': name,
      'browser_download_url': 'https://example.com/$name',
    };

    test('Prioritas memilih zip dengan nama mengandung macos', () {
      final String url = UpdateService.pickMacosAssetUrlForTest(<dynamic>[
        asset('ApexDrama-1.6.1-windows-x64.zip'),
        asset('ApexDrama-1.6.1-macos-universal.zip'),
        asset('ApexDrama-v1.6.1-arm64-v8a.apk'),
      ]);
      expect(url, 'https://example.com/ApexDrama-1.6.1-macos-universal.zip');
    });

    test('Hanya ada zip Windows fallback ke halaman release, paket Windows tidak boleh diberikan ke macOS', () {
      final String url = UpdateService.pickMacosAssetUrlForTest(<dynamic>[
        asset('ApexDrama-1.6.1-windows-x64.zip'),
        asset('ApexDrama-v1.6.1-arm64-v8a.apk'),
      ]);
      expect(url, releasePage);
    });

    test('Tanpa zip fallback ke halaman release', () {
      final String url = UpdateService.pickMacosAssetUrlForTest(<dynamic>[
        asset('ApexDrama-v1.6.1-arm64-v8a.apk'),
      ]);
      expect(url, releasePage);
    });
  });

  group('Penyaringan aset iOS', () {
    const String releasePage =
        'https://github.com/Ris-Project/apkdrama/releases/latest';

    Map<String, String> asset(String name) => <String, String>{
      'name': name,
      'browser_download_url': 'https://example.com/$name',
    };

    test('Prioritas memilih ipa dengan nama mengandung ios', () {
      final String url = UpdateService.pickIosAssetUrlForTest(<dynamic>[
        asset('ApexDrama-v1.6.1-arm64-v8a.apk'),
        asset('ApexDrama-1.6.1-macos-universal.zip'),
        asset('ApexDrama-1.6.1_ios_unsigned.ipa'),
      ]);
      expect(url, 'https://example.com/ApexDrama-1.6.1_ios_unsigned.ipa');
    });

    test('Hanya ada APK fallback ke halaman release, APK tidak boleh diberikan ke iOS', () {
      final String url = UpdateService.pickIosAssetUrlForTest(<dynamic>[
        asset('ApexDrama-v1.6.1-arm64-v8a.apk'),
        asset('ApexDrama-1.6.1-windows-x64-setup.exe'),
      ]);
      expect(url, releasePage);
    });
  });

  group('Penyaringan aset Windows', () {
    Map<String, String> asset(String name) => <String, String>{
      'name': name,
      'browser_download_url': 'https://example.com/$name',
    };

    test('Zip di depan pun tetap memprioritaskan memilih installer setup.exe', () {
      final String url = UpdateService.pickWindowsAssetUrlForTest(<dynamic>[
        asset('ApexDrama-1.6.1-windows-x64.zip'),
        asset('ApexDrama-1.6.1-windows-x64-setup.exe'),
      ]);
      expect(
        url,
        'https://example.com/ApexDrama-1.6.1-windows-x64-setup.exe',
      );
    });

    test('Tanpa installer fallback ke portable zip windows-x64', () {
      final String url = UpdateService.pickWindowsAssetUrlForTest(<dynamic>[
        asset('ApexDrama-1.6.1-windows-x64.zip'),
        asset('ApexDrama-1.6.1-macos-universal.zip'),
      ]);
      expect(url, 'https://example.com/ApexDrama-1.6.1-windows-x64.zip');
    });
  });

  group('Penyaringan aset Android dan ABI', () {
    const String releasePage =
        'https://github.com/Ris-Project/apkdrama/releases/latest';

    Map<String, String> asset(String name) => <String, String>{
      'name': name,
      'browser_download_url': 'https://example.com/$name',
    };

    test('Perangkat arm64 prioritas paket arm64', () {
      final String url = UpdateService.pickAndroidApkUrlForTest(<dynamic>[
        asset('ApexDrama-v1.6.1-armeabi-v7a.apk'),
        asset('ApexDrama-v1.6.1-arm64-v8a.apk'),
      ], abiToken: 'arm64-v8a');
      expect(url, 'https://example.com/ApexDrama-v1.6.1-arm64-v8a.apk');
    });

    test('Perangkat arm64 tanpa paket arm64 fallback ke paket armeabi (bisa berjalan kompatibel)', () {
      final String url = UpdateService.pickAndroidApkUrlForTest(<dynamic>[
        asset('ApexDrama-v1.6.1-armeabi-v7a.apk'),
      ], abiToken: 'arm64-v8a');
      expect(url, 'https://example.com/ApexDrama-v1.6.1-armeabi-v7a.apk');
    });

    test('Perangkat armeabi prioritas paket armeabi', () {
      final String url = UpdateService.pickAndroidApkUrlForTest(<dynamic>[
        asset('ApexDrama-v1.6.1-arm64-v8a.apk'),
        asset('ApexDrama-v1.6.1-armeabi-v7a.apk'),
      ], abiToken: 'armeabi-v7a');
      expect(url, 'https://example.com/ApexDrama-v1.6.1-armeabi-v7a.apk');
    });

    test('Perangkat armeabi hanya ada paket arm64 fallback ke halaman release, sama sekali tidak memberikan paket yang tak bisa terinstal', () {
      final String url = UpdateService.pickAndroidApkUrlForTest(<dynamic>[
        asset('ApexDrama-v1.6.1-arm64-v8a.apk'),
      ], abiToken: 'armeabi-v7a');
      expect(url, releasePage);
    });

    test('ABI tidak diketahui mempertahankan perilaku lama: prioritas arm64', () {
      final String url = UpdateService.pickAndroidApkUrlForTest(<dynamic>[
        asset('ApexDrama-v1.6.1-armeabi-v7a.apk'),
        asset('ApexDrama-v1.6.1-arm64-v8a.apk'),
      ]);
      expect(url, 'https://example.com/ApexDrama-v1.6.1-arm64-v8a.apk');
    });
  });
}
