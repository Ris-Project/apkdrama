import 'package:apexduanju/data/mock_data.dart';
import 'package:apexduanju/data/repository/mock_repositories.dart';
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

/// Memutar sumber lanskap dalam potret: di kanan letterbox bawah gambar ada pintu masuk "Layar Penuh" permanen.
///
/// - Muncul saat sumber lebih lebar dari layar (sumber lanskap), dan tidak ikut tersembunyi otomatis bersama control layer;
/// - Saat sumber video sendiri potret (gambar memenuhi layar) tidak muncul — tidak ada letterbox untuk ditempati, juga tidak perlu info.
void main() {
  late List<FakePlatformPlayer> created;

  setUp(() {
    created = <FakePlatformPlayer>[];
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  /// mock repository dengan delay sengaja, sebelum membuka stream harus menunggu satu frame lalu 350ms: maju waktu yang cukup.
  Future<void> settle(WidgetTester tester) async {
    for (int i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    await tester.pumpAndSettle();
  }

  Future<void> pumpPlayer(WidgetTester tester, {Size? size}) async {
    tester.view.physicalSize = size ?? const Size(390, 844);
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

  final Finder hint = find.byKey(const Key('portrait-fullscreen-hint'));

  testWidgets('Sumber lanskap diputar potret menampilkan pintu masuk layar penuh, ketuk masuk layar penuh', (WidgetTester tester) async {
    await pumpPlayer(tester);
    created.single.emitVideoSize(1280, 720);
    // Ukuran datang dari stream → setState, perlu menunggu satu frame lagi untuk membangun ulang masuk/keluar.
    await tester.pumpAndSettle();

    expect(hint, findsOneWidget);
    // Pintu masuk tetap ada: setelah kontrol otomatis menyembunyikan, ia tetap ada.
    await created.single.play();
    await tester.pump();
    await tester.pump(const Duration(seconds: 4));
    expect(
      tester
          .widget<AnimatedOpacity>(find.byKey(const Key('player-controls')))
          .opacity,
      0,
      reason: 'Control layer seharusnya sudah auto-sembunyi',
    );
    expect(hint, findsOneWidget, reason: 'Pintu masuk layar penuh tidak ikut tersembunyi bersama control layer');

    await tester.tap(hint);
    await settle(tester);
    expect(find.byTooltip('Keluar Layar Penuh'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Sumber potret tidak menampilkan pintu masuk layar penuh', (WidgetTester tester) async {
    await pumpPlayer(tester);
    created.single.emitVideoSize(720, 1280);
    await tester.pumpAndSettle();

    expect(hint, findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Ponsel lanskap tidak menampilkan pintu masuk ini (lanskap sudah ada tombol layar penuh bawah)', (WidgetTester tester) async {
    await pumpPlayer(tester, size: const Size(844, 390));
    created.single.emitVideoSize(1280, 720);
    await tester.pumpAndSettle();

    expect(hint, findsNothing);
    expect(tester.takeException(), isNull);
  });
}
