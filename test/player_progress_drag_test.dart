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

/// issue #142: progress bar utama saat digeser tidak boleh mengirim seek berturut-turut.
///
/// Implementasi lama `onHorizontalDragUpdate` seek sekali per event, saat digeser cepat
/// Puluhan sampai ratusan seek per detik ditembakkan berturut, gambar tersendat dan bisa membuat seluruh proses crash.
/// Setelah diperbaiki: saat menggeser hanya preview Thumb lokal, seek dikirim sekali saat lepas; klik sekali juga sekali.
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

  Future<void> pumpPlayer(WidgetTester tester) async {
    tester.view.physicalSize = const Size(800, 400);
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

  List<String> seekCalls() => created.single.calls
      .where((String call) => call.startsWith('seek:'))
      .toList();

  Finder progressBar() => find.byKey(const Key('player-progress-bar'));

  testWidgets('Saat menggeser tidak mengirim seek, saat lepas hanya sekali dan titik jatuhnya benar', (
    WidgetTester tester,
  ) async {
    await pumpPlayer(tester);
    expect(progressBar(), findsOneWidget);
    final int baseline = seekCalls().length;

    final Rect rect = tester.getRect(progressBar());
    final Offset start = Offset(
      rect.left + rect.width * 0.2,
      rect.center.dy,
    );
    final TestGesture gesture = await tester.startGesture(start);
    final int steps = 12;
    final double step = rect.width * 0.6 / steps;
    for (int i = 0; i < steps; i++) {
      await gesture.moveBy(Offset(step, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }

    // Saat drag berlangsung: tidak boleh mengirim seek (implementasi lama di sini sudah mengirim lebih dari sepuluh kali).
    expect(seekCalls().length, baseline, reason: 'Saat menggeser sudah mengirim seek, badai kirim beruntun kambuh');

    await gesture.up();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    final List<String> seeks = seekCalls();
    expect(seeks.length, baseline + 1, reason: 'Melepaskan seharusnya mengirim tepat satu seek');
    // Landing point approx 80% × 120 seconds = 96 seconds (coordinate conversion allows small error margin).
    final Duration position = created.single.state.position;
    expect(
      (position.inSeconds - 96).abs(),
      lessThanOrEqualTo(3),
      reason: 'Titik jatuh lepas seharusnya sekitar 96s, aktual $position',
    );
  });

  testWidgets('Klik progress bar hanya mengirim seek sekali dan melompat putar', (WidgetTester tester) async {
    await pumpPlayer(tester);
    final int baseline = seekCalls().length;

    final Rect rect = tester.getRect(progressBar());
    await tester.tapAt(
      Offset(rect.left + rect.width * 0.5, rect.center.dy),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(seekCalls().length, baseline + 1);
    expect(
      (created.single.state.position.inSeconds - 60).abs(),
      lessThanOrEqualTo(3),
    );
  });

  testWidgets('Selama menggeser progress bar control layer tidak auto-hide, setelah lepas timer berjalan lagi', (
    WidgetTester tester,
  ) async {
    await pumpPlayer(tester);
    await created.single.play();
    await tester.pump();

    double controlsOpacity() => tester
        .widget<AnimatedOpacity>(find.byKey(const Key('player-controls')))
        .opacity;
    expect(controlsOpacity(), 1);

    final Rect rect = tester.getRect(progressBar());
    final TestGesture gesture = await tester.startGesture(
      Offset(rect.left + rect.width * 0.2, rect.center.dy),
    );
    for (int i = 0; i < 4; i++) {
      await gesture.moveBy(Offset(rect.width * 0.1, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await tester.pump(const Duration(seconds: 3));
    expect(controlsOpacity(), 1, reason: 'Selama menahan progress bar control layer tidak auto-hide');

    await gesture.up();
    await tester.pump();
    await tester.pump(const Duration(seconds: 3));
    expect(controlsOpacity(), 0, reason: 'Setelah lepas timer auto-hide pulih');
  });
}
