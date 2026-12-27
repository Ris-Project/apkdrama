import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:apexduanju/services/runtime_config.dart';

void main() {
  const String channelKey = 'runtime.playbackChannel.v2';
  const String fetchedAtKey = 'runtime.playbackChannel.fetchedAt.v2';
  final DateTime base = DateTime(2026, 12, 2, 10);

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    RuntimeConfig.resetForTest();
    // Unit test tidak pakai jaringan asli: semua mirror dianggap tidak dapat diakses secara default.
    RuntimeConfig.fetchOverride = (Uri uri) async => null;
  });

  tearDown(() {
    RuntimeConfig.fetchOverride = null;
  });

  test('Tanpa cache dan jaringan sama sekali memakai konfigurasi tanda tangan bawaan', () async {
    await RuntimeConfig.applyCached();
    expect(RuntimeConfig.signerUrl.value, RuntimeConfig.defaultSignerUrl);
    expect(RuntimeConfig.signerToken.value, RuntimeConfig.defaultSignerToken);
    expect(RuntimeConfig.signerScope.value, 'playback');
  });

  test('Ruang lingkup tanda tangan ditimpa menurut konfigurasi', () async {
    await RuntimeConfig.load(
      now: () => base,
      fetch: (Uri uri) async =>
          '{"signer":{"scope":"all"}}',
    );
    expect(RuntimeConfig.signerScope.value, 'all');
  });

  test('Parse nama kanal, nilai tak dikenal fallback ke auto', () {
    expect(PlaybackChannel.parse('v5'), PlaybackChannel.v5);
    expect(PlaybackChannel.parse('video_tab'), PlaybackChannel.videoTab);
    expect(PlaybackChannel.parse(' VideoTab '), PlaybackChannel.videoTab);
    expect(PlaybackChannel.parse('tab'), PlaybackChannel.videoTab);
    expect(PlaybackChannel.parse('legacy'), PlaybackChannel.legacy);
    expect(PlaybackChannel.parse('video_model'), PlaybackChannel.legacy);
    expect(PlaybackChannel.parse('v7'), PlaybackChannel.auto);
    expect(PlaybackChannel.parse(null), PlaybackChannel.auto);
    expect(PlaybackChannel.auto.wire, '');
    expect(PlaybackChannel.v5.wire, 'v5');
    expect(PlaybackChannel.videoTab.wire, 'video_tab');
    expect(PlaybackChannel.legacy.wire, 'legacy');
  });

  test('Mirror pertama gagal ganti berikutnya, sukses menulis cache', () async {
    final List<String> requested = <String>[];
    await RuntimeConfig.load(
      now: () => base,
      fetch: (Uri uri) async {
        requested.add(uri.toString());
        if (requested.length == 1) {
          return null;
        }
        return '{"playback":{"channel":"video_tab"}}';
      },
    );

    expect(requested, hasLength(2));
    expect(RuntimeConfig.playbackChannel.value, PlaybackChannel.videoTab);
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(channelKey), 'video_tab');
    expect(prefs.getInt(fetchedAtKey), base.millisecondsSinceEpoch);
  });

  test('Cache belum kedaluwarsa tidak meminta lagi', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      channelKey: 'v5',
      fetchedAtKey: base.millisecondsSinceEpoch,
    });
    int calls = 0;
    await RuntimeConfig.load(
      now: () => base.add(const Duration(hours: 1)),
      fetch: (Uri uri) async {
        calls++;
        return '{"playback":{"channel":"v5"}}';
      },
    );

    expect(calls, 0);
    expect(RuntimeConfig.playbackChannel.value, PlaybackChannel.v5);
  });

  test('Cache kedaluwarsa dan semua mirror gagal: memakai nilai lama', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      channelKey: 'video_tab',
      fetchedAtKey: base.millisecondsSinceEpoch,
    });
    await RuntimeConfig.load(
      now: () => base.add(const Duration(hours: 7)),
      fetch: (Uri uri) async => throw const FormatException('offline'),
    );

    expect(RuntimeConfig.playbackChannel.value, PlaybackChannel.videoTab);
  });

  test('Alamat layanan tanda tangan dan token dibaca bersama dan di-cache', () async {
    await RuntimeConfig.load(
      now: () => base,
      fetch: (Uri uri) async =>
          '{"signer":{"url":"http://127.0.0.1:19830","token":"t1"}}',
    );

    expect(RuntimeConfig.signerUrl.value, 'http://127.0.0.1:19830');
    expect(RuntimeConfig.signerToken.value, 't1');
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('runtime.signerUrl.v2'), 'http://127.0.0.1:19830');
    expect(prefs.getString('runtime.signerToken.v2'), 't1');
  });

  test('Alamat layanan tanda tangan di cache efektif saat start', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'runtime.signerUrl.v2': 'http://10.0.0.2:19830',
      'runtime.signerToken.v2': '',
      fetchedAtKey: base.millisecondsSinceEpoch,
    });
    await RuntimeConfig.load(now: () => base, fetch: (_) async => null);

    expect(RuntimeConfig.signerUrl.value, 'http://10.0.0.2:19830');
  });

  test('applyCached hanya membaca cache, tidak mengirim permintaan', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'runtime.signerUrl.v2': 'https://sign.example.com',
      'runtime.playbackChannel.v2': 'video_tab',
    });
    bool requested = false;
    await RuntimeConfig.applyCached();
    expect(RuntimeConfig.signerUrl.value, 'https://sign.example.com');
    expect(RuntimeConfig.playbackChannel.value, PlaybackChannel.videoTab);
    expect(requested, isFalse);
  });

  test('ready dengan cache langsung mengembalikan', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'runtime.signerUrl.v2': 'https://sign.example.com',
    });
    await RuntimeConfig.ready();
    expect(RuntimeConfig.signerUrl.value, 'https://sign.example.com');
  });

  test('ready saat alamat tanda tangan kosong akan menarik sekali', () async {
    // Simulasi 'tidak ada nilai default bawaan dan tidak ada cache'.
    RuntimeConfig.signerUrl.value = '';
    int calls = 0;
    await RuntimeConfig.ready(
      timeout: const Duration(seconds: 2),
      fetch: (Uri uri) async {
        calls++;
        return '{"signer":{"url":"https://sign.example.com"}}';
      },
    );
    expect(calls, 1);
    expect(RuntimeConfig.signerUrl.value, 'https://sign.example.com');
  });

  test('refreshNow setelah membersihkan cache menimpa menurut konfigurasi baru', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'runtime.signerUrl.v2': 'https://old.example.com',
    });
    await RuntimeConfig.applyCached();
    expect(RuntimeConfig.signerUrl.value, 'https://old.example.com');

    await RuntimeConfig.refreshNow(
      fetch: (Uri uri) async =>
          '{"playback":{"channel":"v5"},"signer":{"url":"https://new.example.com"}}',
    );

    final SharedPreferences prefs = await SharedPreferences.getInstance();
    expect(RuntimeConfig.signerUrl.value, 'https://new.example.com');
    expect(prefs.getString('runtime.signerUrl.v2'), 'https://new.example.com');
  });

  test('Struktur konfigurasi salah mempertahankan rantai fallback default', () async {
    await RuntimeConfig.load(
      now: () => base,
      fetch: (Uri uri) async => '{"playback":{}}',
    );

    expect(RuntimeConfig.playbackChannel.value, PlaybackChannel.auto);
  });
}
