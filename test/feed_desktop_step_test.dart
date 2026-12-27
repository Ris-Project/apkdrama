import 'package:apexduanju/data/repository/mock_repositories.dart';
import 'package:apexduanju/player/player_environment.dart';
import 'package:apexduanju/providers/data_providers.dart';
import 'package:apexduanju/screens/watch_feed_screen.dart';
import 'package:apexduanju/theme/app_theme.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_clock.dart';
import 'support/fake_platform_player.dart';

/// Feed "Nonton Drama" desktop: satu geser roda mouse, satu tekan tombol arah semuanya harus mengganti satu halaman penuh ke drama berikutnya,
/// bukan dulu menggulung sepotong lalu PageScrollPhysics menempelkannya.
void main() {
  late FakeClock clock;

  setUp(() {
    clock = FakeClock();
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  /// Penutup platform desktop harus dikembalikan di dalam badan kasus uji: kerangka kerja tes memeriksa saat kasus uji berakhir
  /// apakah variabel debug foundation diubah, setelah tearDown.
  void desktopTest(
    String description,
    Future<void> Function(WidgetTester tester) body,
  ) {
    testWidgets(description, (WidgetTester tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      try {
        await body(tester);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  }

  PlayerEnvironment environment() {
    return PlayerEnvironment(
      now: clock.now,
      platformPlayerFactory: () => FakePlatformPlayer(),
    );
  }

  Future<void> pumpFeed(WidgetTester tester) async {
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
          home: WatchFeedScreen(environment: environment()),
        ),
      ),
    );
    for (int i = 0; i < 14; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    await tester.pumpAndSettle();
  }

  /// Pergantian halaman memicu parsing bagian berikutnya (repo mock dengan delay 400ms), jalankan timer hingga selesai.
  /// Jika tidak, kerangka kerja akan melaporkan 'timer masih tertunda saat selesainya pengujian'.
  Future<void> drain(WidgetTester tester) async {
    for (int i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    await tester.pumpAndSettle();
  }

  PageController controllerOf(WidgetTester tester) =>
      tester.widget<PageView>(find.byType(PageView)).controller!;

  Future<void> scrollWheel(WidgetTester tester, double dy) async {
    final TestPointer pointer = TestPointer(1, PointerDeviceKind.mouse);
    final Offset center = tester.getCenter(find.byType(PageView));
    await tester.sendEventToBinding(pointer.hover(center));
    await tester.sendEventToBinding(pointer.scroll(Offset(0, dy)));
    await tester.pumpAndSettle();
  }

  desktopTest('Satu geseran roda mouse mengganti satu halaman penuh ke drama berikutnya', (WidgetTester tester) async {
    await pumpFeed(tester);
    expect(controllerOf(tester).page, moreOrLessEquals(0));

    await scrollWheel(tester, 100);

    expect(controllerOf(tester).page, moreOrLessEquals(1));
    await drain(tester);
    expect(tester.takeException(), isNull);
  });

  desktopTest('Roda mouse berlawanan mengganti satu halaman penuh balik ke drama sebelumnya', (WidgetTester tester) async {
    await pumpFeed(tester);
    await scrollWheel(tester, 100);
    expect(controllerOf(tester).page, moreOrLessEquals(1));

    await scrollWheel(tester, -100);

    expect(controllerOf(tester).page, moreOrLessEquals(0));
    await drain(tester);
    expect(tester.takeException(), isNull);
  });

  desktopTest('Tombol arah ↓ / ↑ mengganti satu halaman penuh', (WidgetTester tester) async {
    await pumpFeed(tester);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(controllerOf(tester).page, moreOrLessEquals(1));

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(controllerOf(tester).page, moreOrLessEquals(0));
    await drain(tester);
    expect(tester.takeException(), isNull);
  });
}
