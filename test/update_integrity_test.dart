import 'dart:io';
import 'dart:typed_data';

import 'package:apexduanju/services/update_integrity.dart';
import 'package:apexduanju/services/update_manifest.dart';
import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter_test/flutter_test.dart';

void main() {
  const String owner = 'Sxuan-Coder';
  const String repo = 'open-apex-drama';
  const String version = '1.9.2';
  const String asset =
      'https://github.com/Sxuan-Coder/open-apex-drama/releases/download/v1.9.2/ApexDrama-v1.9.2-arm64-v8a.apk';

  String? allow(String url) => UpdateIntegrity.allowedDownloadUrl(
    url,
    owner: owner,
    repo: repo,
    version: version,
  );

  group('allowedDownloadUrl', () {
    test('Aset Release versi tersebut di repo ini dan halaman rilis diloloskan apa adanya', () {
      expect(allow(asset), asset);
      expect(
        allow('https://github.com/Sxuan-Coder/open-apex-drama/releases/tag/v1.9.2'),
        'https://github.com/Sxuan-Coder/open-apex-drama/releases/tag/v1.9.2',
      );
      expect(
        allow('https://github.com/Sxuan-Coder/open-apex-drama/releases/latest'),
        'https://github.com/Sxuan-Coder/open-apex-drama/releases/latest',
      );
      expect(
        allow('https://www.github.com/Sxuan-Coder/open-apex-drama/releases/latest'),
        'https://www.github.com/Sxuan-Coder/open-apex-drama/releases/latest',
      );
    });

    test('Non-https, host non-GitHub, membawa info user semuanya ditolak', () {
      expect(allow('http://$owner.github.com/x.apk'), isNull);
      expect(allow('https://gh-proxy.com/$asset'), isNull);
      expect(allow('https://github.com.evil.example/$asset'), isNull);
      expect(allow('https://github.com@evil.example/x.apk'), isNull);
      expect(allow('file:///C:/Windows/System32/calc.exe'), isNull);
      expect(allow('ms-msdt:x'), isNull);
      expect(allow('not a url'), isNull);
      expect(allow(''), isNull);
    });

    test('Repo lain, versi lain, branch Release lain tidak diloloskan', () {
      expect(
        allow('https://github.com/attacker/evil/releases/download/v1.9.2/x.apk'),
        isNull,
      );
      expect(
        allow('https://github.com/Sxuan-Coder/open-apex-drama/releases/download/v1.9.1/ApexDrama-v1.9.1-arm64-v8a.apk'),
        isNull,
      );
      expect(
        allow('https://github.com/Sxuan-Coder/open-apex-drama/archive/refs/tags/v1.9.2.zip'),
        isNull,
      );
      expect(
        allow('https://github.com/Sxuan-Coder/open-apex-drama/releases/tag/v1.9.1'),
        isNull,
      );
    });

    test('Nama aset dengan pemisah path atau .. tidak diloloskan', () {
      const String base =
          'https://github.com/Sxuan-Coder/open-apex-drama/releases/download/v1.9.2';
      expect(allow('$base/..%2F..%2Fx.apk'), isNull);
      expect(allow('$base/a/b.apk'), isNull);
      expect(allow('$base/..'), isNull);
      expect(allow('$base/'), isNull);
    });
  });

  group('isReleaseAsset', () {
    test('Hanya alamat di bawah /releases/download/ dihitung paket instalasi', () {
      expect(UpdateIntegrity.isReleaseAsset(asset), isTrue);
      expect(
        UpdateIntegrity.isReleaseAsset(
          'https://github.com/Sxuan-Coder/open-apex-drama/releases/tag/v1.9.2',
        ),
        isFalse,
      );
    });
  });

  group('parseDigest', () {
    const String hex =
        '89af5211e781c5bd478f4d44bd809ba214b07ee89e69947bc8cde7ad1de297ce';

    test('sha256:<hex> GitHub dikonversi ke heksadesimal huruf kecil', () {
      expect(UpdateIntegrity.parseDigest('sha256:$hex'), hex);
      expect(UpdateIntegrity.parseDigest('sha256:${hex.toUpperCase()}'), hex);
    });

    test('Hilang, algoritma tak cocok, panjang tak cocok semuanya dianggap tanpa digest', () {
      expect(UpdateIntegrity.parseDigest(null), isNull);
      expect(UpdateIntegrity.parseDigest(''), isNull);
      expect(UpdateIntegrity.parseDigest('sha512:$hex'), isNull);
      expect(UpdateIntegrity.parseDigest('sha256:abc'), isNull);
      expect(
        UpdateIntegrity.parseDigest('sha256:${hex.substring(1)}'),
        isNull,
      );
      expect(UpdateIntegrity.parseDigest(42), isNull);
    });
  });

  group('operatorOf', () {
    test('Tautan langsung resmi dan tiga mirror masing-masing dihitung satu penyedia, sisanya menurut hostname', () {
      expect(UpdateIntegrity.operatorOf(asset), 'official');
      expect(UpdateIntegrity.operatorOf('https://gh-proxy.com/$asset'), 'gh-proxy');
      expect(UpdateIntegrity.operatorOf('https://ghfast.top/$asset'), 'ghfast');
      expect(
        UpdateIntegrity.operatorOf(
          'https://xget.xi-xu.me/gh/Sxuan-Coder/open-apex-drama/releases/download/v1.9.2/ApexDrama-v1.9.2-arm64-v8a.apk',
        ),
        'xget',
      );
      expect(UpdateIntegrity.operatorOf('http://127.0.0.1:8080/a.apk'), '127.0.0.1');
      expect(UpdateIntegrity.operatorOf('http://localhost:8080/a.apk'), 'localhost');
    });
  });

  group('isSafeFileName', () {
    test('Nama aset rilis dan segmen nama halaman keduanya legal', () {
      expect(UpdateIntegrity.isSafeFileName('ApexDrama-v1.9.2-arm64-v8a.apk'), isTrue);
      expect(UpdateIntegrity.isSafeFileName('ApexDrama-1.9.1_ios_unsigned.ipa'), isTrue);
      expect(UpdateIntegrity.isSafeFileName('latest'), isTrue);
    });

    test('Pemisah path, .., file tersembunyi, karakter kontrol, terlalu panjang semuanya tidak legal', () {
      expect(UpdateIntegrity.isSafeFileName(''), isFalse);
      expect(UpdateIntegrity.isSafeFileName('..'), isFalse);
      expect(UpdateIntegrity.isSafeFileName('../x.apk'), isFalse);
      expect(UpdateIntegrity.isSafeFileName('a/b.apk'), isFalse);
      expect(UpdateIntegrity.isSafeFileName(r'a\b.apk'), isFalse);
      expect(UpdateIntegrity.isSafeFileName('.hidden.apk'), isFalse);
      expect(UpdateIntegrity.isSafeFileName('x.apk\u0000'), isFalse);
      expect(UpdateIntegrity.isSafeFileName('${'a' * 128}.apk'), isFalse);
    });
  });

  group('isExpectedAssetName', () {
    test('Tiap platform hanya mengenali penamaan konvensinya sendiri', () {
      expect(
        UpdateIntegrity.isExpectedAssetName(
          'ApexDrama-v1.9.2-arm64-v8a.apk',
          version: version,
          target: UpdateTarget.android,
        ),
        isTrue,
      );
      expect(
        UpdateIntegrity.isExpectedAssetName(
          'ApexDrama-v1.9.2-armeabi-v7a.apk',
          version: version,
          target: UpdateTarget.android,
        ),
        isTrue,
      );
      expect(
        UpdateIntegrity.isExpectedAssetName(
          'ApexDrama-1.9.2-windows-x64-setup.exe',
          version: version,
          target: UpdateTarget.windows,
        ),
        isTrue,
      );
      expect(
        UpdateIntegrity.isExpectedAssetName(
          'ApexDrama-1.9.2-windows-x64.zip',
          version: version,
          target: UpdateTarget.windows,
        ),
        isTrue,
      );
      expect(
        UpdateIntegrity.isExpectedAssetName(
          'ApexDrama-1.9.2-linux-x64.tar.gz',
          version: version,
          target: UpdateTarget.linux,
        ),
        isTrue,
      );
      expect(
        UpdateIntegrity.isExpectedAssetName(
          'ApexDrama-1.9.2-macos-universal.zip',
          version: version,
          target: UpdateTarget.macos,
        ),
        isTrue,
      );
      expect(
        UpdateIntegrity.isExpectedAssetName(
          'ApexDrama-1.9.2_ios_unsigned.ipa',
          version: version,
          target: UpdateTarget.ios,
        ),
        isTrue,
      );
      // APK tidak bisa menyamar sebagai paket iOS, dan sebaliknya.
      expect(
        UpdateIntegrity.isExpectedAssetName(
          'ApexDrama-v1.9.2-arm64-v8a.apk',
          version: version,
          target: UpdateTarget.ios,
        ),
        isFalse,
      );
      expect(
        UpdateIntegrity.isExpectedAssetName(
          'ApexDrama-1.9.2_ios_unsigned.ipa',
          version: version,
          target: UpdateTarget.android,
        ),
        isFalse,
      );
    });

    test('Platform tidak cocok, versi tidak cocok, script executable, nama halaman semuanya tidak dikenali', () {
      expect(
        UpdateIntegrity.isExpectedAssetName(
          'ApexDrama-v1.9.2-arm64-v8a.apk',
          version: version,
          target: UpdateTarget.windows,
        ),
        isFalse,
      );
      expect(
        UpdateIntegrity.isExpectedAssetName(
          'ApexDrama-1.9.2-macos-universal.zip',
          version: version,
          target: UpdateTarget.linux,
        ),
        isFalse,
      );
      // Windows and macOS both use .zip, can't rely on extension alone for mutual pass-through.
      expect(
        UpdateIntegrity.isExpectedAssetName(
          'ApexDrama-1.9.2-macos-universal.zip',
          version: version,
          target: UpdateTarget.windows,
        ),
        isFalse,
      );
      expect(
        UpdateIntegrity.isExpectedAssetName(
          'ApexDrama-1.9.2-windows-x64.zip',
          version: version,
          target: UpdateTarget.macos,
        ),
        isFalse,
      );
      expect(
        UpdateIntegrity.isExpectedAssetName(
          'ApexDrama-v1.9.1-arm64-v8a.apk',
          version: version,
          target: UpdateTarget.android,
        ),
        isFalse,
      );
      // 1.9.2 hanyalah prefix dari 1.9.20, tidak bisa lolos dengan tipu daya.
      expect(
        UpdateIntegrity.isExpectedAssetName(
          'ApexDrama-v1.9.20-arm64-v8a.apk',
          version: version,
          target: UpdateTarget.android,
        ),
        isFalse,
      );
      expect(
        UpdateIntegrity.isExpectedAssetName(
          'evil.bat',
          version: version,
          target: UpdateTarget.windows,
        ),
        isFalse,
      );
      expect(
        UpdateIntegrity.isExpectedAssetName(
          'ApexDrama-v1.9.2-arm64-v8a.apk.bat',
          version: version,
          target: UpdateTarget.android,
        ),
        isFalse,
      );
      expect(
        UpdateIntegrity.isExpectedAssetName(
          'latest',
          version: version,
          target: UpdateTarget.android,
        ),
        isFalse,
      );
    });
  });

  group('sha256File', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('update_integrity_');
    });

    tearDown(() async {
      if (tempDir.existsSync()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('Konsisten dengan vektor standar', () async {
      final File file = File('${tempDir.path}${Platform.pathSeparator}abc')
        ..writeAsStringSync('abc');
      expect(
        await UpdateIntegrity.sha256File(file.path),
        'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
      );
    });

    test('Hasil hitung tersegmentasi file besar konsisten dengan hitung sekali jalan', () async {
      final Uint8List bytes = Uint8List(3 * 1024 * 1024 + 17);
      for (int i = 0; i < bytes.length; i++) {
        bytes[i] = i & 0xFF;
      }
      final File file = File('${tempDir.path}${Platform.pathSeparator}big')
        ..writeAsBytesSync(bytes);
      expect(
        await UpdateIntegrity.sha256File(file.path),
        crypto.sha256.convert(bytes).toString(),
      );
    });
  });

  group('IntegrityGate', () {
    const String expected =
        'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';

    test('Ada digest terpercaya: cocok tersimpan, tidak cocok langsung dibatalkan', () {
      final IntegrityGate gate = IntegrityGate(expected);
      final ({String? promote, bool keep}) ok = gate.offer(
        operator: 'gh-proxy',
        partPath: 'p0',
        sha256: expected,
      );
      expect(ok.promote, 'p0');
      expect(ok.keep, isFalse);

      final IntegrityGate other = IntegrityGate(expected);
      final ({String? promote, bool keep}) bad = other.offer(
        operator: 'xget',
        partPath: 'p1',
        sha256: 'bb',
      );
      expect(bad.promote, isNull);
      expect(bad.keep, isFalse);
      expect(other.canStillSucceed(<String>['official']), isTrue);
      expect(other.canStillSucceed(<String>[]), isFalse);
    });

    test('Tanpa digest terpercaya: yang datang dulu ditahan dulu, datang lagi dari penyedia sama tidak dihitung', () {
      final IntegrityGate gate = IntegrityGate(null);
      final ({String? promote, bool keep}) first = gate.offer(
        operator: 'gh-proxy',
        partPath: 'p0',
        sha256: 'aa',
      );
      expect(first.promote, isNull);
      expect(first.keep, isTrue);
      expect(gate.canStillSucceed(<String>['official']), isTrue);

      final ({String? promote, bool keep}) again = gate.offer(
        operator: 'gh-proxy',
        partPath: 'p0b',
        sha256: 'aa',
      );
      expect(again.promote, isNull);
      expect(again.keep, isFalse);
      // Sisanya semua kandidat berasal dari satu sumber yang sama: tidak bisa mencapai dua sumber.
      expect(gate.canStillSucceed(<String>['gh-proxy']), isFalse);
    });

    test('Tanpa digest terpercaya: baru mengadopsi yang datang dulu bila byte penyedia lain konsisten', () {
      final IntegrityGate gate = IntegrityGate(null);
      gate.offer(operator: 'xget', partPath: 'p0', sha256: 'aa');
      final ({String? promote, bool keep}) second = gate.offer(
        operator: 'ghfast',
        partPath: 'p1',
        sha256: 'aa',
      );
      expect(second.promote, 'p0');
      expect(second.keep, isFalse);
      // Keputusan hanya dikeluarkan sekali: setelah itu, semua kandidat yang masuk akan dibatalkan.
      final ({String? promote, bool keep}) late = gate.offer(
        operator: 'official',
        partPath: 'p2',
        sha256: 'bb',
      );
      expect(late.promote, isNull);
      expect(late.keep, isFalse);
    });

    test('Tanpa digest terpercaya: dua penyedia tidak cocok terus menunggu penyedia ketiga memutuskan', () {
      final IntegrityGate gate = IntegrityGate(null);
      gate.offer(operator: 'xget', partPath: 'p0', sha256: 'aa');
      final ({String? promote, bool keep}) odd = gate.offer(
        operator: 'ghfast',
        partPath: 'p1',
        sha256: 'bb',
      );
      expect(odd.promote, isNull);
      expect(odd.keep, isTrue);
      expect(gate.leftovers, unorderedEquals(<String>['p0', 'p1']));
      expect(gate.canStillSucceed(<String>[]), isFalse);

      final ({String? promote, bool keep}) arbiter = gate.offer(
        operator: 'official',
        partPath: 'p2',
        sha256: 'bb',
      );
      expect(arbiter.promote, 'p1');
      expect(arbiter.keep, isFalse);
    });
  });
}
