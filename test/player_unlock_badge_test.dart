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

/// Badge unlock keadaan terkunci seragam show/hide menurut "aktivitas + timeout":
/// Desktop dan mobile sama-sama menampilkan badge setelah terkunci, auto-hide saat timeout,
/// Aktivitas pengguna apa pun memunculkan kembali dan mereset timer, hover di badge tidak membekukan timer.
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

  Future<void> pumpPlayer(WidgetTester tester, {required Size size}) async {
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

  Finder unlockBadge() => find.byTooltip('Buka Kunci');

  double controlsOpacity(WidgetTester tester) => tester
      .widget<AnimatedOpacity>(find.byKey(const Key('player-controls')))
      .opacity;

  testWidgets('Desktop setelah terkunci badge unlock tampil menurut aktivitas dan timeout sembunyi 5 detik', (tester) async {
    await pumpPlayer(tester, size: const Size(1280, 720));
    await created.single.play();
    await tester.pump();
    final TestGesture mouse = await tester.createGesture(
      kind: PointerDeviceKind.mouse,
    );
    await mouse.addPointer(location: const Offset(640, 360));
    addTearDown(mouse.removePointer);

    await tester.tap(find.byTooltip('Kunci Lapisan Kontrol'));
    await tester.pump();
    expect(unlockBadge(), findsOneWidget, reason: 'Setelah terkunci dulu menampilkan badge unlock');

    // Saat pointer berada di ikon dan diam: tidak lagi membekukan timer sembunyi secara permanen seperti logika lama.
    final Offset badgeCenter = tester.getCenter(unlockBadge());
    await mouse.moveTo(badgeCenter);
    await tester.pump();
    expect(unlockBadge(), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
    expect(unlockBadge(), findsOneWidget, reason: 'Tetap tampil sebelum timeout 5 detik');
    await tester.pump(const Duration(seconds: 2));
    expect(unlockBadge(), findsNothing, reason: 'Kursor berhenti diam di badge tetap timeout sembunyi 5 detik');

    // Aktivitas mouse mengaktifkan kembali dan mengatur ulang timer.
    await mouse.moveTo(const Offset(640, 360));
    await tester.pump();
    expect(unlockBadge(), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
    expect(unlockBadge(), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    expect(unlockBadge(), findsNothing);

    // Mengklik area aktivasi juga dapat memunculkan lencana.
    await tester.tapAt(const Offset(640, 360));
    await tester.pump();
    expect(unlockBadge(), findsOneWidget);

    await tester.tap(unlockBadge());
    await tester.pump();
    expect(unlockBadge(), findsNothing);
    expect(controlsOpacity(tester), 1, reason: 'Setelah unlock desktop control bar dipulihkan');
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('Lanskap mobile badge kunci terkunci tampil menurut aktivitas dan timeout sembunyi 5 detik', (tester) async {
    await pumpPlayer(tester, size: const Size(800, 400));
    await created.single.play();
    await tester.pump();

    await tester.tap(find.byTooltip('Kunci Lapisan Kontrol'));
    await tester.pump();
    expect(unlockBadge(), findsOneWidget, reason: 'Setelah terkunci dulu menampilkan badge unlock');

    await tester.pump(const Duration(seconds: 4));
    expect(unlockBadge(), findsOneWidget, reason: 'Tetap tampil sebelum timeout 5 detik');
    await tester.pump(const Duration(seconds: 2));
    expect(unlockBadge(), findsNothing, reason: 'Mobile dan desktop seragam badge auto-hide setelah 5 detik');

    // Mengklik area aktivasi kembali untuk memunculkan lencana.
    await tester.tapAt(const Offset(400, 200));
    await tester.pump();
    expect(unlockBadge(), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
    expect(unlockBadge(), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    expect(unlockBadge(), findsNothing);

    await tester.tapAt(const Offset(400, 200));
    await tester.pump();
    expect(unlockBadge(), findsOneWidget);
    await tester.tap(unlockBadge());
    await tester.pump();
    expect(unlockBadge(), findsNothing);
    expect(controlsOpacity(tester), 1, reason: 'Setelah unlock mobile, umpan balik menampilkan control bar');
    await tester.pump(const Duration(seconds: 3));
    expect(controlsOpacity(tester), 0, reason: 'Setelah unlock saat memutar, control bar auto-hide dengan timeout 2 detik');
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('Setelah pause terkunci badge unlock selalu tampil, setelah pemutaran pulih timeout sembunyi kembali berlaku', (tester) async {
    await pumpPlayer(tester, size: const Size(1280, 720));
    await created.single.pause();
    await tester.pump();

    await tester.tap(find.byTooltip('Kunci Lapisan Kontrol'));
    await tester.pump();
    expect(unlockBadge(), findsOneWidget);

    await tester.pump(const Duration(seconds: 8));
    expect(unlockBadge(), findsOneWidget, reason: 'Badge unlock keadaan pause tidak auto-hide');

    await created.single.play();
    await tester.pump();
    await tester.pump(const Duration(seconds: 4));
    expect(unlockBadge(), findsOneWidget, reason: 'Setelah pemutaran pulih tetap tampil dalam 5 detik');
    await tester.pump(const Duration(seconds: 2));
    expect(unlockBadge(), findsNothing, reason: 'Setelah pemutaran pulih mengembalikan timeout sembunyi 5 detik');
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
}
