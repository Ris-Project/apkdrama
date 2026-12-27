import 'package:apexduanju/data/mock_data.dart';
import 'package:apexduanju/data/remote/openhongguo_service.dart';
import 'package:apexduanju/data/repository/mock_repositories.dart';
import 'package:apexduanju/data/repository/repositories.dart';
import 'package:apexduanju/models/danmaku_cue.dart';
import 'package:apexduanju/models/playback.dart';
import 'package:apexduanju/player/player_environment.dart';
import 'package:apexduanju/player/playback_health.dart';
import 'package:apexduanju/providers/data_providers.dart';
import 'package:apexduanju/screens/player_screen.dart';
import 'package:apexduanju/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_clock.dart';
import 'support/fake_platform_player.dart';

/// Repository khusus test: mengembalikan satu stream dengan alamat cadangan, API lain reuse implementasi Mock.
class _BackupPlaybackRepository implements PlaybackRepository {
  _BackupPlaybackRepository(this._bundle);

  final PlaybackBundle _bundle;
  final MockPlaybackRepository _base = MockPlaybackRepository();

  @override
  Future<List<EpisodeInfo>> episodes(String seriesId) =>
      _base.episodes(seriesId);

  @override
  Future<PlaybackBundle> resolve(String episodeId) async => _bundle;

  @override
  Future<PlaybackBundle> resolveForPlayback(String episodeId) =>
      resolve(episodeId);

  @override
  void invalidate(String episodeId) {}

  @override
  Future<List<DanmakuCue>> danmaku(String seriesId, String episodeId) =>
      _base.danmaku(seriesId, episodeId);
}

/// Resolve pertama normal, resolve berikutnya semuanya melempar pengecualian bisnis, untuk mensimulasikan putus jaringan / goyangan upstream saat memutar.
class _FailAfterFirstResolveRepository implements PlaybackRepository {
  _FailAfterFirstResolveRepository(this._firstBundle);

  final PlaybackBundle _firstBundle;
  final MockPlaybackRepository _base = MockPlaybackRepository();
  bool _firstServed = false;

  @override
  Future<List<EpisodeInfo>> episodes(String seriesId) =>
      _base.episodes(seriesId);

  @override
  Future<PlaybackBundle> resolve(String episodeId) async {
    if (!_firstServed) {
      _firstServed = true;
      return _firstBundle;
    }
    throw const ApiException(
      code: 'ANONYMOUS_LIMITED',
      message: 'empty result',
      retryable: true,
    );
  }

  @override
  Future<PlaybackBundle> resolveForPlayback(String episodeId) =>
      resolve(episodeId);

  @override
  void invalidate(String episodeId) {}

  @override
  Future<List<DanmakuCue>> danmaku(String seriesId, String episodeId) =>
      _base.danmaku(seriesId, episodeId);
}

