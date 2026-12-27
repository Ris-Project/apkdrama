import 'package:apexduanju/data/mock_data.dart';
import 'package:apexduanju/data/repository/mock_repositories.dart';
import 'package:apexduanju/models/drama.dart';
import 'package:apexduanju/player/player_environment.dart';
import 'package:apexduanju/providers/data_providers.dart';
import 'package:apexduanju/screens/player_screen.dart';
import 'package:apexduanju/theme/app_theme.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_platform_player.dart';

/// Kepemilikan tombol spasi putar/pause:
///
/// Saat fokus berada di tombol putar/pause, spasi diproses sekali oleh dua jalur masing-masing
/// (handler HardwareKeyboard + ActivateIntent rantai fokus),
/// tampak sebagai "tekan spasi memutar sebentar lalu berhenti, tekan lagi memutar sebentar lalu berhenti lagi".
/// Setelah diperbaiki satu tekanan hanya mengganti status satu kali.
void main() {
  final Drama drama = mockFeatured.first;
  late List<FakePlatformPlayer> created;

  setUp(() {
    created = <FakePlatformPlayer>[];
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  Future<void> pumpPlayer(
    WidgetTester tester, {
    required Size size,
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
            drama: drama,
            environment: PlayerEnvironment(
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
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();
  }

  testWidgets('Desktop: fokus di tombol putar, spasi sekali tekan hanya berganti sekali', (
    WidgetTester tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    try {
      await pumpPlayer(tester, size: const Size(1280, 720));
      final FakePlatformPlayer player = created.last;
      expect(player.state.playing, isTrue);

      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump();
      expect(
        player.calls.where((String c) => c == 'pause'),
        hasLength(1),
        reason: 'Sekali spasi seharusnya hanya memicu pause sekali',
      );
      expect(player.state.playing, isFalse);

      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump();
      expect(player.calls.where((String c) => c == 'play'), hasLength(2));
      expect(player.state.playing, isTrue, reason: 'Spasi kedua seharusnya memulihkan pemutaran');
      expect(tester.takeException(), isNull);

      // Lepaskan timer seperti auto-hide kontrol lapisan, jika tidak akan ada laporan timersPending saat tes selesai.
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('Potret mobile: tanpa tombol putar di bawah, spasi tetap diambil alih keyboard handler', (
    WidgetTester tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      await pumpPlayer(tester, size: const Size(390, 844));
      final FakePlatformPlayer player = created.last;

      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump();
      expect(player.state.playing, isFalse);
      expect(player.calls.where((String c) => c == 'pause'), hasLength(1));

      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump();
      expect(player.state.playing, isTrue);
      expect(player.calls.where((String c) => c == 'play'), hasLength(2));
      expect(tester.takeException(), isNull);

      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}
