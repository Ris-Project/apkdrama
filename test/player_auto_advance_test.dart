import 'dart:async';

import 'package:apexduanju/data/mock_data.dart';
import 'package:apexduanju/data/repository/mock_repositories.dart';
import 'package:apexduanju/data/repository/repositories.dart';
import 'package:apexduanju/models/playback.dart';
import 'package:apexduanju/player/player_environment.dart';
import 'package:apexduanju/providers/data_providers.dart';
import 'package:apexduanju/screens/player_screen.dart';
import 'package:apexduanju/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_clock.dart';
import 'support/fake_platform_player.dart';

/// Regresi "tak terasa" auto maraton:
///
/// - Di akhir video pemutar hanya mengirim playing(false), baru kemudian completed(true), jangan sampai ini
///   pause diperlakukan sebagai pause pengguna dan memunculkan control layer, kalau tidak tiap ganti episode akan memunculkan title bar + progress bar;
/// - Selama transisi tidak muncul loading circle;
/// - Saat pengguna sendiri menekan pause, control layer tetap selalu tampil;
/// - Desktop langsung pre-resolve episode berikutnya setelah mulai (P1), ganti episode tidak lagi ambil alamat saat itu juga.
void main() {
  late List<FakePlatformPlayer> created;
  late FakeClock clock;

  setUp(() {
    created = <FakePlatformPlayer>[];
    clock = FakeClock();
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

  /// mock repository dengan delay sengaja, sebelum membuka stream harus menunggu satu frame lalu 350ms: maju waktu yang cukup.
  Future<void> settle(WidgetTester tester) async {
    for (int i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    await tester.pumpAndSettle();
  }

  /// Ukuran jendela desktop: tidak menggunakan animasi geser ke atas layar vertikal ponsel, jalur terpendek.
  Future<void> pumpPlayer(
    WidgetTester tester, {
    PlaybackRepository? playback,
    Size size = const Size(1280, 720),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          catalogRepositoryProvider.overrideWithValue(MockCatalogRepository()),
          playbackRepositoryProvider.overrideWithValue(
            playback ?? MockPlaybackRepository(),
          ),
          rankRepositoryProvider.overrideWithValue(MockRankRepository()),
        ],
        child: MaterialApp(
          theme: AppTheme.light,
          home: PlayerScreen(drama: mockHero, environment: environment()),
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

  test('Prefetch intro Android dimulai saat sisa 30 detik dan buffer episode saat ini cukup', () {
    bool eligible(int remaining, int ahead) => shouldPrefetchAndroidHead(
      remaining: Duration(seconds: remaining),
      bufferedAhead: Duration(seconds: ahead),
    );
    expect(eligible(31, 10), isFalse);
    expect(eligible(30, 2), isTrue);
    expect(eligible(29, 1), isFalse);
    expect(eligible(7, 2), isTrue);
    expect(eligible(1, 2), isFalse);
  });

  test('Kelayakan simpanan intro hangat: MP4 progresif terenkripsi bisa dihangatkan, HLS/DASH/bytevc2 tidak', () {
    StreamInfo stream({
      String url = 'https://cdn.example.com/ep.mp4',
      String codec = 'bytevc1',
      bool protectedStream = false,
      String encryption = '',
      bool hls = false,
      bool dash = false,
    }) => StreamInfo(
      definition: '720p',
      url: url,
      backupUrl: '',
      codec: codec,
      protected: protectedStream,
      encryption: encryption,
      hls: hls,
      dash: dash,
    );

    bool can(StreamInfo s, {String? uri}) =>
        canWarmEpisodeHead(stream: s, uri: uri == null ? null : Uri.parse(uri));

    final Uri good = Uri.parse('https://cdn.example.com/ep.mp4');
    expect(canWarmEpisodeHead(stream: stream(), uri: good), isTrue);
    // issue #149: byte terenkripsi MP4 diteruskan apa adanya dalam layanan loop, mpv tetap memproses sesuai
    //decryption_key dekripsi, jadi aliran dengan kunci juga harus dapat di-warm, jika tidak, setiap pembukaan aliran baru akan mengakibatkan layar hitam.
    expect(
      canWarmEpisodeHead(
        stream: stream(protectedStream: true, encryption: 'cenc-aes-ctr'),
        uri: good,
      ),
      isTrue,
    );
    expect(canWarmEpisodeHead(stream: stream(hls: true), uri: good), isFalse);
    expect(canWarmEpisodeHead(stream: stream(dash: true), uri: good), isFalse);
    expect(
      canWarmEpisodeHead(stream: stream(codec: 'bytevc2'), uri: good),
      isFalse,
    );
    expect(canWarmEpisodeHead(stream: stream(), uri: null), isFalse, reason: 'Tidak ada uri');
    expect(can(stream(), uri: 'ftp://cdn.example.com/ep.mp4'), isFalse);
    expect(can(stream(url: '')), isFalse, reason: 'Alamat kosong tanpa uri tidak bisa dihangatkan');
  });

  test('Gerbang platform pra-muat mulus: desktop aktif, Android dan iOS tidak', () {
    // Kesimpuan verifikasi perangkat Android nyata (issue #150 ronde kedua): pemutar jalur tekstur berhenti di seluruh episode
    // vo=gpu + hwdec=no soft decode (CPU ~92%), hard decode embed langsung hanya ~35%, jadi dinonaktifkan. 
    expect(seamlessPreloadEnabledForPlatform(TargetPlatform.android), isFalse);
    expect(seamlessPreloadEnabledForPlatform(TargetPlatform.windows), isTrue);
    expect(seamlessPreloadEnabledForPlatform(TargetPlatform.macOS), isTrue);
    expect(seamlessPreloadEnabledForPlatform(TargetPlatform.linux), isTrue);
    expect(seamlessPreloadEnabledForPlatform(TargetPlatform.iOS), isFalse);
  });

  test('Pra-muat Android frame pertama siap: ukuran dan durasi keduanya baru dianggap siap', () {
    expect(
      preloadFirstFrameReady(width: 720, height: 1280, duration: const Duration(seconds: 60)),
      isTrue,
    );
    expect(
      preloadFirstFrameReady(width: 0, height: 1280, duration: const Duration(seconds: 60)),
      isFalse,
    );
    expect(
      preloadFirstFrameReady(width: 720, height: 0, duration: const Duration(seconds: 60)),
      isFalse,
    );
    expect(
      preloadFirstFrameReady(width: 720, height: 1280, duration: Duration.zero),
      isFalse,
    );
  });

  test('Penilaian frame hitam: frame hitam total dinilai hitam, piksel sampling mana pun cukup terang dinilai tidak hitam', () {
    // RGBA murni hitam 4x2.
    final black = Uint8List(4 * 2 * 4);
    expect(frameMostlyBlack(rgba: black, width: 4, height: 2), isTrue);
    // Sisipkan satu piksel terang (langkah sampling di gambar kecil adalah 1, pasti mengenai).
    final bright = Uint8List.fromList(black);
    bright[0] = 200;
    expect(frameMostlyBlack(rgba: bright, width: 4, height: 2), isFalse);
    // Hanya cahaya redam (< threshold) masih dianggap hitam, hindari noise detection palsu di luar layar hitam sebenarnya pada perangkat nyata.
    final dim = Uint8List.fromList(black);
    dim[4] = 4;
    expect(frameMostlyBlack(rgba: dim, width: 4, height: 2), isTrue);
    // Tidak ada data pixel, tidak bisa ditentukan, tidak salah deteksi.
    expect(frameMostlyBlack(rgba: Uint8List(0), width: 0, height: 0), isFalse);
    expect(frameMostlyBlack(rgba: Uint8List(4), width: 4, height: 2), isFalse);
  });

  testWidgets('Auto episode berikutnya potret Android reuse pemutar yang sudah keluar gambar dan langsung mulai stream', (tester) async {
    await pumpPlayer(tester, size: const Size(390, 844));
    final player = created.single;
    player.emitVideoSize(360, 640);
    await tester.pump();
    player.emitEpisodeEnd();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1));
    expect(created, hasLength(1));
    expect(player.calls.where((call) => call.startsWith('open:')), hasLength(2));
    await settle(tester);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('Layar penuh desktop: mouse tersembunyi dan terbangun bersama control layer', (tester) async {
    const channel = MethodChannel('window_manager');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (_) async => true);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await pumpPlayer(tester);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(600, 320));
    addTearDown(mouse.removePointer);
    final device = TestPointer(1, PointerDeviceKind.mouse).device;
    MouseCursor? cursor() => tester.binding.mouseTracker.debugDeviceActiveCursor(device);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
    await created.single.play();
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 4));
    expect(controlsOpacity(tester), 0);
    expect(cursor(), SystemMouseCursors.none);

    await mouse.moveTo(const Offset(610, 320));
    await tester.pumpAndSettle();
    expect(controlsOpacity(tester), 1);
    expect(cursor(), isNot(SystemMouseCursors.none));
    await mouse.moveTo(tester.getCenter(find.byTooltip('Keluar Layar Penuh').first));
    await tester.pump(const Duration(seconds: 4));
    expect(controlsOpacity(tester), 0, reason: 'Mouse diam di control bar, timeout tetap harus tersembunyi');
    expect(cursor(), SystemMouseCursors.none);
    // Setelah menggerakkan mouse untuk memunculkan kembali bilah kontrol, tombol tetap dapat diklik dengan normal.
    await mouse.moveTo(tester.getCenter(find.byTooltip('Kualitas').first));
    await tester.pump();
    expect(controlsOpacity(tester), 1);
    await tester.tap(find.byTooltip('Kualitas').first);
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsOneWidget);
    await mouse.moveTo(const Offset(600, 300));
    await tester.pump(const Duration(seconds: 4));
    expect(controlsOpacity(tester), 1);
    expect(cursor(), isNot(SystemMouseCursors.none));
    Navigator.of(tester.element(find.byType(BottomSheet))).pop();
    await tester.pumpAndSettle();
    await mouse.moveTo(const Offset(620, 320));
    await tester.pump(const Duration(seconds: 4));
    expect(cursor(), SystemMouseCursors.none);

    await created.single.pause();
    await tester.pumpAndSettle();
    expect(controlsOpacity(tester), 1);
    expect(cursor(), isNot(SystemMouseCursors.none));
    await created.single.play();
    await tester.pump();
    await tester.pump(const Duration(seconds: 4));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byTooltip('Layar Penuh'), findsWidgets);
    expect(cursor(), isNot(SystemMouseCursors.none));
    await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
    await tester.pump();
    await tester.pump(const Duration(seconds: 4));
    expect(cursor(), SystemMouseCursors.none);
  }, variant: TargetPlatformVariant({
    TargetPlatform.windows,
    TargetPlatform.macOS,
    TargetPlatform.linux,
  }));

  testWidgets('Sentuhan ketuk tombol layar penuh, control layer timeout auto-hide', (tester) async {
    const channel = MethodChannel('window_manager');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (_) async => true);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await pumpPlayer(tester);
    await created.single.play();
    await tester.pump();
    // tester.tap secara default menggunakan pointer layar sentuh, mensimulasikan tekan tombol layar penuh di bagian bawah. 
    await tester.tap(find.byTooltip('Layar Penuh').first);
    await tester.pumpAndSettle();
    expect(find.byTooltip('Keluar Layar Penuh'), findsWidgets);

    // Mouse sintetis diam di area kontrol bar tidak boleh membekukan timer otomatis tersembunyi.
    final Offset position = tester.getCenter(find.byTooltip('Keluar Layar Penuh').first);
    final TestGesture mouse = await tester.createGesture(
      kind: PointerDeviceKind.mouse,
    );
    await mouse.addPointer(location: position - const Offset(4, 0));
    addTearDown(mouse.removePointer);
    await mouse.moveTo(position);
    await tester.pump(const Duration(seconds: 4));
    expect(controlsOpacity(tester), 0);
  }, variant: TargetPlatformVariant({
    TargetPlatform.windows,
    TargetPlatform.macOS,
    TargetPlatform.linux,
  }));

  testWidgets('Menahan gambar melewati waktu auto-hide, control layer tidak tersembunyi', (tester) async {
    await pumpPlayer(tester);
    await created.single.play();
    await tester.pump();
    expect(controlsOpacity(tester), 1);

    final TestGesture gesture = await tester.startGesture(
      const Offset(640, 300),
    );
    await tester.pump(const Duration(seconds: 4));
    expect(controlsOpacity(tester), 1, reason: 'Selama ditekan control layer tidak auto-hide');
    await gesture.cancel();
    await tester.pump(const Duration(seconds: 4));
    expect(controlsOpacity(tester), 0, reason: 'Setelah lepas/batal auto-hide pulih');
  });

  testWidgets('Desktop saat memutar, setelah keluar layar penuh control layer tetap timeout tersembunyi', (tester) async {
    const channel = MethodChannel('window_manager');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (_) async => true);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await pumpPlayer(tester);
    await created.single.play();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 4));
    expect(controlsOpacity(tester), 0);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(controlsOpacity(tester), 1);
    await tester.pump(const Duration(seconds: 4));
    expect(controlsOpacity(tester), 0);
  }, variant: TargetPlatformVariant({
    TargetPlatform.windows,
    TargetPlatform.macOS,
    TargetPlatform.linux,
  }));

  testWidgets('Auto maraton akhir video tidak memunculkan control layer, juga tidak memunculkan loading circle', (WidgetTester tester) async {
    await pumpPlayer(tester);
    final FakePlatformPlayer player = created.single;

    // Putar selama 4 detik agar kontrol desktop otomatis menyusut.
    await player.play();
    await tester.pump();
    await tester.pump(const Duration(seconds: 4));
    expect(controlsOpacity(tester), 0);

    // Sebelum akhir video, akan mencoba memotong frame terakhir untuk menutupi layar hitam; pemutar palsu harus melewati ini tanpa suport jika tidak mendukung tangkapan layar.
    player.tickPosition(const Duration(minutes: 1, seconds: 59));
    await tester.pump();
    expect(tester.takeException(), isNull);

    player.emitEpisodeEnd();
    await tester.pump();
    expect(controlsOpacity(tester), 0, reason: 'Pause akhir video bukan pause pengguna');
    expect(find.byType(CircularProgressIndicator), findsNothing);

    // Selama seluruh periode transisi, tidak boleh muncul (termasuk menunggu parsing dan jendela tetap 350ms).
    await tester.pump(const Duration(milliseconds: 600));
    expect(controlsOpacity(tester), 0);

    // Setelah episode berikutnya benar-benar streaming, tetap ditutup.
    await settle(tester);
    expect(
      player.calls.where((String call) => call.startsWith('open:')),
      hasLength(2),
      reason: 'Seharusnya sudah auto-maraton ke episode berikutnya',
    );
    expect(controlsOpacity(tester), 0);
  });

  testWidgets('Pengguna pause sendiri control layer tetap selalu tampil', (WidgetTester tester) async {
    await pumpPlayer(tester);
    final FakePlatformPlayer player = created.single;

    await player.play();
    await tester.pump();
    await tester.pump(const Duration(seconds: 4));
    expect(controlsOpacity(tester), 0);

    await player.pause();
    await tester.pump();
    expect(controlsOpacity(tester), greaterThan(0.5));
  });

  testWidgets('Desktop pre-resolve episode berikutnya setelah mulai', (WidgetTester tester) async {
    final _RecordingPlaybackRepository repo = _RecordingPlaybackRepository();
    await pumpPlayer(tester, playback: repo);

    expect(
      repo.resolved,
      contains('${mockHero.id}-ep2'),
      reason: 'Windows juga harus pre-resolve episode berikutnya, ganti episode tidak lagi ambil alamat saat itu juga',
    );
  });

  testWidgets('Start maraton gagal setelah timeout memulihkan control layer', (WidgetTester tester) async {
    final _HangingPlaybackRepository repo = _HangingPlaybackRepository();
    await pumpPlayer(tester, playback: repo);
    final FakePlatformPlayer player = created.single;
    await player.play();
    await tester.pump();
    await tester.pump(const Duration(seconds: 4));
    expect(controlsOpacity(tester), 0);

    player.emitEpisodeEnd();
    await tester.pump();
    expect(controlsOpacity(tester), 0, reason: 'Selama transisi sembunyikan dulu');

    // Alamat untuk episode berikutnya tidak pernah kembali: fallback 10 detik harus menampilkan kontrol.
    await tester.pump(const Duration(seconds: 11));
    await tester.pump(const Duration(milliseconds: 250));
    expect(controlsOpacity(tester), greaterThan(0.5));
  });

  test('Syarat penekanan pause akhir video: hanya menekan control layer bila memang akan maraton', () {
    bool suppress({
      bool autoPlay = true,
      bool sleep = false,
      bool last = false,
      bool ended = true,
    }) {
      return shouldSuppressPauseControls(
        autoPlay: autoPlay,
        sleepTimerStopsAtEpisodeEnd: sleep,
        lastEpisode: last,
        episodeEnded: ended,
      );
    }

    expect(suppress(), isTrue);
    expect(suppress(ended: false), isFalse, reason: 'Pause biasa');
    expect(suppress(autoPlay: false), isFalse, reason: 'Matikan autoplay');
    expect(suppress(sleep: true), isFalse, reason: 'Timer putar sampai episode ini habis');
    expect(suppress(last: true), isFalse, reason: 'Episode terakhir');
  });

  test('Jendela pra-muat: baru dimulai antara 8 detik sampai 1 detik ke akhir video', () {
    bool start({
      Duration remaining = const Duration(seconds: 5),
      bool enabled = true,
      bool preloaded = false,
      bool preloading = false,
      bool mini = false,
      bool switching = false,
      bool loading = false,
      bool failed = false,
      bool autoAdvance = true,
    }) {
      return shouldStartPreload(
        enabled: enabled,
        alreadyPreloaded: preloaded,
        preloading: preloading,
        miniPlayer: mini,
        switchingQuality: switching,
        loading: loading,
        failedThisEpisode: failed,
        autoAdvanceExpected: autoAdvance,
        remaining: remaining,
      );
    }

    expect(start(), isTrue);
    expect(start(remaining: const Duration(seconds: 8)), isTrue);
    expect(start(remaining: const Duration(seconds: 1)), isTrue);
    expect(start(remaining: const Duration(seconds: 9)), isFalse);
    expect(start(remaining: const Duration(milliseconds: 500)), isFalse);
    expect(start(enabled: false), isFalse);
    expect(start(preloaded: true), isFalse);
    expect(start(preloading: true), isFalse);
    expect(start(mini: true), isFalse);
    expect(start(switching: true), isFalse);
    expect(start(loading: true), isFalse);
    expect(start(failed: true), isFalse);
    expect(start(autoAdvance: false), isFalse);
  });

  test('Syarat promosi: yang di-pra-muat harus episode berikutnya', () {
    expect(
      shouldPromotePreload(
        hasPreload: true,
        preloadEpisode: 2,
        currentEpisode: 1,
      ),
      isTrue,
    );
    expect(
      shouldPromotePreload(
        hasPreload: true,
        preloadEpisode: 3,
        currentEpisode: 1,
      ),
      isFalse,
    );
    expect(
      shouldPromotePreload(
        hasPreload: false,
        preloadEpisode: 2,
        currentEpisode: 1,
      ),
      isFalse,
    );
  });
}

/// resolve episode berikutnya menggantung terus, mensimulasikan resolve macet saat start maraton.
class _HangingPlaybackRepository extends MockPlaybackRepository {
  @override
  Future<PlaybackBundle> resolve(String episodeId) {
    return episodeId.endsWith('-ep2')
        ? Completer<PlaybackBundle>().future
        : super.resolve(episodeId);
  }
}

/// Mencatat id episode yang di-resolve, untuk memverifikasi prefetch memang terjadi di desktop.
class _RecordingPlaybackRepository extends MockPlaybackRepository {
  final List<String> resolved = <String>[];

  @override
  Future<PlaybackBundle> resolve(String episodeId) {
    resolved.add(episodeId);
    return super.resolve(episodeId);
  }
}

