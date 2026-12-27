import 'dart:io';

import 'package:apexduanju/data/mock_data.dart';
import 'package:apexduanju/data/repository/mock_repositories.dart';
import 'package:apexduanju/player/player_environment.dart';
import 'package:apexduanju/player/video_output.dart';
import 'package:apexduanju/providers/data_providers.dart';
import 'package:apexduanju/screens/player_screen.dart';
import 'package:apexduanju/screens/watch_feed_screen.dart';
import 'package:apexduanju/services/diagnostic_log.dart';
import 'package:apexduanju/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_clock.dart';
import 'support/fake_platform_player.dart';

/// Instrumentasi diagnostik pemutaran: event hanya membawa nama tetap dan nilai yang sudah diklasifikasi.
///
/// Menggerakkan stream event nyata dengan pemutar palsu, memverifikasi snapshot buffer / error / ukuran / progres tercatat,
/// Dan tautan serta kredensial dalam error asli tidak akan masuk laporan yang bisa diekspor.
class _DiagnosticFake extends FakePlatformPlayer {
  void emitBuffering(bool buffering) {
    bufferingController.add(buffering);
  }

  void emitBuffer(Duration buffer) {
    state = state.copyWith(buffer: buffer);
    bufferController.add(buffer);
  }

  void emitError(String message) {
    errorController.add(message);
  }

  void emitLog(String level, String text) {
    logController.add(PlayerLog(prefix: 'test', level: level, text: text));
  }
}

/// Log yang hanya tinggal di memori: widget test berjalan di FakeAsync, file IO nyata akan menggantung.
/// Event tetap melewati jalur validasi record yang nyata.
class _MemoryLog extends DiagnosticLog {
  _MemoryLog(DateTime Function() now) : super(now: now);

  final List<(String, Map<String, Object>)> events =
      <(String, Map<String, Object>)>[];

  @override
  void record(String event, [Map<String, Object> fields = const {}]) {
    events.add((event, fields));
  }

  bool has(String event) =>
      events.any(((String, Map<String, Object>) e) => e.$1 == event);

  Map<String, Object>? fieldsOf(String event) => events
      .where(((String, Map<String, Object>) e) => e.$1 == event)
      .firstOrNull
      ?.$2;
}

