import 'dart:async';

import 'package:apexduanju/data/mock_data.dart';
import 'package:apexduanju/data/repository/mock_repositories.dart';
import 'package:apexduanju/player/player_environment.dart';
import 'package:apexduanju/providers/data_providers.dart';
import 'package:apexduanju/screens/player_screen.dart';
import 'package:apexduanju/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_platform_player.dart';

/// Penyerahan fokus remote / keyboard di halaman putar:
///
/// Saat control layer tersembunyi wajib mengembalikan fokus ke halaman itu sendiri. Default `_playButtonFocus.unfocus()`
/// kembali ke seluruh FocusScope, subtree tempat [CallbackShortcuts] berada ikut kehilangan fokus, M / F /
/// Esc / tombol arah semuanya mati — di remote terlihat sebagai "setelah menyembunyikan control bar tombol tak merespons".
void main() {
  late List<FakePlatformPlayer> created;

  setUp(() {
    created = <FakePlatformPlayer>[];
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  Future<void> pumpPlayer(WidgetTester tester, {
    FakePlatformPlayer? backend,
    bool waitReady = true,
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
              now: DateTime.now,
              platformPlayerFactory: () {
                final FakePlatformPlayer player = backend ?? FakePlatformPlayer();
                created.add(player);
                return player;
              },
            ),
          ),
        ),
      ),
    );
    for (int i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    if (waitReady) await tester.pumpAndSettle();
  }

  double controlsOpacity(WidgetTester tester) {
    return tester
        .widget<AnimatedOpacity>(find.byKey(const Key('player-controls')))
        .opacity;
  }

  testWidgets('Keluar halaman selama menunggu setelan mulai stream, start lama tidak bo lagi mengirim perintah putar', (tester) async {
    final backend = _DelayedRatePlayer();
    await pumpPlayer(tester, backend: backend, waitReady: false);
    expect(backend.entered, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    final before = backend.calls.where((call) => call == 'play').length;
    backend.rateGate.complete();
    await tester.pumpAndSettle();
    expect(backend.calls.where((call) => call == 'play').length, before);
  });

  testWidgets('Setelah control layer auto-sembunyi fokus kembali ke halaman, shortcut tetap berfungsi', (WidgetTester tester) async {
    await pumpPlayer(tester);
    final FakePlatformPlayer player = created.single;

    // Saat kontrol muncul, fokus berada pada tombol 'Putar / Jeda' (objek langsung tombol OK remote).
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      'player.playPause',
    );

    final pageFocus = find.byWidgetPredicate((widget) =>
        widget is Focus && widget.focusNode?.debugLabel == 'player.page');
    expect(tester.widget<Focus>(pageFocus).skipTraversal, isTrue,
        reason: 'Halaman hanya menjadi host fokus setelah kontrol disembunyikan, tidak boleh jadi titik jatuh layar penuh traversal arah');

    await player.play();
    await tester.pump();
    await tester.pump(const Duration(seconds: 4));
    expect(controlsOpacity(tester), 0, reason: 'Sedang memutar control layer seharusnya sudah auto-sembunyi');

    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      'player.page',
      reason: 'Setelah tersembunyi fokus harus kembali ke node halaman, bukan tertinggal di tombol yang tak terlihat',
    );

    // Hanya M yang ditangani oleh CallbackShortcuts: tidak akan merespons jika fokus tidak ada di subtree halaman.
    await tester.sendKeyEvent(LogicalKeyboardKey.keyM);
    await tester.pump();
    expect(player.state.volume, 0, reason: 'M harus mute');
  });

  testWidgets('Layout compact ponsel tanpa tombol putar: setelah control layer muncul ulang Space tetap bisa memulihkan', (
    WidgetTester tester,
  ) async {
    await pumpPlayer(tester, size: const Size(390, 844));
    final FakePlatformPlayer player = created.single;
    expect(player.state.playing, isTrue, reason: 'Preview sudah mulai memutar');
    // Saat pemutaran di mobile, lapisan kontrol otomatis terlipat setelah 2 detik: tunggu benar-benar terlipat, lalu uji Space.
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(controlsOpacity(tester), 0, reason: 'Sedang memutar control layer sudah auto-sembunyi');

    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pump();
    expect(player.state.playing, isFalse, reason: 'Space harus pause');
    expect(controlsOpacity(tester), 1, reason: 'Setelah pause control layer muncul ulang');
    //layout compact tidak memiliki tombol putar/jeda di bagian bawah, fokus tidak ada tempatnya (ponsel dengan keyboard eksternal).
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      isNot('player.playPause'),
      reason: 'Layout compact tidak boleh punya fokus tombol putar',
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pump();
    expect(player.state.playing, isTrue, reason: 'Saat control layer terlihat Space juga wajib bisa memulihkan pemutaran');
    expect(tester.takeException(), isNull);
  });

  testWidgets('TV layar lebar: saat control layer terlihat OK diserahkan ke tombol putar fokus, hanya berganti sekali', (
    WidgetTester tester,
  ) async {
    await pumpPlayer(tester);
    final FakePlatformPlayer player = created.single;
    expect(player.state.playing, isTrue);
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      'player.playPause',
      reason: 'Saat control layer muncul fokus jatuh di tombol putar',
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
    expect(player.state.playing, isFalse, reason: 'OK pause sekali');
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      'player.playPause',
      reason: 'Saat control layer terlihat fokus tetap di tombol putar',
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
    expect(
      player.state.playing,
      isTrue,
      reason: 'OK memulihkan sekali: tidak boleh hardware layer dan tombol fokus masing-masing berganti sekali',
    );
    expect(tester.takeException(), isNull);
  });
}

class _DelayedRatePlayer extends FakePlatformPlayer {
  final rateGate = Completer<void>();
  bool entered = false;

  @override
  Future<void> setRate(double rate) async {
    await super.setRate(rate);
    entered = true;
    await rateGate.future;
  }
}
