import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:apexduanju/services/update_downloader.dart';
import 'package:apexduanju/services/update_manifest.dart' show UpdateTarget;
import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter_test/flutter_test.dart';

String shaOf(String text) => crypto.sha256.convert(text.codeUnits).toString();

/// Menjalankan sumber lokal dengan balikan tetap; [delay] mensimulasikan mirror lambat.
Future<HttpServer> serve(
  String body, {
  Duration delay = Duration.zero,
}) async {
  final HttpServer server = await HttpServer.bind(
    InternetAddress.loopbackIPv4,
    0,
  );
  unawaited(
    server.forEach((HttpRequest request) async {
      await Future<void>.delayed(delay);
      request.response
        ..statusCode = HttpStatus.ok
        ..headers.contentLength = body.length;
      request.response.add(body.codeUnits);
      await request.response.close();
    }),
  );
  return server;
}

void main() {
  late Directory tempDir;
  late HttpServer server;
  late String assetUrl;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('update_downloader_');
    server = await serve('fake-apk-content');
    assetUrl = 'http://127.0.0.1:${server.port}/ApexDrama-v9.9.9-arm64-v8a.apk';
  });

  tearDown(() async {
    await server.close(force: true);
    // Ineligible stream might still be finalizing, handle not released, can't delete then leave for system temp dir cleanup.
    try {
      if (tempDir.existsSync()) {
        await tempDir.delete(recursive: true);
      }
    } catch (_) {}
  });

  test('Setelah unduhan selesai menulis file resmi, pemanggilan kedua langsung reuse tanpa meminta lagi', () async {
    final String? first = await UpdateDownloader.download(
      assetUrl,
      directory: tempDir,
      urls: <String>[assetUrl],
      expectedSha256: shaOf('fake-apk-content'),
    );
    expect(first, isNotNull);
    expect(File(first!).readAsStringSync(), 'fake-apk-content');
    // Setelah selesai, tidak boleh ada sisa .part
    expect(File('$first.part').existsSync(), isFalse);

    // Matikan server, jika masih mencoba unduh akan gagal; bisa dapat path berarti menggunakan cabang reuse.
    await server.close(force: true);
    final String? second = await UpdateDownloader.download(
      assetUrl,
      directory: tempDir,
      urls: <String>[assetUrl],
      expectedSha256: shaOf('fake-apk-content'),
    );
    expect(second, first);
    expect(File(second!).readAsStringSync(), 'fake-apk-content');
  });

  test('Unduhan gagal tidak meninggalkan file resmi yang bisa dipakai ulang', () async {
    final String badUrl = 'http://127.0.0.1:1/ApexDrama-v9.9.9-arm64-v8a.apk';
    final String? path = await UpdateDownloader.download(
      badUrl,
      directory: tempDir,
      urls: <String>[badUrl],
      expectedSha256: shaOf('whatever'),
    );
    expect(path, isNull);
    expect(tempDir.listSync(), isEmpty);
  });

  test('Multi-jalur paralel: kandidat yang selesai dulu dan digestnya cocok menang, tidak menunggu jalur lambat', () async {
    final HttpServer slow = await serve(
      'slow-mirror',
      delay: const Duration(milliseconds: 400),
    );
    final HttpServer fast = await serve('fast-mirror');
    addTearDown(() async {
      slow.close(force: true);
      fast.close(force: true);
    });

    final String? path = await UpdateDownloader.download(
      assetUrl,
      directory: tempDir,
      urls: <String>[
        'http://127.0.0.1:${slow.port}/pkg',
        'http://127.0.0.1:${fast.port}/pkg',
      ],
      expectedSha256: shaOf('fast-mirror'),
    );
    expect(path, isNotNull);
    expect(File(path!).readAsStringSync(), 'fast-mirror');
    // After ineligible stream cleanup, no .part files should remain.
    await Future<void>.delayed(const Duration(milliseconds: 600));
    expect(
      tempDir.listSync().where((FileSystemEntity e) => e.path.endsWith('.part')),
      isEmpty,
    );
  });

  test('Semua jalur gagal mengembalikan null dan tidak menyisakan file', () async {
    final String? path = await UpdateDownloader.download(
      assetUrl,
      directory: tempDir,
      urls: <String>[
        'http://127.0.0.1:1/a.apk',
        'http://127.0.0.1:1/b.apk',
      ],
      expectedSha256: shaOf('x'),
    );
    expect(path, isNull);
    expect(tempDir.listSync(), isEmpty);
  });

  group('Verifikasi integritas', () {
    test('Ada digest terpercaya: jalur cepat yang tercemar dibatalkan, jalur lambat yang bersih tetap tersimpan', () async {
      final HttpServer rogue = await serve('trojan');
      final HttpServer clean = await serve(
        'clean',
        delay: const Duration(milliseconds: 300),
      );
      addTearDown(() async {
        rogue.close(force: true);
        clean.close(force: true);
      });

      final List<UpdatePhase> phases = <UpdatePhase>[];
      final String? path = await UpdateDownloader.download(
        assetUrl,
        directory: tempDir,
        urls: <String>[
          'http://127.0.0.1:${rogue.port}/pkg',
          'http://127.0.0.1:${clean.port}/pkg',
        ],
        expectedSha256: shaOf('clean'),
        onPhase: phases.add,
      );
      expect(path, isNotNull);
      expect(File(path!).readAsStringSync(), 'clean');
      // Setelah selesai unduh masuk ke tahap verifikasi, UI mengganti pesan berdasarkan ini.
      expect(phases, contains(UpdatePhase.verifying));
    });

    test('Ada digest terpercaya: semua kandidat tidak cocok mengembalikan null dan tidak menyisakan file', () async {
      final String? path = await UpdateDownloader.download(
        assetUrl,
        directory: tempDir,
        urls: <String>[assetUrl],
        expectedSha256: shaOf('official-bytes'),
      );
      expect(path, isNull);
      expect(tempDir.listSync(), isEmpty);
    });

    test('Dua jalur hampir bersamaan selesai: hanya satu yang tersimpan, penutupan yang kalah tidak melempar unhandled exception', () async {
      final HttpServer a = await serve('same-bytes');
      final HttpServer b = await serve('same-bytes');
      addTearDown(() async {
        a.close(force: true);
        b.close(force: true);
      });
      for (int round = 0; round < 5; round++) {
        final String? path = await UpdateDownloader.download(
          'http://127.0.0.1:${server.port}/pkg-r$round.apk',
          directory: tempDir,
          urls: <String>[
            'http://127.0.0.1:${a.port}/pkg-r$round.apk',
            'http://127.0.0.1:${b.port}/pkg-r$round.apk',
          ],
          expectedSha256: shaOf('same-bytes'),
        );
        expect(path, isNotNull);
        expect(File(path!).readAsStringSync(), 'same-bytes');
        // Hanya simpan file resmi dan tandanya sudah terverifikasi, tidak ada salinan kedua atau .part.
        await Future<void>.delayed(const Duration(milliseconds: 200));
        expect(
          tempDir.listSync().where((FileSystemEntity e) => e.path.endsWith('.part')),
          isEmpty,
        );
        expect(
          tempDir.listSync().where((FileSystemEntity e) => !e.path.endsWith('.sha256')),
          hasLength(round + 1),
        );
      }
    });

    test('Tanpa digest terpercaya: baru tersimpan bila byte dua sumber independen konsisten', () async {
      final HttpServer a = await serve('same-bytes');
      final HttpServer b = await serve('same-bytes');
      addTearDown(() async {
        a.close(force: true);
        b.close(force: true);
      });

      final String? path = await UpdateDownloader.download(
        assetUrl,
        directory: tempDir,
        // hostname berbeda dianggap dari dua sumber berbeda.
        urls: <String>[
          'http://localhost:${a.port}/pkg',
          'http://127.0.0.1:${b.port}/pkg',
        ],
      );
      expect(path, isNotNull);
      expect(File(path!).readAsStringSync(), 'same-bytes');
    });

    test('Tanpa digest terpercaya: byte dua penyedia tidak cocok, tidak ada satu pun yang tersimpan', () async {
      final HttpServer a = await serve('aaa');
      final HttpServer b = await serve('bbb');
      addTearDown(() async {
        a.close(force: true);
        b.close(force: true);
      });

      final String? path = await UpdateDownloader.download(
        assetUrl,
        directory: tempDir,
        urls: <String>[
          'http://localhost:${a.port}/pkg',
          'http://127.0.0.1:${b.port}/pkg',
        ],
      );
      expect(path, isNull);
      expect(tempDir.listSync(), isEmpty);
    });

    test('Tanpa digest terpercaya: tinggal satu sumber saja tidak tersimpan', () async {
      final String? path = await UpdateDownloader.download(
        assetUrl,
        directory: tempDir,
        urls: <String>[assetUrl],
      );
      expect(path, isNull);
      expect(tempDir.listSync(), isEmpty);
    });

    test('Tanpa digest terpercaya: dua alamat dari penyedia sama tidak dihitung dua penyedia', () async {
      final HttpServer other = await serve('fake-apk-content');
      addTearDown(() => other.close(force: true));

      final String? path = await UpdateDownloader.download(
        assetUrl,
        directory: tempDir,
        urls: <String>[assetUrl, 'http://127.0.0.1:${other.port}/pkg'],
      );
      expect(path, isNull);
      expect(tempDir.listSync(), isEmpty);
    });

    test('Reuse cache hanya mengenali file dengan penanda tervalidasi dan isinya tak berubah', () async {
      const String name = 'ApexDrama-v9.9.9-arm64-v8a.apk';
      final File stale = File(
        '${tempDir.path}${Platform.pathSeparator}apexduanju-update-$name',
      );
      final File marker = File('${stale.path}.sha256');

      // Paket yang diunduh dari versi lama: tidak ada tanda, meski server sudah dimatikan harus diunduh ulang (bukan langsung digunakan).
      stale.writeAsStringSync('leftover');
      await server.close(force: true);
      expect(
        await UpdateDownloader.download(
          assetUrl,
          directory: tempDir,
          urls: <String>[assetUrl],
        ),
        isNull,
      );
      expect(stale.existsSync(), isFalse);

      // Package yang diunduh dengan marka, setelah diubah tidak bisa digunakan lagi sebagai cache, harus diunduh ulang.
      server = await serve('fake-apk-content');
      assetUrl = 'http://127.0.0.1:${server.port}/$name';
      final String? good = await UpdateDownloader.download(
        assetUrl,
        directory: tempDir,
        urls: <String>[assetUrl],
        expectedSha256: shaOf('fake-apk-content'),
      );
      expect(good, isNotNull);
      expect(marker.existsSync(), isTrue);
      stale.writeAsStringSync('tampered');
      final String? again = await UpdateDownloader.download(
        assetUrl,
        directory: tempDir,
        urls: <String>[assetUrl],
        expectedSha256: shaOf('fake-apk-content'),
      );
      expect(again, good);
      expect(stale.readAsStringSync(), 'fake-apk-content');
    });

    test('Reuse cache pun harus tunduk pada digest terpercaya yang dikirim kali ini', () async {
      const String name = 'ApexDrama-v9.9.9-arm64-v8a.apk';
      final File cached = File(
        '${tempDir.path}${Platform.pathSeparator}apexduanju-update-$name',
      )..writeAsStringSync('old-bytes');
      File('${cached.path}.sha256').writeAsStringSync(shaOf('old-bytes'));

      server = await serve('new-bytes');
      assetUrl = 'http://127.0.0.1:${server.port}/$name';
      final String? path = await UpdateDownloader.download(
        assetUrl,
        directory: tempDir,
        urls: <String>[assetUrl],
        expectedSha256: shaOf('new-bytes'),
      );
      expect(path, isNotNull);
      expect(File(path!).readAsStringSync(), 'new-bytes');
    });

    test('Nama aset dengan pemisah path atau .. langsung mengembalikan null', () async {
      final String? path = await UpdateDownloader.download(
        'http://127.0.0.1:${server.port}/..%2Fevil.apk',
        directory: tempDir,
        urls: <String>['http://127.0.0.1:${server.port}/..%2Fevil.apk'],
        expectedSha256: shaOf('x'),
      );
      expect(path, isNull);
      expect(tempDir.listSync(), isEmpty);
    });

    test('File tersimpan hanya dianggap bisa diinstal bila menurut penamaan konvensi platform ini', () {
      const String version = '9.9.9';
      const String dir = r'C:\Temp';
      bool openable(String name, UpdateTarget target) =>
          UpdateDownloader.isOpenablePackage(
            '$dir${Platform.pathSeparator}${UpdateDownloader.filePrefix}$name',
            version: version,
            target: target,
          );

      expect(
        openable('ApexDrama-v9.9.9-arm64-v8a.apk', UpdateTarget.android),
        isTrue,
      );
      expect(
        openable('ApexDrama-9.9.9-windows-x64-setup.exe', UpdateTarget.windows),
        isTrue,
      );
      // Halaman rilis disimpan sebagai paket instalasi, paket dari platform lain, atau script perubahan kulit tidak akan mengenali.
      expect(openable('latest', UpdateTarget.windows), isFalse);
      expect(
        openable('ApexDrama-v9.9.9-arm64-v8a.apk', UpdateTarget.windows),
        isFalse,
      );
      expect(openable('evil.bat', UpdateTarget.windows), isFalse);
      expect(
        openable('ApexDrama-v9.9.8-arm64-v8a.apk', UpdateTarget.android),
        isFalse,
      );
      // Tidak mengenai prefix nama yang bukan dari downloader sendiri.
      expect(
        UpdateDownloader.isOpenablePackage(
          '$dir${Platform.pathSeparator}ApexDrama-v9.9.9-arm64-v8a.apk',
          version: version,
          target: UpdateTarget.android,
        ),
        isFalse,
      );
    });
  });

  group('Timer stall', () {
    late HttpServer trickle;

    test('Total durasi melebihi stall tapi data terus masuk, tetap bisa selesai terunduh', () async {
      // Blok harus cukup besar: HttpResponse akan menggabungkan tulisan kecil ke dalam buffer, 1 byte per blok di
      // Klien akan digabungkan menjadi satu bacaan, tidak dapat menguji 'reset bertahap'.
      const int chunks = 8;
      const int chunkSize = 65536;
      trickle = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => trickle.close(force: true));
      final BytesBuilder bytes = BytesBuilder(copy: false);
      unawaited(
        trickle.forEach((HttpRequest request) async {
          request.response
            ..statusCode = HttpStatus.ok
            ..headers.contentLength = chunks * chunkSize;
          for (int i = 0; i < chunks; i++) {
            request.response.add(List<int>.filled(chunkSize, 65 + i));
            await request.response.flush();
            await Future<void>.delayed(const Duration(milliseconds: 150));
          }
          await request.response.close();
        }),
      );
      for (int i = 0; i < chunks; i++) {
        bytes.add(List<int>.filled(chunkSize, 65 + i));
      }

      final String? path = await UpdateDownloader.download(
        'http://127.0.0.1:${trickle.port}/pkg',
        directory: tempDir,
        urls: <String>['http://127.0.0.1:${trickle.port}/pkg'],
        stallTimeout: const Duration(milliseconds: 400),
        expectedSha256: crypto.sha256.convert(bytes.takeBytes()).toString(),
      );
      expect(path, isNotNull);
      expect(File(path!).lengthSync(), chunks * chunkSize);
    });

    test('Lama tidak menerima data di tengah jalan dinilai macet dan membersihkan file setengah jadi', () async {
      trickle = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => trickle.close(force: true));
      unawaited(
        trickle.forEach((HttpRequest request) async {
          request.response
            ..statusCode = HttpStatus.ok
            ..headers.contentLength = 1024;
          request.response.add(<int>[1, 2, 3]);
          await request.response.flush();
          await Future<void>.delayed(const Duration(seconds: 2));
          await request.response.close();
        }),
      );

      final String? path = await UpdateDownloader.download(
        'http://127.0.0.1:${trickle.port}/pkg',
        directory: tempDir,
        urls: <String>['http://127.0.0.1:${trickle.port}/pkg'],
        stallTimeout: const Duration(milliseconds: 300),
        expectedSha256: crypto.sha256.convert(<int>[1, 2, 3]).toString(),
      );
      expect(path, isNull);
      expect(tempDir.listSync(), isEmpty);
    });

    test('Data yang datang terlambat setelah pembersihan macet tidak ditulis ke sink yang sudah ditutup', () async {
      final HttpServer stalling = await HttpServer.bind(
        InternetAddress.loopbackIPv4,
        0,
      );
      addTearDown(() => stalling.close(force: true));
      unawaited(
        stalling.forEach((HttpRequest request) async {
          try {
            request.response
              ..statusCode = HttpStatus.ok
              ..headers.contentLength = 10;
            request.response.add(<int>[1, 2, 3]);
            await request.response.flush();
            await Future<void>.delayed(const Duration(milliseconds: 700));
            request.response.add(<int>[4, 5, 6, 7, 8, 9, 10]);
            await request.response.flush();
            await request.response.close();
          } catch (_) {
            // Pembatalan langganan klien / kegagalan menulis setelah terputus dianggap wajar.
          }
        }),
      );
      final HttpServer good = await serve(
        'good-bytes',
        delay: const Duration(milliseconds: 1500),
      );
      addTearDown(() => good.close(force: true));

      final List<Object> zoneErrors = <Object>[];
      await runZonedGuarded(
        () async {
          final String? path = await UpdateDownloader.download(
            'http://127.0.0.1:${good.port}/ApexDrama-v9.9.9-arm64-v8a.apk',
            directory: tempDir,
            urls: <String>[
              'http://127.0.0.1:${stalling.port}/bad',
              'http://127.0.0.1:${good.port}/good',
            ],
            stallTimeout: const Duration(milliseconds: 300),
            expectedSha256: shaOf('good-bytes'),
          );
          expect(path, isNotNull);
        },
        (Object error, StackTrace stack) {
          zoneErrors.add(error);
        },
      );
      await Future<void>.delayed(const Duration(milliseconds: 700));
      expect(zoneErrors, isEmpty);
    });
  });

  group('candidateUrls', () {
    test('Aset GitHub: gh-proxy → xget → ghfast → tautan langsung resmi', () {
      const String asset =
          'https://github.com/o/r/releases/download/v1.5.0/ApexDrama-v1.5.0-arm64-v8a.apk';
      expect(UpdateDownloader.candidateUrls(asset), <String>[
        'https://gh-proxy.com/$asset',
        'https://xget.xi-xu.me/gh/o/r/releases/download/v1.5.0/ApexDrama-v1.5.0-arm64-v8a.apk',
        'https://ghfast.top/$asset',
        asset,
      ]);
    });

    test('Alamat non-GitHub tidak menyusun xget, hanya mempertahankan prefix relay dan tautan langsung', () {
      const String asset = 'https://example.com/ApexDrama.apk';
      expect(UpdateDownloader.candidateUrls(asset), <String>[
        'https://gh-proxy.com/$asset',
        'https://ghfast.top/$asset',
        asset,
      ]);
    });

    test('Kandidat dibuat menurut urutan speedtest, mirror yang tidak tercantum ditambahkan di ekor', () {
      const String asset =
          'https://github.com/o/r/releases/download/v1.5.0/ApexDrama-v1.5.0-arm64-v8a.apk';
      expect(
        UpdateDownloader.candidateUrls(asset, order: <String>['gh-proxy']),
        <String>[
          'https://gh-proxy.com/$asset',
          'https://xget.xi-xu.me/gh/o/r/releases/download/v1.5.0/ApexDrama-v1.5.0-arm64-v8a.apk',
          'https://ghfast.top/$asset',
          asset,
        ],
      );
    });
  });
}
