import 'package:apexduanju/app_state/playback_prefs.dart';
import 'package:apexduanju/data/mock_data.dart';
import 'package:apexduanju/data/repository/mock_repositories.dart';
import 'package:apexduanju/models/drama.dart';
import 'package:apexduanju/player/player_environment.dart';
import 'package:apexduanju/providers/data_providers.dart';
import 'package:apexduanju/screens/player_screen.dart';
import 'package:apexduanju/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'support/fake_platform_player.dart';

/// Regresi urutan klik halaman putar: klik tunggal/ganda terpisah, klik ganda tidak terpecah jadi dua klik tunggal.
///
/// Asersi memakai apakah "tombol pintu masuk kunci" (tooltip 'Kunci Lapisan Kontrol') ada di tree — mobile
/// dirender saat lanskap/potret dan control layer terlihat, pas dipakai sebagai probe keterlihatan control layer.
void main() {
  final Drama drama = mockFeatured.first;
  late FakePlatformPlayer created;

  setUp(() {
    portraitControlsModeNotifier.value = kDefaultPortraitControlsMode;
  });

  // di widget test, defaultTargetPlatform defaultnya adalah android, tidak perlu ditimpa.

  Future<void> pumpPlayer(WidgetTester tester, Size size) async {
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
          darkTheme: AppTheme.dark,
          home: PlayerScreen(
            drama: drama,
            environment: PlayerEnvironment(
              now: DateTime.now,
              platformPlayerFactory: () {
                created = FakePlatformPlayer();
                return created;
              },
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();
  }

  Finder lockEntry() => find.byTooltip('Kunci Lapisan Kontrol');

  /// Probe visibilitas lapisan kontrol: baca opacity aktual dari AnimatedOpacity yang membungkus titik masuk yang dikunci
  /// (Kontrol disembunyikan, widget tetap di tree dengan opacity=0 dan tidak menerima input pointer).
  bool controlsVisible(WidgetTester tester) {
    final Finder wrapper = find
        .ancestor(of: lockEntry(), matching: find.byType(AnimatedOpacity))
        .first;
    return tester.widget<AnimatedOpacity>(wrapper).opacity > 0.5;
  }

  testWidgets('Lanskap klik sekali ganti control bar, berlaku setelah 320ms', (WidgetTester tester) async {
    await pumpPlayer(tester, const Size(800, 400));
    await created.play();
    await tester.pump();
    expect(controlsVisible(tester), isTrue);

    await tester.tapAt(const Offset(400, 120));
    // Tidak boleh langsung dieksekusi sebelum jendela diklik dua kali.
    await tester.pump(const Duration(milliseconds: 100));
    expect(controlsVisible(tester), isTrue);
    await tester.pump(const Duration(milliseconds: 320));
    await tester.pumpAndSettle();
    expect(controlsVisible(tester), isFalse);
  });

  testWidgets('Lanskap klik dua kali hanya berganti sekali, tidak dipecah dua klik tunggal', (WidgetTester tester) async {
    await pumpPlayer(tester, const Size(800, 400));
    expect(controlsVisible(tester), isTrue);

    // Dua klik cepat (interval < 320ms): harus dianggap double klik, bilah kontrol tetap.
    await tester.tapAt(const Offset(400, 120));
    await tester.pump(const Duration(milliseconds: 120));
    await tester.tapAt(const Offset(400, 120));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(controlsVisible(tester), isTrue);
  });

  testWidgets('Potret klik ganda tidak dipecah dua klik tunggal (tanpa pengecualian)', (WidgetTester tester) async {
    await pumpPlayer(tester, const Size(400, 800));

    await tester.tapAt(const Offset(200, 260));
    await tester.pump(const Duration(milliseconds: 120));
    await tester.tapAt(const Offset(200, 260));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('Tingkat default potret klik hanya tampil/sembunyi control bar (tingkat non-pause)', (WidgetTester tester) async {
    await pumpPlayer(tester, const Size(400, 800));
    await created.play();
    await tester.pump();
    expect(controlsVisible(tester), isTrue);
    // Untuk mode non-permanen: bilah operasi kanan tetap di tengah (posisi full-height dengan top/bottom 0).
    final Positioned centeredRail = tester.widget<Positioned>(
      find
          .ancestor(
            of: find.byTooltip('Setelan Pemutaran'),
            matching: find.byType(Positioned),
          )
          .first,
    );
    expect(centeredRail.top, 0);
    expect(centeredRail.bottom, 0);

    await tester.tapAt(const Offset(200, 260));
    await tester.pump(const Duration(milliseconds: 100));
    // Masih di dalam window double klik, klik sekali belum berlaku.
    expect(controlsVisible(tester), isTrue);
    await tester.pump(const Duration(milliseconds: 320));
    await tester.pumpAndSettle();
    // Mode tidak jeda: klik sekali untuk menyembunyikan bilah kontrol, bukan 'munculkan+jeda' lalu tetap terlihat.
    expect(controlsVisible(tester), isFalse);

    await tester.tapAt(const Offset(200, 260));
    await tester.pump(const Duration(milliseconds: 420));
    await tester.pumpAndSettle();
    expect(controlsVisible(tester), isTrue);
  });

  testWidgets('Tingkat pause potret: setelah klik control bar tetap terlihat', (WidgetTester tester) async {
    portraitControlsModeNotifier.value =
        PortraitControlsMode.pauseWithControls;
    await pumpPlayer(tester, const Size(400, 800));
    await created.play();
    await tester.pump();
    expect(controlsVisible(tester), isTrue);

    await tester.tapAt(const Offset(200, 260));
    await tester.pump(const Duration(milliseconds: 420));
    await tester.pumpAndSettle();
    // Klik satu kali panel lama = tampilkan + ganti pemutaran: bilah kontrol tidak disembunyikan (dibedakan dari panel tidak jeda).
    expect(controlsVisible(tester), isTrue);
  });

  testWidgets('Tingkat selalu-tampil potret: klik mengganti putar/pause dan tetap terlihat melewati waktu auto-hide', (
    WidgetTester tester,
  ) async {
    portraitControlsModeNotifier.value =
        PortraitControlsMode.alwaysVisible;
    await pumpPlayer(tester, const Size(400, 800));
    await created.play();
    await tester.pump();

    // Item selalu ditampilkan: bilah operasi di sebelah kanan di-anker di pojok kanan bawah (tidak menutupi pusat gambar), ikon diperkecil.
    final Positioned bottomRail = tester.widget<Positioned>(
      find
          .ancestor(
            of: find.byTooltip('Setelan Pemutaran'),
            matching: find.byType(Positioned),
          )
          .first,
    );
    expect(bottomRail.top, isNull);
    expect(bottomRail.bottom, 120);
    expect(
      tester.widget<Icon>(find.byIcon(Icons.tune_rounded)).size,
      23,
    );

    // Item selalu ditampilkan: klik sekali langsung mengubah status pemutaran, tidak perlu klik dua kali.
    await tester.tapAt(const Offset(200, 260));
    await tester.pump(const Duration(milliseconds: 420));
    await tester.pumpAndSettle();
    expect(created.state.playing, isFalse);
    expect(controlsVisible(tester), isTrue);

    // Setelah dipulihkan, delay auto-hide >2 detik masih muncul terus.
    await tester.tapAt(const Offset(200, 260));
    await tester.pump(const Duration(milliseconds: 420));
    await tester.pumpAndSettle();
    expect(created.state.playing, isTrue);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(controlsVisible(tester), isTrue);
  });

  testWidgets('Potret bisa mengunci control layer dan membuka kunci memulihkan', (WidgetTester tester) async {
    await pumpPlayer(tester, const Size(400, 800));
    await created.play();
    await tester.pump();
    expect(lockEntry(), findsOneWidget);

    await tester.tap(lockEntry());
    await tester.pumpAndSettle();
    expect(controlsVisible(tester), isFalse);
    expect(find.byTooltip('Buka Kunci'), findsOneWidget);

    await tester.tap(find.byTooltip('Buka Kunci'));
    await tester.pumpAndSettle();
    expect(controlsVisible(tester), isTrue);
    expect(find.byTooltip('Buka Kunci'), findsNothing);
  });
}
