import 'dart:async';
import 'dart:typed_data';

import 'package:apexduanju/data/mock_data.dart';
import 'package:apexduanju/data/local/watch_store.dart';
import 'package:apexduanju/data/remote/openhongguo_service.dart';
import 'package:apexduanju/data/repository/mock_repositories.dart';
import 'package:apexduanju/data/repository/repositories.dart';
import 'package:apexduanju/models/playback.dart';
import 'package:apexduanju/models/series_detail.dart';
import 'package:apexduanju/player/player_environment.dart';
import 'package:apexduanju/providers/data_providers.dart';
import 'package:apexduanju/screens/player_screen.dart';
import 'package:apexduanju/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_clock.dart';
import 'support/fake_platform_player.dart';

/// Kasus batas auto maraton: menutup beberapa cabang yang belum tercakup [player_auto_advance_test].
///
/// - Ditarik sampai akhir video lalu pause manual: control layer harus dimunculkan, tidak boleh terus tertekan;
/// - Start maraton gagal: keadaan transisi wajib dibersihkan, halaman error harus bisa dioperasikan;
/// - Mask tangkapan layar desktop: saat screenshot sukses benar-benar menutupi, setelah start benar-benar dilepas;
/// - Ganti episode desktop: reuse hasil prefetch, tidak mengulang konsumsi jatah resolve;
/// - Episode terakhir selesai: kembali ke kesan pause biasa, tidak memulai stream lagi.
void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  final _Harness harness = _Harness();

  tearDown(harness.reset);

  /// Durasi yang dilaporkan pemutar palsu adalah dua menit (lihat [FakePlatformPlayer.episodeDuration]).
  const Duration nearEnd = Duration(minutes: 1, seconds: 59, milliseconds: 500);

  testWidgets('Ditarik sampai akhir lalu pause manual, control layer muncul menyusul setelah 350ms', (
    WidgetTester tester,
  ) async {
    await harness.pump(tester);
    final FakePlatformPlayer player = harness.player;

    await player.play();
    await tester.pump();
    await tester.pump(const Duration(seconds: 4));
    expect(harness.controlsOpacity(tester), 0, reason: 'Prasyarat: control layer sudah auto-sembunyi');

    player.tickPosition(nearEnd);
    await tester.pump();
    await player.pause();
    await tester.pump();
    expect(
      harness.controlsOpacity(tester),
      0,
      reason: 'Pause akhir video ditekan dulu, menunggu completed memastikan maraton atau tidak',
    );

    await tester.pump(const Duration(milliseconds: 400));
    expect(
      harness.controlsOpacity(tester),
      greaterThan(0.5),
      reason: 'Bukan maraton harus memunculkan control layer, kalau tidak pengguna tidak punya pintu masuk',
    );
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('Start maraton gagal memulihkan control layer dan menampilkan halaman error', (WidgetTester tester) async {
    await harness.pump(tester, playback: _FailingNextEpisodeRepository());
    final FakePlatformPlayer player = harness.player;

    await player.play();
    await tester.pump();
    await tester.pump(const Duration(seconds: 4));
    expect(harness.controlsOpacity(tester), 0);

    player.tickPosition(nearEnd);
    await tester.pump();
    player.emitEpisodeEnd();
    for (int i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 500));
    }

    expect(
      harness.controlsOpacity(tester),
      greaterThan(0.5),
      reason: 'Setelah transisi gagal control layer wajib kembali, kalau tidak halaman error tak bisa di-retry',
    );
    expect(find.textContaining('Gagal'), findsWidgets);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('Desktop screenshot sukses memakai mask frame terakhir, dilepas setelah mulai memutar', (
    WidgetTester tester,
  ) async {
    harness.screenshotBytes = _kTinyPng;
    await harness.pump(tester);
    final _ScreenshotFake player = harness.shotPlayer;

    await player.play();
    await tester.pump();
    await tester.pump(const Duration(seconds: 4));

    await harness.captureLastFrame(tester, player, nearEnd);
    expect(player.shots, 1, reason: 'Sebelum akhir video harus menangkap satu frame');

    player.emitEpisodeEnd();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    expect(
      find.byType(RawImage),
      findsOneWidget,
      reason: 'Selama transisi harus menutup frame terakhir, menyembunyikan frame hitam saat mpv open ulang',
    );

    await harness.settle(tester);
    expect(find.byType(RawImage), findsNothing, reason: 'Setelah stream baru siap harus ditarik');
    expect(
      player.calls.where((String call) => call.startsWith('open:')),
      hasLength(2),
      reason: 'Seharusnya sudah auto-maraton ke episode berikutnya',
    );
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('Ganti episode desktop reuse hasil prefetch, episode ke-2 hanya resolve sekali', (
    WidgetTester tester,
  ) async {
    final _RecordingRepository repo = _RecordingRepository();
    await harness.pump(tester, playback: repo);
    final FakePlatformPlayer player = harness.player;

    await player.play();
    await tester.pump();
    await harness.settle(tester);
    expect(repo.resolveCount('${mockHero.id}-ep2'), 1, reason: 'Setelah mulai seharusnya pre-resolve episode berikutnya');

    await tester.drag(find.byType(PlayerScreen), const Offset(0, -400));
    await tester.pump(const Duration(milliseconds: 320));
    await harness.settle(tester);

    expect(
      repo.resolveCount('${mockHero.id}-ep2'),
      1,
      reason: 'Ganti episode reuse hasil prefetch, tidak boleh resolve lagi (jatah anonim terbatas)',
    );
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('Maraton transisi timeout, loading circle juga pulih (memberi umpan balik pengguna)', (WidgetTester tester) async {
    await harness.pump(tester, playback: _HangingNextEpisodeRepository());
    final FakePlatformPlayer player = harness.player;

    await player.play();
    await tester.pump();
    await tester.pump(const Duration(seconds: 4));
    expect(harness.controlsOpacity(tester), 0);

    player.tickPosition(nearEnd);
    await tester.pump();
    player.emitEpisodeEnd();
    await tester.pump();
    expect(harness.controlsOpacity(tester), 0, reason: 'Transisi baru mulai harus tetap tersembunyi');

    await tester.pump(const Duration(seconds: 5));
    expect(harness.controlsOpacity(tester), 0, reason: 'Sebelum timeout tetap mempertahankan tersembunyi');

    // Fallback maksimum 10 detik: saat parsing macet, tidak boleh terus 'frame beku + tidak ada kontrol + tidak ada loading circle'.
    // Pemulihan kontrol ditimpa oleh player_auto_advance_test, di sini hanya menahan loading indicator.
    await tester.pump(const Duration(seconds: 6));
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('Di akhir musim lanjut ke musim berikutnya, setelah keluar tetap menyimpan musim, episode dan progres yang benar-benar ditonton', (tester) async {
    final last = mockHero.episodeTitles.isEmpty ? 6 : mockHero.episodeTitles.length;
    final next = mockDramas.firstWhere((d) => d.id != mockHero.id);
    final detail = SeriesDetailData(drama: mockHero, isMultiSeason: true, seasons: [
      SeasonInfo(seriesId: next.id, title: next.title, index: 2, episodeCount: next.episodes),
      SeasonInfo(seriesId: mockHero.id, title: mockHero.title, index: 1, episodeCount: last),
    ]);
    await harness.pump(tester, episodeNumber: last, detail: detail);
    final player = harness.player;
    player.tickPosition(nearEnd);
    player.emitEpisodeEnd();
    await harness.settle(tester);
    expect(find.text(next.title), findsWidgets);
    expect((await WatchStore.load()).history().first.seriesId, next.id);
    player.emitEpisodeEnd();
    await harness.settle(tester);
    player.tickPosition(const Duration(seconds: 2));
    await tester.pump();
    player.tickPosition(const Duration(seconds: 4));
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    final history = (await WatchStore.load()).history();
    expect(history.first.seriesId, next.id);
    expect(history.first.lastEpisodeNumber, 2);
    expect(history.first.progressSeconds, 4);
    expect(history.firstWhere((entry) => entry.seriesId == mockHero.id).lastEpisodeNumber, last);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('Episode terakhir selesai kembali ke kesan pause biasa, tidak mulai stream lagi', (WidgetTester tester) async {
    final int lastEpisode = mockHero.episodeTitles.isEmpty
        ? 6
        : mockHero.episodeTitles.length;
    await harness.pump(tester, episodeNumber: lastEpisode);
    final FakePlatformPlayer player = harness.player;

    await player.play();
    await tester.pump();
    await tester.pump(const Duration(seconds: 4));
    expect(harness.controlsOpacity(tester), 0);

    player.tickPosition(nearEnd);
    await tester.pump();
    player.emitEpisodeEnd();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));

    expect(
      harness.controlsOpacity(tester),
      greaterThan(0.5),
      reason: 'Tanpa episode berikutnya tidak boleh menekan control layer',
    );
    expect(
      player.calls.where((String call) => call.startsWith('open:')),
      hasLength(1),
      reason: 'Episode terakhir tidak boleh mulai stream lagi',
    );
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
}

/// Fixture test halaman putar: inject pemutar palsu, seragamkan ukuran jendela dan ritme penantian.
class _Harness {
  final List<FakePlatformPlayer> _created = <FakePlatformPlayer>[];
  final FakeClock _clock = FakeClock();
  Uint8List? screenshotBytes;

  FakePlatformPlayer get player => _created.single;

  _ScreenshotFake get shotPlayer => _created.single as _ScreenshotFake;

  void reset() {
    _created.clear();
    screenshotBytes = null;
  }

  PlayerEnvironment _environment() => PlayerEnvironment(
    now: _clock.now,
    platformPlayerFactory: () {
      final FakePlatformPlayer created = screenshotBytes == null
          ? FakePlatformPlayer()
          : _ScreenshotFake(screenshotBytes!);
      _created.add(created);
      return created;
    },
  );

  /// mock repository dengan delay sengaja, sebelum membuka stream harus menunggu satu frame lalu 350ms: maju waktu yang cukup.
  Future<void> settle(WidgetTester tester) async {
    for (int i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    await tester.pumpAndSettle();
  }

  /// Ukuran desktop: tidak menggunakan animasi geser ke atas layar vertikal ponsel, jalur terpendek.
  Future<void> pump(
    WidgetTester tester, {
    PlaybackRepository? playback,
    int episodeNumber = 1,
    SeriesDetailData? detail,
  }) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          if (detail != null)
            seriesDetailProvider(mockHero.id).overrideWith((ref) async => detail),
          catalogRepositoryProvider.overrideWithValue(MockCatalogRepository()),
          playbackRepositoryProvider.overrideWithValue(
            playback ?? MockPlaybackRepository(),
          ),
          rankRepositoryProvider.overrideWithValue(MockRankRepository()),
        ],
        child: MaterialApp(
          theme: AppTheme.light,
          home: PlayerScreen(
            drama: mockHero,
            episodeNumber: episodeNumber,
            environment: _environment(),
          ),
        ),
      ),
    );
    await settle(tester);
  }

  /// Opaktual lapisan kontrol: saat lapisan disembunyikan, kontrol masih ada di pohon, hanya saja opacity=0.
  double controlsOpacity(WidgetTester tester) {
    return tester
        .widget<AnimatedOpacity>(find.byKey(const Key('player-controls')))
        .opacity;
  }

  /// Maju ke [position] dan tunggu sampai snapshot + dekode gambar selesai.
  ///
  /// Penyandian gambar menggunakan loop peristiwa nyata, fake async saja tidak cukup, harus `runAsync`.
  Future<void> captureLastFrame(
    WidgetTester tester,
    FakePlatformPlayer player,
    Duration position,
  ) async {
    await tester.runAsync(() async {
      player.tickPosition(position);
      await Future<void>.delayed(const Duration(milliseconds: 80));
    });
    for (int i = 0; i < 12; i++) {
      await tester.pump();
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 40));
      });
    }
  }
}

/// Pemutar palsu pendukung screenshot: mengembalikan satu PNG kecil, untuk memverifikasi rantai mask.
class _ScreenshotFake extends FakePlatformPlayer {
  _ScreenshotFake(this.bytes);

  final Uint8List bytes;
  int shots = 0;

  @override
  Future<Uint8List?> screenshot({
    String? format = 'image/jpeg',
    bool includeLibassSubtitles = false,
  }) async {
    shots++;
    return bytes;
  }
}

/// Resolve episode ke-2 gagal: prefetch dan start maraton sama-sama gagal, menutup cabang "pembersihan keadaan transisi".
class _FailingNextEpisodeRepository extends MockPlaybackRepository {
  @override
  Future<PlaybackBundle> resolve(String episodeId) async {
    if (episodeId.endsWith('-ep2')) {
      throw const ApiException(
        code: 'SERVER',
        message: 'boom',
        retryable: false,
      );
    }
    return super.resolve(episodeId);
  }
}


/// Resolve episode ke-2 menggantung (tidak pernah kembali): mensimulasikan server tanpa respons.
class _HangingNextEpisodeRepository extends MockPlaybackRepository {
  @override
  Future<PlaybackBundle> resolve(String episodeId) {
    if (episodeId.endsWith('-ep2')) {
      return Completer<PlaybackBundle>().future;
    }
    return super.resolve(episodeId);
  }
}

/// Mencatat episode mana yang di-resolve, untuk memverifikasi apakah hasil prefetch dipakai ulang.
class _RecordingRepository extends MockPlaybackRepository {
  final List<String> resolved = <String>[];

  int resolveCount(String episodeId) =>
      resolved.where((String id) => id == episodeId).length;

  @override
  Future<PlaybackBundle> resolve(String episodeId) {
    resolved.add(episodeId);
    return super.resolve(episodeId);
  }
}

/// PNG transparan 1x1: cukup agar [instantiateImageCodec] mengeluarkan satu frame.
final Uint8List _kTinyPng = Uint8List.fromList(<int>[
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D,
  0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89, 0x00, 0x00, 0x00,
  0x0A, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00, 0x00, 0x00, 0x00, 0x49,
  0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
]);