void main() {
  late Directory directory;
  late DiagnosticLog log;
  late FakeClock clock;
  late List<_DiagnosticFake> created;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('apex_player_diag');
    clock = FakeClock();
    created = <_DiagnosticFake>[];
    SharedPreferences.setMockInitialValues(<String, Object>{});
    log = DiagnosticLog(directory: () async => directory, now: clock.now);
    addTearDown(() async {
      await log.flush();
      await directory.delete(recursive: true);
    });
  });

  PlayerEnvironment environment() => PlayerEnvironment(
    now: clock.now,
    diagnostics: log,
    platformPlayerFactory: () {
      final _DiagnosticFake player = _DiagnosticFake();
      created.add(player);
      return player;
    },
  );

  Future<String> report() => log.buildReport(
    appVersion: '1.6.1+161',
    platform: 'android',
    osVersion: 'Android 16',
  );

  PlayerBundle create(
    PlayerEnvironment env, {
    PlayerRole role = PlayerRole.main,
  }) {
    return env.createPlayer(
      videoOutputConfiguration(VideoOutputMode.texture),
      role: role,
      outputMode: VideoOutputMode.texture,
    );
  }

  test('records buffering, video size and classified errors only', () async {
    final PlayerBundle bundle = create(environment());
    final _DiagnosticFake player = created.single;

    player.emitBuffering(true);
    player.emitVideoSize(1080, 1920);
    player.emitError(
      'Failed to open https://cdn.example.com/secret.m3u8?token=abc123',
    );
    player.emitLog(
      'error',
      'hevc: Could not decode: https://cdn.example.com/x',
    );
    player.emitLog('info', 'this is not an error');
    await Future<void>.delayed(Duration.zero);

    final int number = bundle.probe!.number;
    final String text = await report();
    expect(
      text,
      contains('player_created player=$number entry=playerScreen role=main'),
    );
    expect(text, contains('player_buffering player=$number'));
    expect(text, contains('buffering=true'));
    expect(text, contains('width=1080 height=1920'));
    expect(text, contains('player_error player=$number'));
    expect(text, contains('kind=open'));
    expect(text, contains('player_log_error player=$number'));
    expect(text, contains('kind=decode'));
    expect(text, isNot(contains('not an error')));
    expect(text, isNot(contains('cdn.example.com')));
    expect(text, isNot(contains('token')));
    expect(text, isNot(contains('secret.m3u8')));
    bundle.probe?.release();
  });

  test(
    'classifies auth and network errors without storing the message',
    () async {
      final PlayerBundle bundle = create(environment());
      final _DiagnosticFake player = created.single;
      final int number = bundle.probe!.number;

      player.emitError('HTTP 403 Forbidden https://a.example/1.m3u8');
      clock.advance(const Duration(seconds: 20));
      player.emitError('connection timed out after 10s: 1.2.3.4:443');
      clock.advance(const Duration(seconds: 20));
      player.emitLog('error', 'ao/alsa: could not open device');
      await Future<void>.delayed(Duration.zero);

      final String text = await report();
      expect(text, contains('player_error player=$number'));
      expect(text, contains('kind=auth'));
      expect(text, contains('kind=network'));
      expect(text, contains('player_log_error player=$number'));
      expect(text, contains('kind=audio'));
      expect(text, isNot(contains('a.example')));
      expect(text, isNot(contains('1.2.3.4')));
    },
  );

  test('throttles progress snapshots and ignores repeats', () async {
    final PlayerBundle bundle = create(environment());
    final _DiagnosticFake player = created.single;

    player.emitBuffer(const Duration(seconds: 12));
    for (int second = 1; second <= 4; second++) {
      clock.advance(const Duration(seconds: 1));
      player.tickPosition(Duration(seconds: second));
    }
    await Future<void>.delayed(Duration.zero);
    expect(
      RegExp(' player_snapshot ').allMatches(await report()),
      hasLength(1),
      reason: 'Event posisi dalam 15 detik hanya menyisakan satu snapshot',
    );

    clock.advance(const Duration(seconds: 15));
    player.tickPosition(const Duration(seconds: 9));
    await Future<void>.delayed(Duration.zero);
    final String text = await report();
    expect(RegExp(' player_snapshot ').allMatches(text), hasLength(2));
    expect(text, contains('position_s=9'));
    expect(text, contains('buffer_s=12'));
    bundle.probe?.release();
  });

  test('preload role is recorded and switches on promote', () async {
    final PlayerBundle bundle = create(environment(), role: PlayerRole.preload);
    final PlayerProbe probe = bundle.probe!;
    probe.note('player_preload_ready', <String, Object>{'episode': 2});
    probe.note('player_preload_promote', <String, Object>{'episode': 2});
    probe.setRole(PlayerRole.main);
    await Future<void>.delayed(Duration.zero);

    final String text = await report();
    expect(text, contains('player_created player=${probe.number}'));
    expect(text, contains('role=preload'));
    expect(text, contains('player_preload_ready'));
    expect(text, contains('player_preload_promote'));
    expect(text, contains('player_role player=${probe.number}'));
    expect(text, contains('role=main'));
    probe.release();
  });

  test('release stops writing and is recorded once', () async {
    final PlayerBundle bundle = create(environment());
    final _DiagnosticFake player = created.single;

    bundle.probe?.release();
    bundle.probe?.release();
    player.emitBuffering(true);
    player.emitError('HTTP 403 https://late.example/x.m3u8');
    await Future<void>.delayed(Duration.zero);

    final String text = await report();
    expect(RegExp(' player_released').allMatches(text), hasLength(1));
    expect(text, isNot(contains('player_buffering')));
    expect(text, isNot(contains('late.example')));
  });

  testWidgets('watch feed records its entry and releases on leave', (
    WidgetTester tester,
  ) async {
    final _MemoryLog memory = _MemoryLog(clock.now);
    final PlayerEnvironment env = PlayerEnvironment(
      now: clock.now,
      diagnostics: memory,
      platformPlayerFactory: () {
        final _DiagnosticFake player = _DiagnosticFake();
        created.add(player);
        return player;
      },
    );
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          catalogRepositoryProvider.overrideWithValue(MockCatalogRepository()),
          playbackRepositoryProvider.overrideWithValue(
            MockPlaybackRepository(),
          ),
          rankRepositoryProvider.overrideWithValue(MockRankRepository()),
        ],
        child: MaterialApp(
          theme: AppTheme.light,
          home: WatchFeedScreen(environment: env),
        ),
      ),
    );
    for (int i = 0; i < 14; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    await tester.pumpAndSettle();

    expect(memory.has('player_created'), isTrue);
    expect(memory.fieldsOf('player_created')!['entry'], PlayerEntry.watchFeed);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    expect(memory.has('player_released'), isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'records fallback rebuild failure after the old probe is cleared',
    (WidgetTester tester) async {
      // Gagal dekode keras → lep probe lama → gagal rebuild: probe baru belum terpasang, kegagalan harus langsung
      // Serahkan ke layanan diagnostik, kalau tidak di laporan tidak akan terlihat kegagalan fallback ini.
      final _MemoryLog memory = _MemoryLog(clock.now);
      int createdCount = 0;
      final PlayerEnvironment env = PlayerEnvironment(
        now: clock.now,
        diagnostics: memory,
        platformPlayerFactory: () {
          createdCount++;
          if (createdCount > 1) {
            throw StateError('MediaCodec unavailable on rebuild');
          }
          final _DiagnosticFake player = _DiagnosticFake();
          created.add(player);
          return player;
        },
      );
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            catalogRepositoryProvider.overrideWithValue(
              MockCatalogRepository(),
            ),
            playbackRepositoryProvider.overrideWithValue(
              MockPlaybackRepository(),
            ),
            rankRepositoryProvider.overrideWithValue(MockRankRepository()),
          ],
          child: MaterialApp(
            theme: AppTheme.light,
            home: PlayerScreen(drama: mockHero, environment: env),
          ),
        ),
      );
      for (int i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
      await tester.pumpAndSettle();
      expect(createdCount, 1);

      created.single.emitLog(
        'error',
        'hevc_mediacodec: MediaCodec 0x0 failed to start',
      );
      await tester.pump();
      // Stream cancellation can complete on the real microtask queue.
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pumpAndSettle();

      expect(createdCount, 2);
      expect(memory.has('player_open_failure'), isTrue);
      expect(
        memory.fieldsOf('player_open_failure')!['failure'],
        PlayerOpenFailure.exception,
      );
      expect(find.text('Pemutar gagal diinisialisasi'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('player screen records lifecycle events', (
    WidgetTester tester,
  ) async {
    final _MemoryLog memory = _MemoryLog(clock.now);
    final PlayerEnvironment env = PlayerEnvironment(
      now: clock.now,
      diagnostics: memory,
      platformPlayerFactory: () {
        final _DiagnosticFake player = _DiagnosticFake();
        created.add(player);
        return player;
      },
    );
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          catalogRepositoryProvider.overrideWithValue(MockCatalogRepository()),
          playbackRepositoryProvider.overrideWithValue(
            MockPlaybackRepository(),
          ),
          rankRepositoryProvider.overrideWithValue(MockRankRepository()),
        ],
        child: MaterialApp(
          theme: AppTheme.light,
          home: PlayerScreen(drama: mockHero, environment: env),
        ),
      ),
    );
    for (int i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    await tester.pumpAndSettle();

    expect(memory.has('player_created'), isTrue);
    expect(
      memory.fieldsOf('player_created')!['entry'],
      PlayerEntry.playerScreen,
    );
    expect(memory.has('player_opened'), isTrue);
    expect(memory.has('player_playing'), isTrue);
    expect(memory.has('player_released'), isFalse);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();

    expect(memory.has('player_released'), isTrue);
    expect(tester.takeException(), isNull);
  });
}
