import 'package:apexduanju/app_state/boss_key_prefs.dart';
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

/// Boss key (issue #159): Ctrl+Alt+B tekan pertama → auto pause (bila preferensi aktif);
/// Tekan → kedua kali lanjut memutar. Show/hide jendela lewat kanal native/window_manager, widget test
/// Tanpa implementasi plugin hanya menulis log, tidak memengaruhi asersi pause/lanjut.
void main() {
  final Drama drama = mockFeatured.first;
  late List<FakePlatformPlayer> created;

  setUp(() {
    created = <FakePlatformPlayer>[];
    SharedPreferences.setMockInitialValues(<String, Object>{});
    bossKeyEnabledNotifier.value = true;
    bossAutoStopNotifier.value = true;
    bossKeyComboNotifier.value = BossKeyCombo.defaultCombo;
    // Platform channel tanpa mock di widget test selalu hang (boss key window_manager
    // Sembunyikan/pulihkan, pendaftaran/pencabutan boss_key menunggu); pasang implementasi kosong untuk dua saluran,
    // register kembali false berarti hotkey global asli tidak tersedia, jalur dalam aplikasi digunakan. 
    final TestDefaultBinaryMessenger messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      const MethodChannel('window_manager'),
      (MethodCall call) async => null,
    );
    messenger.setMockMethodCallHandler(
      const MethodChannel('apexduanju/boss_key'),
      (MethodCall call) async => call.method == 'register' ? false : null,
    );
  });

  tearDown(() {
    final TestDefaultBinaryMessenger messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      const MethodChannel('window_manager'),
      null,
    );
    messenger.setMockMethodCallHandler(
      const MethodChannel('apexduanju/boss_key'),
      null,
    );
  });

  tearDown(() {
    bossKeyEnabledNotifier.value = true;
    bossAutoStopNotifier.value = true;
    bossKeyComboNotifier.value = BossKeyCombo.defaultCombo;
  });

  Future<void> runDesktop(
    WidgetTester tester,
    Future<void> Function() body,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    try {
      await body();
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  }

  Future<void> pumpDesktopPlayer(WidgetTester tester) async {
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

  Future<void> pressBossKey(
    WidgetTester tester, [
    LogicalKeyboardKey key = LogicalKeyboardKey.keyB,
  ]) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
    await tester.sendKeyDownEvent(key);
    await tester.sendKeyUpEvent(key);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump(const Duration(milliseconds: 100));
    //saat boot, Mock resolve untuk _prefetchNext memiliki timer palsu 400ms, tidak dipompa hingga selesai
    // Akhir pengujian akan melaporkan pending timer (tidak berhubungan dengan boss key).
    await tester.pump(const Duration(milliseconds: 600));
  }

  testWidgets('Loop boss key: tekan pertama pause, tekan lagi lanjut', (WidgetTester tester) async {
    await runDesktop(tester, () async {
      await pumpDesktopPlayer(tester);
      final FakePlatformPlayer player = created.last;
      expect(player.state.playing, isTrue);
      final int before = player.calls.length;

      await pressBossKey(tester);
      expect(player.calls.sublist(before), contains('pause'));
      expect(player.state.playing, isFalse);

      await pressBossKey(tester);
      expect(player.calls.sublist(before), contains('play'));
      expect(player.state.playing, isTrue);
    });
  });

  testWidgets('Kombinasi kustom efektif dan kombinasi default tak lagi terpicu (kombinasi tidak di-hardcode)', (
    WidgetTester tester,
  ) async {
    await runDesktop(tester, () async {
      bossKeyComboNotifier.value = const BossKeyCombo(
        key: LogicalKeyboardKey.keyK,
        control: true,
        alt: true,
      );
      await pumpDesktopPlayer(tester);
      final FakePlatformPlayer player = created.last;
      final int before = player.calls.length;

      // Ctrl+Alt+B default bukan lagi boss key.
      await pressBossKey(tester, LogicalKeyboardKey.keyB);
      expect(player.calls.sublist(before), isNot(contains('pause')));

      await pressBossKey(tester, LogicalKeyboardKey.keyK);
      expect(player.calls.sublist(before), contains('pause'));
      expect(player.state.playing, isFalse);

      await pressBossKey(tester, LogicalKeyboardKey.keyK);
      expect(player.calls.sublist(before), contains('play'));
      expect(player.state.playing, isTrue);
    });
  });

  testWidgets('Auto pause mati, boss key tidak menyentuh status pemutaran', (WidgetTester tester) async {
    await runDesktop(tester, () async {
      bossAutoStopNotifier.value = false;
      await pumpDesktopPlayer(tester);
      final FakePlatformPlayer player = created.last;
      final int before = player.calls.length;

      await pressBossKey(tester);
      await pressBossKey(tester);

      expect(player.calls.sublist(before), isNot(contains('pause')));
      expect(player.calls.sublist(before), isNot(contains('play')));
      expect(player.state.playing, isTrue);
    });
  });

  testWidgets('Toggle utama boss key mati, kombinasi tanpa efek', (WidgetTester tester) async {
    await runDesktop(tester, () async {
      bossKeyEnabledNotifier.value = false;
      await pumpDesktopPlayer(tester);
      final FakePlatformPlayer player = created.last;
      final int before = player.calls.length;

      await pressBossKey(tester);

      expect(player.calls.sublist(before), isNot(contains('pause')));
      expect(player.state.playing, isTrue);
    });
  });
}
