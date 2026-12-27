import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:openhongguo/openhongguo.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:apexduanju/data/mappers.dart';
import 'package:apexduanju/data/remote/openhongguo_service.dart';
import 'package:apexduanju/data/repository/sdk_repositories.dart';
import 'package:apexduanju/models/playback.dart';

/// Hanya mengimplementasikan resolve pemutar yang akan dipanggil repository, API lain dianggap tidak pernah dipanggil.
class _StubClient implements OpenhongguoClient {
  _StubClient(this._steps);

  /// Apa yang dikembalikan setiap kali penguraian; setelah habis, ulangi yang terakhir.
  final List<Future<PlaybackResult> Function()> _steps;
  int resolveCalls = 0;
  bool released = false;

  @override
  Future<PlaybackResult> resolvePlayback(String episodeId, {String channel = ''}) {
    final int index = resolveCalls.clamp(0, _steps.length - 1);
    resolveCalls++;
    return _steps[index]();
  }

  @override
  Future<void> release() async {
    released = true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

class _StubService implements OpenhongguoService {
  _StubService(this.stub);

  final _StubClient stub;

  @override
  Future<OpenhongguoClient> client() async => stub;

  @override
  Future<void> resetDevice() async {}

  @override
  Future<void> release() async {}
}

/// Satu stream 720p yang bisa didekode (diberikan dalam bentuk "langkah", memudahkan resolve berulang secara script).
Future<PlaybackResult> Function() _playable(String url) =>
    () async => PlaybackResult(
      playback: Playback(
        episodeId: '',
        streams: <VideoStream>[
          VideoStream(definition: '720p', url: url, height: 720),
        ],
      ),
    );

/// Semua tingkat kualitas adalah bytevc2: alamat valid tapi tidak bisa didekode.
Future<PlaybackResult> _bytevc2() async => PlaybackResult(
  playback: Playback(
    episodeId: '',
    streams: <VideoStream>[
      VideoStream(
        definition: '720p',
        url: 'https://cdn.example/bad.m3u8',
        height: 720,
        codec: 'bytevc2',
      ),
    ],
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  /// Masukkan rotator nyata, tapi ganti pembuatan dan pendaftaran dengan ganda.
  ({DeviceRotation rotation, List<_StubClient> created}) rotation({
    required List<Future<PlaybackResult> Function()> steps,
    bool verifyPasses = true,
    Directory? root,
    DateTime Function()? now,
  }) {
    final List<_StubClient> created = <_StubClient>[];
    final DeviceRotation rotation = DeviceRotation(
      currentClient: () async =>
          _StubClient(<Future<PlaybackResult> Function()>[_bytevc2]),
      adopt: (OpenhongguoClient client) {},
      now: now ?? DateTime.now,
      rootDirectory: () async =>
          root ?? Directory.systemTemp.createTempSync('apex-rotation-test-'),
      create: (ClientOptions options) async {
        final _StubClient client = _StubClient(
          verifyPasses ? steps : <Future<PlaybackResult> Function()>[_bytevc2],
        );
        created.add(client);
        return client;
      },
      remember: (String name) async {},
    );
    return (rotation: rotation, created: created);
  }

  SdkPlaybackRepository repo(_StubClient client, {DeviceRotation? rotation}) {
    return SdkPlaybackRepository(
      service: _StubService(client),
      resolveBackoff: const <Duration>[],
      rotation: rotation,
    );
  }

  group('Stream buruk tidak masuk cache', () {
    test('Hasil seluruhnya tak terdekode meminta ulang server pada setiap resolve', () async {
      final _StubClient client = _StubClient(
        <Future<PlaybackResult> Function()>[_bytevc2],
      );
      final SdkPlaybackRepository r = repo(client);

      await r.resolve('ep1');
      await r.resolve('ep1');

      expect(client.resolveCalls, 2);
    });

    test('Hasil yang bisa didekode tetap hanya meminta sekali', () async {
      final _StubClient client = _StubClient(
        <Future<PlaybackResult> Function()>[_playable('https://cdn.example/a')],
      );
      final SdkPlaybackRepository r = repo(client);

      await r.resolve('ep1');
      await r.resolve('ep1');

      expect(client.resolveCalls, 1);
    });

    test('Entri cache melewati batas atas: yang terlama ditulis dihapus lebih dulu', () async {
      final _StubClient client = _StubClient(
        <Future<PlaybackResult> Function()>[_playable('https://cdn.example/a')],
      );
      final SdkPlaybackRepository r = repo(client);
      for (int i = 0; i < 129; i++) {
        await r.resolve('ep$i');
      }
      expect(client.resolveCalls, 129);

      // Episode 0 telah ditinggalkan, perlu diminta ulang; yang baru ditulis masih di cache.
      await r.resolve('ep0');
      expect(client.resolveCalls, 130);
      await r.resolve('ep128');
      expect(client.resolveCalls, 130);
    });
  });

  group('Pemulihan resolve alamat resolveForPlayback', () {
    test('Ronde pertama langsung mendapat stream yang bisa didekode, tanpa permintaan ekstra', () async {
      final _StubClient client = _StubClient(
        <Future<PlaybackResult> Function()>[_playable('https://cdn.example/a')],
      );
      final ({DeviceRotation rotation, List<_StubClient> created}) rot =
          rotation(steps: <Future<PlaybackResult> Function()>[]);
      final SdkPlaybackRepository r = repo(client, rotation: rot.rotation);

      final PlaybackBundle bundle = await r.resolveForPlayback('ep1');

      expect(bundle.hasPlayableStream, isTrue);
      expect(client.resolveCalls, 1);
      expect(rot.created, isEmpty);
    });

    test('Semua stream buruk: re-resolve di tempat sekali, ronde kedua dapat stream yang bisa didekode langsung memakainya', () async {
      final _StubClient client = _StubClient(
        <Future<PlaybackResult> Function()>[
          _bytevc2,
          _playable('https://cdn.example/ok'),
        ],
      );
      final ({DeviceRotation rotation, List<_StubClient> created}) rot =
          rotation(steps: <Future<PlaybackResult> Function()>[]);
      final SdkPlaybackRepository r = repo(client, rotation: rot.rotation);

      final PlaybackBundle bundle = await r.resolveForPlayback('ep1');

      expect(client.resolveCalls, 2);
      expect(bundle.hasPlayableStream, isTrue);
      expect(bundle.streams.first.url, 'https://cdn.example/ok');
      // Fallback pergantian perangkat tidak pernah dipakai.
      expect(rot.created, isEmpty);
    });

    test('Re-resolve tetap stream buruk: ganti perangkat baru, sukses menulis cache', () async {
      final _StubClient client = _StubClient(
        <Future<PlaybackResult> Function()>[_bytevc2],
      );
      final ({DeviceRotation rotation, List<_StubClient> created}) rot =
          rotation(
            steps: <Future<PlaybackResult> Function()>[
              _playable('https://cdn.example/fresh'),
            ],
          );
      final SdkPlaybackRepository r = repo(client, rotation: rot.rotation);

      final PlaybackBundle bundle = await r.resolveForPlayback('ep1');

      expect(client.resolveCalls, 2);
      expect(rot.created, hasLength(2)); // Verifikasi satu unit + satu unit dibangun ulang saat penyerangan dengan konfigurasi standar
      expect(bundle.streams.first.url, 'https://cdn.example/fresh');

      // Hasil pemulihan sudah masuk cache: tidak lagi request saat ditonton ulang.
      final PlaybackBundle again = await r.resolve('ep1');
      expect(again, same(bundle));
      expect(client.resolveCalls, 2);
    });

    test('Ganti perangkat pun tetap tak mendapat stream yang bisa didekode: menyerahkan hasil terakhir, tanpa melempar error', () async {
      final _StubClient client = _StubClient(
        <Future<PlaybackResult> Function()>[_bytevc2],
      );
      final ({DeviceRotation rotation, List<_StubClient> created}) rot =
          rotation(
            steps: <Future<PlaybackResult> Function()>[_bytevc2],
            verifyPasses: false,
          );
      final SdkPlaybackRepository r = repo(client, rotation: rot.rotation);

      final PlaybackBundle bundle = await r.resolveForPlayback('ep1');

      expect(bundle.allUndecodable, isTrue);
      // Stream buruk tetap tidak masuk cache, kesempatan pemulihan ada saat diputar lagi.
      await r.resolveForPlayback('ep1');
      expect(client.resolveCalls, 4);
    });

    test('Memutar episode yang sama secara paralel hanya melewati satu ronde pemulihan', () async {
      final Completer<void> gate = Completer<void>();
      final _StubClient client = _StubClient(
        <Future<PlaybackResult> Function()>[
          () async {
            await gate.future;
            return _bytevc2();
          },
          _playable('https://cdn.example/ok'),
        ],
      );
      final ({DeviceRotation rotation, List<_StubClient> created}) rot =
          rotation(steps: <Future<PlaybackResult> Function()>[]);
      final SdkPlaybackRepository r = repo(client, rotation: rot.rotation);

      final Future<PlaybackBundle> first = r.resolveForPlayback('ep1');
      final Future<PlaybackBundle> second = r.resolveForPlayback('ep1');
      gate.complete();
      final List<PlaybackBundle> results = await Future.wait(
        <Future<PlaybackBundle>>[first, second],
      );

      expect(client.resolveCalls, 2);
      expect(results.first.streams.first.url, results.last.streams.first.url);
    });
  });

  group('DeviceRotation', () {
    test('Mengambil alih hanya bila ada manfaat; saat verifikasi gagal tidak mengambil alih dan tidak menyisakan profil sementara', () async {
      final Directory root = Directory.systemTemp.createTempSync('apex-rot-');
      addTearDown(() async {
        if (await root.exists()) {
          await root.delete(recursive: true);
        }
      });
      OpenhongguoClient? adopted;
      final DeviceRotation rot = DeviceRotation(
        currentClient: () async =>
            _StubClient(<Future<PlaybackResult> Function()>[_bytevc2]),
        adopt: (OpenhongguoClient client) => adopted = client,
        rootDirectory: () async => root,
        create: (ClientOptions options) async =>
            _StubClient(<Future<PlaybackResult> Function()>[_bytevc2]),
        remember: (String name) async {},
      );

      final PlaybackBundle? result = await rot.rotate<PlaybackBundle>((
        OpenhongguoClient client,
      ) async {
        final PlaybackBundle bundle = bundleFrom(
          await client.resolvePlayback('ep1'),
        );
        return bundle.hasPlayableStream ? bundle : null;
      });

      expect(result, isNull);
      expect(adopted, isNull);
      expect(await root.list().toList(), isEmpty);
    });

    test('Selama cooldown tidak memulai ronde rotasi kedua', () async {
      DateTime now = DateTime.fromMillisecondsSinceEpoch(1700000000000);
      final Directory root = Directory.systemTemp.createTempSync('apex-rot-');
      addTearDown(() async {
        if (await root.exists()) {
          await root.delete(recursive: true);
        }
      });
      int created = 0;
      final DeviceRotation rot = DeviceRotation(
        currentClient: () async =>
            _StubClient(<Future<PlaybackResult> Function()>[_bytevc2]),
        adopt: (OpenhongguoClient client) {},
        now: () => now,
        rootDirectory: () async => root,
        create: (ClientOptions options) async {
          created++;
          return _StubClient(<Future<PlaybackResult> Function()>[_bytevc2]);
        },
        remember: (String name) async {},
      );

      Future<PlaybackBundle?> attempt() =>
          rot.rotate<PlaybackBundle>((OpenhongguoClient client) async {
            return bundleFrom(await client.resolvePlayback('ep1'));
          });

      // Setiap putaran rotasi berhasil akan mendaftarkan dua: verifikasi satu, saat takeover bangun ulang satu dengan konfigurasi standar.
      await attempt();
      expect(created, 2);
      await attempt();
      expect(created, 2, reason: 'Selama cooldown tidak boleh mendaftarkan perangkat baru lagi');

      now = now.add(DeviceRotation.cooldown + const Duration(seconds: 1));
      await attempt();
      expect(created, 4);
    });
  });
}
