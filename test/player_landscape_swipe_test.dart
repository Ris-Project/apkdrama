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

/// Geser atas-bawah ganti episode di lanskap mobile (issue #32):
///
/// - Geser atas / bawah memakai set ambang dan penilaian lepas yang sama dengan mode potret, hanya melewati ambang baru ganti episode, kalau tidak memantul;
/// - Saat terkunci tidak mengganti episode;
/// - Saat sebelum ganti episode control layer sudah tersembunyi, pause di tengah proses ganti tidak memunculkan control layer;
///   Sebelum ganti episode control layer terlihat (atau pengguna sendiri yang pause): perilaku tidak berubah.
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
    tester.view.physicalSize = size ?? const Size(800, 400);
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

  /// Geser ke atas / ke bawah secara bertahap [delta] (lompatan besar tunggal akan dianggap sebagai getaran di luar batas oleh pengenal).
  Future<void> swipe(WidgetTester tester, Offset delta) async {
    final TestGesture gesture = await tester.startGesture(
      const Offset(400, 200),
    );
    final int steps = 10;
    for (int i = 0; i < steps; i++) {
      await gesture.moveBy(delta / steps.toDouble());
      await tester.pump(const Duration(milliseconds: 16));
    }
    await gesture.up();
    // Submit / animasi bounce setelah melepas (240ms); pada titik ini pergantian episode sudah dimulai, stream baru belum dibuka.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 260));
  }

  int openCount() => created.single.calls
      .where((String call) => call.startsWith('open:'))
      .length;

  double controlsOpacity(WidgetTester tester) => tester
      .widget<AnimatedOpacity>(find.byKey(const Key('player-controls')))
      .opacity;

  /// Make mobile control layer auto-collapse after 2 seconds of playback.
  Future<void> hideControls(WidgetTester tester) async {
    await created.single.play();
    await tester.pump();
    await tester.pump(const Duration(seconds: 4));
    expect(controlsOpacity(tester), 0);
  }

  testWidgets('Lanskap geser atas lewat ambang ganti episode berikutnya, geser bawah balik ke episode sebelumnya', (WidgetTester tester) async {
    await pumpPlayer(tester);
    expect(openCount(), 1);

    await swipe(tester, const Offset(0, -300));
    await settle(tester);
    expect(openCount(), 2, reason: 'Geser atas harus ganti ke episode berikutnya');

    await swipe(tester, const Offset(0, 300));
    await settle(tester);
    expect(openCount(), 3, reason: 'Geser bawah harus balik ke episode sebelumnya');
  });

  testWidgets('Lanskap geser kecil memantul, tidak ganti episode', (WidgetTester tester) async {
    await pumpPlayer(tester);

    // 28% dari 400 tinggi adalah 112: perpindahan tidak cukup dan kecepatan tidak cukup cepat, harus rebound.
    await swipe(tester, const Offset(0, -60));
    await settle(tester);
    expect(openCount(), 1);
  });

  testWidgets('Setelah terkunci geser atas lanskap tidak mengganti episode', (WidgetTester tester) async {
    await pumpPlayer(tester);

    await tester.tap(find.byTooltip('Kunci Lapisan Kontrol'));
    await tester.pump(const Duration(milliseconds: 400));
    await swipe(tester, const Offset(0, -300));
    await settle(tester);
    expect(openCount(), 1, reason: 'Keadaan terkunci menonaktifkan geser ganti episode');
  });

  testWidgets('Saat control layer sudah tersembunyi, tidak memunculkan control layer di tengah ganti episode', (WidgetTester tester) async {
    await pumpPlayer(tester);
    await hideControls(tester);

    await swipe(tester, const Offset(0, -300));
    // Saat membuka stream episode pemutar pertama kali mengirim playing(false): tidak boleh dianggap sebagai jeda oleh pengguna.
    await created.single.pause();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(controlsOpacity(tester), 0, reason: 'Sebelum ganti episode sudah tersembunyi, harus tetap tersembunyi');

    await settle(tester);
    expect(openCount(), 2);

    // Episode baru mulai, kembali ke aturan normal: jeda manual pengguna tetap tampil.
    await created.single.play();
    await tester.pump();
    await created.single.pause();
    await tester.pump();
    expect(controlsOpacity(tester), 1);
  });

  testWidgets('Ganti episode saat control layer terlihat, pause di tengah tetap terlihat', (WidgetTester tester) async {
    await pumpPlayer(tester);
    expect(controlsOpacity(tester), 1);

    await swipe(tester, const Offset(0, -300));
    await created.single.pause();
    await tester.pump();
    expect(controlsOpacity(tester), 1, reason: 'Sebelum ganti episode terlihat, tidak boleh tersembunyi');
    await settle(tester);
    expect(openCount(), 2);
  });
}
