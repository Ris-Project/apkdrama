import 'package:apexduanju/data/mock_data.dart';
import 'package:apexduanju/data/repository/mock_repositories.dart';
import 'package:apexduanju/player/player_environment.dart';
import 'package:apexduanju/providers/data_providers.dart';
import 'package:apexduanju/screens/player_screen.dart';
import 'package:apexduanju/theme/app_theme.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_clock.dart';
import 'support/fake_platform_player.dart';

/// Pembagian aliran sumber klik:
/// - Mouse mempertahankan semantik desktop, klik sekali langsung ganti putar/pause;
/// - Sentuhan/stylus reuse semantik lanskap mobile, klik sekali tampil/sembunyi control bar, klik dua kali ganti putar;
/// - Event mouse hasil sintesis sentuhan Windows di-dedup menurut posisi dan jendela waktu, sentuhan asli diprioritaskan.
void main() {
  late List<FakePlatformPlayer> created;

  setUp(() {
    created = <FakePlatformPlayer>[];
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  Future<void> settle(WidgetTester tester) async {
    for (int i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    await tester.pumpAndSettle();
  }

  Future<void> pumpPlayer(
    WidgetTester tester, {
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
            MockPlaybackRepository(),
          ),
          rankRepositoryProvider.overrideWithValue(MockRankRepository()),
        ],
        child: MaterialApp(
          theme: AppTheme.light,
          home: PlayerScreen(
            drama: mockHero,
            environment: PlayerEnvironment(
              now: FakeClock().now,
              platformPlayerFactory: () {
                final FakePlatformPlayer player = FakePlatformPlayer();
                created.add(player);
                return player;
              },
            ),
          ),
        ),
      ),
    );
    await settle(tester);
  }

  double controlsOpacity(WidgetTester tester) => tester
      .widget<AnimatedOpacity>(find.byKey(const Key('player-controls')))
      .opacity;

  const Offset screenCenter = Offset(640, 360);

  testWidgets('Desktop klik mouse langsung ganti putar, tidak memakai semantik control bar sentuhan', (tester) async {
    await pumpPlayer(tester);
    await created.single.play();
    await tester.pump();
    await tester.pump(const Duration(seconds: 4));
    expect(controlsOpacity(tester), 0);

    final TestGesture mouse = await tester.createGesture(
      kind: PointerDeviceKind.mouse,
    );
    await mouse.addPointer(location: screenCenter);
    await mouse.down(screenCenter);
    await mouse.up();
    addTearDown(mouse.removePointer);
    await tester.pump();

    expect(created.single.state.playing, isFalse, reason: 'Klik mouse langsung ganti ke pause');
    expect(controlsOpacity(tester), 1, reason: 'Setelah pause control bar selalu tampil');
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('Desktop sentuhan klik sekali tampil/sembunyi control bar, menunggu jendela klik ganda', (tester) async {
    await pumpPlayer(tester);
    await created.single.play();
    await tester.pump();
    await tester.pump(const Duration(seconds: 4));
    expect(controlsOpacity(tester), 0);

    await tester.tapAt(screenCenter);
    await tester.pump(const Duration(milliseconds: 100));
    expect(controlsOpacity(tester), 0, reason: 'Perlu menunggu jendela penilaian klik ganda');
    expect(created.single.state.playing, isTrue);

    await tester.pump(const Duration(milliseconds: 400));
    expect(controlsOpacity(tester), 1, reason: 'Sentuhan klik sekali memunculkan control bar');
    expect(created.single.state.playing, isTrue, reason: 'Sentuhan klik sekali tidak mengganti pemutaran');

    await tester.tapAt(screenCenter);
    await tester.pump(const Duration(milliseconds: 400));
    expect(controlsOpacity(tester), 0, reason: 'Klik sekali lagi menyembunyikan control layer');
    expect(created.single.state.playing, isTrue);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('Desktop sentuhan klik dua kali mengganti pemutaran', (tester) async {
    await pumpPlayer(tester);
    await created.single.play();
    await tester.pump();
    await tester.pump(const Duration(seconds: 4));
    expect(controlsOpacity(tester), 0);

    await tester.tapAt(screenCenter);
    await tester.pump(const Duration(milliseconds: 120));
    await tester.tapAt(screenCenter);
    await tester.pump(const Duration(milliseconds: 400));

    expect(created.single.state.playing, isFalse, reason: 'Sentuhan klik dua kali ganti ke pause');
    expect(controlsOpacity(tester), 1, reason: 'Setelah pause control bar selalu tampil');
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('Stylus klik sekali reuse semantik tampil/sembunyi control bar sentuhan', (tester) async {
    await pumpPlayer(tester);
    await created.single.play();
    await tester.pump();
    await tester.pump(const Duration(seconds: 4));
    expect(controlsOpacity(tester), 0);

    final TestGesture stylus = await tester.createGesture(
      kind: PointerDeviceKind.stylus,
    );
    await stylus.addPointer(location: screenCenter);
    await stylus.down(screenCenter);
    await stylus.up();
    addTearDown(stylus.removePointer);
    await tester.pump(const Duration(milliseconds: 400));

    expect(controlsOpacity(tester), 1, reason: 'Stylus klik sekali memunculkan control bar');
    expect(created.single.state.playing, isTrue, reason: 'Stylus klik sekali tidak mengganti pemutaran');
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('Event mouse sintesis sentuhan Windows di-dedup menurut jendela posisi-waktu', (tester) async {
    await pumpPlayer(tester);
    await created.single.play();
    await tester.pump();
    await tester.pump(const Duration(seconds: 4));
    expect(controlsOpacity(tester), 0);

    // Setelah klik sentuhan asli, sistem akan secara otomatis mensintesis klik mouse di posisi yang sama.
    await tester.tapAt(screenCenter);
    final TestGesture mouse = await tester.createGesture(
      kind: PointerDeviceKind.mouse,
    );
    await mouse.addPointer(location: screenCenter);
    await mouse.down(screenCenter);
    await mouse.up();
    addTearDown(mouse.removePointer);
    await tester.pump(const Duration(milliseconds: 400));

    expect(
      created.single.state.playing,
      isTrue,
      reason: 'Klik mouse sintesis tidak boleh salah menilai klik sentuhan sebagai ganti putar desktop',
    );
    expect(controlsOpacity(tester), 1, reason: 'Menampilkan control layer dengan semantik klik tunggal sentuhan nyata');
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('Klik mouse sintesis yang tiba saat sentuhan ditekan juga mengalah pada sentuhan nyata', (tester) async {
    await pumpPlayer(tester);
    await created.single.play();
    await tester.pump();
    await tester.pump(const Duration(seconds: 4));
    expect(controlsOpacity(tester), 0);

    final TestGesture touch = await tester.startGesture(screenCenter);
    final TestGesture mouse = await tester.createGesture(
      kind: PointerDeviceKind.mouse,
    );
    await mouse.addPointer(location: screenCenter);
    await mouse.down(screenCenter);
    await mouse.up();
    addTearDown(mouse.removePointer);
    await tester.pump();
    expect(created.single.state.playing, isTrue);
    expect(controlsOpacity(tester), 0);

    await touch.up();
    await tester.pump(const Duration(milliseconds: 400));
    expect(created.single.state.playing, isTrue);
    expect(controlsOpacity(tester), 1, reason: 'Klik sentuhan nyata memunculkan control bar');
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('Saat pause klik sentuhan tidak menyembunyikan control bar', (tester) async {
    await pumpPlayer(tester);
    await created.single.play();
    await tester.pump();

    final TestGesture mouse = await tester.createGesture(
      kind: PointerDeviceKind.mouse,
    );
    await mouse.addPointer(location: screenCenter);
    await mouse.down(screenCenter);
    await mouse.up();
    addTearDown(mouse.removePointer);
    await tester.pump();
    expect(created.single.state.playing, isFalse);
    expect(controlsOpacity(tester), 1);

    await tester.tapAt(screenCenter);
    await tester.pump(const Duration(milliseconds: 400));
    expect(created.single.state.playing, isFalse);
    expect(controlsOpacity(tester), 1, reason: 'Saat pause control bar selalu tampil, klik sentuhan tidak menyembunyikannya');
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('Tablet Android sentuhan: klik sekali tampil/sembunyi control bar, klik dua kali ganti putar', (tester) async {
    await pumpPlayer(tester, size: const Size(1024, 768));
    await created.single.play();
    await tester.pump();
    await tester.pump(const Duration(seconds: 4));
    expect(controlsOpacity(tester), 0);

    const Offset tabletCenter = Offset(512, 384);
    await tester.tapAt(tabletCenter);
    await tester.pump(const Duration(milliseconds: 400));
    expect(controlsOpacity(tester), 1, reason: 'Tablet sentuhan klik sekali memunculkan control layer');
    expect(created.single.state.playing, isTrue);

    await tester.tapAt(tabletCenter);
    await tester.pump(const Duration(milliseconds: 400));
    expect(controlsOpacity(tester), 0, reason: 'Klik sekali lagi menyembunyikan control layer');

    await tester.tapAt(tabletCenter);
    await tester.pump(const Duration(milliseconds: 120));
    await tester.tapAt(tabletCenter);
    await tester.pump(const Duration(milliseconds: 400));
    expect(created.single.state.playing, isFalse, reason: 'Tablet sentuhan klik dua kali ganti ke pause');
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('Setelah jendela dedup sentuhan berakhir, klik mouse nyata tetap efektif', (tester) async {
    await pumpPlayer(tester);
    await created.single.play();
    await tester.pump();
    await tester.pump(const Duration(seconds: 4));
    expect(controlsOpacity(tester), 0);

    await tester.tapAt(screenCenter);
    await tester.pump(const Duration(milliseconds: 400));
    expect(created.single.state.playing, isTrue);
    expect(controlsOpacity(tester), 1);

    final TestGesture mouse = await tester.createGesture(
      kind: PointerDeviceKind.mouse,
    );
    await mouse.addPointer(location: screenCenter);
    await mouse.down(screenCenter);
    await mouse.up();
    addTearDown(mouse.removePointer);
    await tester.pump();
    expect(
      created.single.state.playing,
      isFalse,
      reason: 'Setelah jendela waktu berakhir, klik mouse nyata tidak tertelan salah',
    );
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('Satu sentuhan hanya menelan satu klik mouse sintesis', (tester) async {
    await pumpPlayer(tester);
    await created.single.play();
    await tester.pump();
    await tester.pump(const Duration(seconds: 4));
    expect(controlsOpacity(tester), 0);

    await tester.tapAt(screenCenter);
    final TestGesture mouse = await tester.createGesture(
      kind: PointerDeviceKind.mouse,
    );
    await mouse.addPointer(location: screenCenter);
    addTearDown(mouse.removePointer);
    await mouse.down(screenCenter);
    await mouse.up();
    await tester.pump();
    expect(created.single.state.playing, isTrue, reason: 'Klik mouse sintesis diabaikan');

    await mouse.down(screenCenter);
    await mouse.up();
    await tester.pump();
    expect(
      created.single.state.playing,
      isFalse,
      reason: 'Klik mouse nyata yang langsung menyusul tetap bisa mengganti pemutaran',
    );
    // Batalkan timer 320ms tunggu klik sentuh; status jeda tidak boleh menutup bilah kontrol.
    await tester.pump(const Duration(milliseconds: 400));
    expect(created.single.state.playing, isFalse);
    expect(controlsOpacity(tester), 1);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('Klik mouse membatalkan klik sentuhan yang belum dituang', (tester) async {
    await pumpPlayer(tester);
    await created.single.pause();
    await tester.pump();
    expect(created.single.state.playing, isFalse);
    expect(controlsOpacity(tester), 1);

    // Saat terjeda, sentuh layar sekali, program tunggu 320ms buat cek double click; mouse klik di dalam window
    // Pulihkan pemutaran di posisi lain (hindari duplikasi mouse pada posisi yang sama), sentuhan tunggal tidak boleh lagi sampai ke bawah.
    await tester.tapAt(screenCenter);
    await tester.pump(const Duration(milliseconds: 100));
    final TestGesture mouse = await tester.createGesture(
      kind: PointerDeviceKind.mouse,
    );
    await mouse.addPointer(location: const Offset(300, 200));
    await mouse.down(const Offset(300, 200));
    await mouse.up();
    addTearDown(mouse.removePointer);
    await tester.pump();
    expect(created.single.state.playing, isTrue, reason: 'Klik mouse memulihkan pemutaran');
    expect(controlsOpacity(tester), 1);

    await tester.pump(const Duration(milliseconds: 400));
    expect(
      controlsOpacity(tester),
      1,
      reason: 'Klik sentuhan yang dibatalkan klik mouse tidak boleh dituang belakangan menyembunyikan control layer',
    );

    await tester.pump(const Duration(seconds: 3));
    expect(controlsOpacity(tester), 0, reason: 'Sedang memutar auto-hide normal dengan timeout 3 detik');
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('Klik mouse nyata pada posisi sama setelah sentuhan tidak dibuang dedup', (tester) async {
    await pumpPlayer(tester);
    await created.single.pause();
    await tester.pump();
    expect(created.single.state.playing, isFalse);
    expect(controlsOpacity(tester), 1);

    // Setelah klik sentuh, Windows memindahkan koordinat mouse ke posisi sentuh; nanti klik mouse nyata di posisi sama.
    await tester.tapAt(screenCenter);
    await tester.pump(const Duration(milliseconds: 120));
    final TestGesture mouse = await tester.createGesture(
      kind: PointerDeviceKind.mouse,
    );
    await mouse.addPointer(location: screenCenter);
    await mouse.down(screenCenter);
    await mouse.up();
    addTearDown(mouse.removePointer);
    await tester.pump();
    expect(
      created.single.state.playing,
      isTrue,
      reason: 'Klik mouse nyata pada posisi sama tidak boleh tertelan dedup mouse sintesis',
    );
    expect(controlsOpacity(tester), 1);

    await tester.pump(const Duration(milliseconds: 400));
    expect(
      controlsOpacity(tester),
      1,
      reason: 'Klik mouse membatalkan klik sentuhan tertunda, control bar dipertahankan menurut aturan sedang-memutar sampai timeout',
    );
    await tester.pump(const Duration(seconds: 3));
    expect(controlsOpacity(tester), 0, reason: 'Sedang memutar auto-hide normal dengan timeout 3 detik');
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
}
