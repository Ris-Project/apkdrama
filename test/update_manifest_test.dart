import 'dart:convert';
import 'dart:io';

import 'package:apexduanju/services/update_manifest.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('UpdateManifest.latest', () {
    test('Memilih entri legal dengan nomor versi terbesar', () {
      final UpdateManifestEntry? entry = UpdateManifest.latest(
        <String, dynamic>{
          '1.4.0': <String, dynamic>{'date': '2026-11-17', 'notes': 'old'},
          '1.10.0': <String, dynamic>{'date': '2026-12-01', 'notes': 'new'},
          '1.9.9': <String, dynamic>{'date': '2026-11-20', 'notes': 'mid'},
          'bad': <String, dynamic>{'notes': 'ignored'},
        },
      );
      expect(entry?.version, '1.10.0');
      expect(entry?.notes, 'new');
      expect(entry?.publishedAt, DateTime(2026, 12, 1));
    });

    test('Entri tanpa notes atau struktur salah diabaikan', () {
      final UpdateManifestEntry? entry = UpdateManifest.latest(
        <String, dynamic>{
          '1.5.0': <String, dynamic>{'notes': 'ok'},
          '1.6.0': <String, dynamic>{'notes': '  '},
          '1.7.0': 'not-a-map',
        },
      );
      expect(entry?.version, '1.5.0');
    });

    test('Tanpa entri legal mengembalikan null', () {
      expect(UpdateManifest.latest(<String, dynamic>{}), isNull);
      expect(
        UpdateManifest.latest(<String, dynamic>{'bad': <String, dynamic>{}}),
        isNull,
      );
    });

    test('Sub-objek prerelease tidak ikut pemilihan manifest stabil', () {
      final UpdateManifestEntry? entry = UpdateManifest.latest(
        <String, dynamic>{
          '1.7.0': <String, dynamic>{'notes': 'stable'},
          'prerelease': <String, dynamic>{
            '1.8.1': <String, dynamic>{'notes': 'pre'},
          },
        },
      );
      expect(entry?.version, '1.7.0');
    });

    test('Manifest yang hanya punya sub-objek prerelease mengembalikan null', () {
      expect(
        UpdateManifest.latest(<String, dynamic>{
          'prerelease': <String, dynamic>{
            '1.8.1': <String, dynamic>{'notes': 'pre'},
          },
        }),
        isNull,
      );
    });

    test('Pemetaan downloads dibaca menurut platform', () {
      final UpdateManifestEntry? entry = UpdateManifest.latest(
        <String, dynamic>{
          '1.5.0': <String, dynamic>{
            'notes': 'x',
            'downloads': <String, dynamic>{
              'windows-x64': 'https://example.com/setup.exe',
              'linux-x64': 'https://example.com/linux.tar.gz',
            },
          },
        },
      );
      expect(
        entry?.downloadFor(target: UpdateTarget.windows),
        'https://example.com/setup.exe',
      );
      expect(
        entry?.downloadFor(target: UpdateTarget.linux),
        'https://example.com/linux.tar.gz',
      );
      expect(entry?.downloadFor(target: UpdateTarget.android), isNull);
      expect(entry?.downloadFor(target: UpdateTarget.macos), isNull);
      expect(entry?.downloadFor(target: UpdateTarget.ios), isNull);
    });
  });

  group('UpdateManifest.isNewerVersion', () {
    test('Membandingkan angka per segmen, segmen kurang dilengkapi 0', () {
      expect(UpdateManifest.isNewerVersion('1.10.0', '1.9.9'), isTrue);
      expect(UpdateManifest.isNewerVersion('1.0.1', '1.0'), isTrue);
      expect(UpdateManifest.isNewerVersion('1.0', '1.0.0'), isFalse);
      expect(UpdateManifest.isNewerVersion('1.0.0', '1.0.0'), isFalse);
      expect(UpdateManifest.isNewerVersion('0.9.9', '1.0.0'), isFalse);
    });
  });

  group('UpdateManifest.assetUrl', () {
    String urlFor(UpdateTarget target) => UpdateManifest.assetUrl(
      owner: 'o',
      repo: 'r',
      version: '1.5.1',
      target: target,
    );

    test('Windows memakai setup.exe, Android memakai APK arm64', () {
      expect(
        urlFor(UpdateTarget.windows),
        'https://github.com/o/r/releases/download/v1.5.1/'
        'ApexDrama-1.5.1-windows-x64-setup.exe',
      );
      expect(
        urlFor(UpdateTarget.android),
        'https://github.com/o/r/releases/download/v1.5.1/'
        'ApexDrama-v1.5.1-arm64-v8a.apk',
      );
    });

    test('macOS memakai universal zip, tanpa prefix v', () {
      expect(
        urlFor(UpdateTarget.macos),
        'https://github.com/o/r/releases/download/v1.5.1/'
        'ApexDrama-1.5.1-macos-universal.zip',
      );
    });

    test('Linux memakai linux-x64.tar.gz, tanpa prefix v', () {
      expect(
        urlFor(UpdateTarget.linux),
        'https://github.com/o/r/releases/download/v1.5.1/'
        'ApexDrama-1.5.1-linux-x64.tar.gz',
      );
    });

    test('iOS memakai IPA tanpa tanda tangan, versi disambung underscore, tanpa prefix v', () {
      expect(
        urlFor(UpdateTarget.ios),
        'https://github.com/o/r/releases/download/v1.5.1/'
        'ApexDrama-1.5.1_ios_unsigned.ipa',
      );
    });

    test('Android menyusun APK arsitektur sesuai saat ABI ditentukan', () {
      expect(
        UpdateManifest.assetUrl(
          owner: 'o',
          repo: 'r',
          version: '1.5.1',
          target: UpdateTarget.android,
          androidAbi: 'armeabi-v7a',
        ),
        'https://github.com/o/r/releases/download/v1.5.1/'
        'ApexDrama-v1.5.1-armeabi-v7a.apk',
      );
    });
  });

  group('UpdateTarget.current', () {
    test('Mengambil target menurut platform, non-desktop non-mobile fallback Android', () {
      expect(
        UpdateTarget.current(
          isWindows: true,
          isMacos: false,
          isLinux: false,
          isIos: false,
        ),
        UpdateTarget.windows,
      );
      expect(
        UpdateTarget.current(
          isWindows: false,
          isMacos: true,
          isLinux: false,
          isIos: false,
        ),
        UpdateTarget.macos,
      );
      expect(
        UpdateTarget.current(
          isWindows: false,
          isMacos: false,
          isLinux: true,
          isIos: false,
        ),
        UpdateTarget.linux,
      );
      expect(
        UpdateTarget.current(
          isWindows: false,
          isMacos: false,
          isLinux: false,
          isIos: true,
        ),
        UpdateTarget.ios,
      );
      expect(
        UpdateTarget.current(
          isWindows: false,
          isMacos: false,
          isLinux: false,
          isIos: false,
        ),
        UpdateTarget.android,
      );
    });
  });

  test('Daftar mirror memuat dua node xget dan jsDelivr', () {
    final List<String> urls = UpdateManifest.urls(owner: 'o', repo: 'r');
    expect(urls.first, 'https://xget.xi-xu.me/gh/o/r/raw/master/updates.json');
    expect(
      urls,
      contains('https://cdn.jsdelivr.net/gh/o/r@master/updates.json'),
    );
    expect(
      urls,
      contains('https://fastly.jsdelivr.net/gh/o/r@master/updates.json'),
    );
    expect(
      urls,
      contains('https://raw.githubusercontent.com/o/r/master/updates.json'),
    );
  });

  test('updates.json repo bisa di-parse mendapat versi terbaru', () {
    final Map<String, dynamic> json = jsonDecode(
      File('updates.json').readAsStringSync(),
    ) as Map<String, dynamic>;
    final UpdateManifestEntry? entry = UpdateManifest.latest(json);
    expect(entry, isNotNull);
    expect(entry!.notes, isNotEmpty);
  });
}