void main() {
  late FakeClock clock;
  late List<FakePlatformPlayer> created;

  setUp(() {
    clock = FakeClock();
    created = <FakePlatformPlayer>[];
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  PlayerEnvironment environment() => PlayerEnvironment(
    now: clock.now,
    platformPlayerFactory: () {
      final FakePlatformPlayer player = FakePlatformPlayer();
      created.add(player);
      return player;
    },
  );

  testWidgets('Progres stagnan 20 detik membuka ulang dengan alamat cadangan', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // tes widget secara default lifecycleState-nya null, sedangkan deteksi freeze hanya terjadi saat di layar depan. 
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);

    const String backup = 'https://cdn.example/backup.m3u8';
    final PlaybackBundle bundle = PlaybackBundle(
      episodeId: 'mock-hero-ep1',
      streams: <StreamInfo>[
        StreamInfo(
          definition: '720p',
          url: 'https://cdn.example/main.m3u8',
          backupUrl: backup,
          height: 720,
        ),
      ],
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          catalogRepositoryProvider.overrideWithValue(MockCatalogRepository()),
          playbackRepositoryProvider.overrideWithValue(
            _BackupPlaybackRepository(bundle),
          ),
          rankRepositoryProvider.overrideWithValue(MockRankRepository()),
        ],
        child: MaterialApp(
          theme: AppTheme.light,
          home: PlayerScreen(drama: mockHero, environment: environment()),
        ),
      ),
    );
    // Repo memiliki 300ms penundaan, sebelum membuka stream harus menunggu satu frame lagi 350ms.
    for (int i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    await tester.pumpAndSettle();

    expect(
      created.single.calls.any((String call) => call.startsWith('open:')),
      isTrue,
      reason: 'Pemutaran pertama seharusnya sudah mulai stream',
    );

    // Timer pertama kali aktif hanya mencatat baseline; penghentian baru akan dideteksi setelah jam dinding maju 20 detik.
    // position selalu Duration.zero, FakePlatformPlayer tidak akan maju sendiri. 
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    clock.advance(PlaybackHealth.stallTimeout);
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();

    expect(
      created.single.calls.contains('open:$backup'),
      isTrue,
      reason: 'Pemulihan stagnan harus beralih ke alamat cadangan',
    );
  });

  testWidgets('Setelah pemulihan stagnan melaporkan error, bila episode saat ini pulih sendiri info error harus otomatis dibersihkan', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);

    final PlaybackBundle bundle = PlaybackBundle(
      episodeId: 'mock-hero-ep1',
      streams: <StreamInfo>[
        StreamInfo(
          definition: '720p',
          url: 'https://cdn.example/main.m3u8',
          backupUrl: '',
          height: 720,
        ),
      ],
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          catalogRepositoryProvider.overrideWithValue(MockCatalogRepository()),
          playbackRepositoryProvider.overrideWithValue(
            _FailAfterFirstResolveRepository(bundle),
          ),
          rankRepositoryProvider.overrideWithValue(MockRankRepository()),
        ],
        child: MaterialApp(
          theme: AppTheme.light,
          home: PlayerScreen(drama: mockHero, environment: environment()),
        ),
      ),
    );
    for (int i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    await tester.pumpAndSettle();

    created.single.tickPosition(const Duration(seconds: 10));
    await tester.pump();

    // Jika terhenti selama 20 detik, trigger refresh untuk memulihkan, dan tampilkan pesan error jika menangkap ApiException saat parsing.
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    clock.advance(PlaybackHealth.stallTimeout);
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();

    expect(find.text('Konten gagal diambil untuk sementara, coba lagi nanti'), findsOneWidget);

    // Tetap di posisi yang sama tidak boleh menghapus pesan error secara tidak sengaja.
    created.single.tickPosition(const Duration(seconds: 10));
    await tester.pumpAndSettle();
    expect(find.text('Konten gagal diambil untuk sementara, coba lagi nanti'), findsOneWidget);

    // Setelah jaringan pulih, stream dasar terus diputar, kemajuan berlanjut, pesan error harus menghilang secara otomatis.
    created.single.tickPosition(const Duration(seconds: 11));
    await tester.pumpAndSettle();
    expect(find.text('Konten gagal diambil untuk sementara, coba lagi nanti'), findsNothing);
  });

  testWidgets(
    '切集解析失败时旧集残余进度推进不应清除新集错误提示',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final PlaybackBundle bundle = PlaybackBundle(
        episodeId: 'mock-hero-ep1',
        streams: <StreamInfo>[
          StreamInfo(
            definition: '720p',
            url: 'https://cdn.example/main.m3u8',
            backupUrl: '',
            height: 720,
          ),
        ],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            catalogRepositoryProvider.overrideWithValue(MockCatalogRepository()),
            playbackRepositoryProvider.overrideWithValue(
              _FailAfterFirstResolveRepository(bundle),
            ),
            rankRepositoryProvider.overrideWithValue(MockRankRepository()),
          ],
          child: MaterialApp(
            theme: AppTheme.light,
            home: PlayerScreen(drama: mockHero, environment: environment()),
          ),
        ),
      );
      for (int i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
      await tester.pumpAndSettle();

      created.single.tickPosition(const Duration(seconds: 10));
      await tester.pump();

      // Beralih ke episode 2, parsing episode 2 gagal.
      await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
      for (int i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
      await tester.pumpAndSettle();

      expect(find.text('Konten gagal diambil untuk sementara, coba lagi nanti'), findsOneWidget);

      // Pemutar episode lama masih memajukan progress, tidak boleh menghapus pesan error episode 2.
      created.single.tickPosition(const Duration(seconds: 12));
      await tester.pumpAndSettle();
      expect(find.text('Konten gagal diambil untuk sementara, coba lagi nanti'), findsOneWidget);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );
}
