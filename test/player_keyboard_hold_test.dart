import 'package:apexduanju/app_state/playback_prefs.dart';
import 'package:apexduanju/data/mock_data.dart';
import 'package:apexduanju/data/repository/mock_repositories.dart';
import 'package:apexduanju/models/drama.dart';
import 'package:apexduanju/player/player_environment.dart';
import 'package:apexduanju/providers/data_providers.dart';
import 'package:apexduanju/screens/player_screen.dart';
import 'package:apexduanju/theme/app_theme.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_platform_player.dart';

/// Regresi ambiguitas tombol → desktop: ketuk = maju 5 detik, tekan lama = kecepatan sementara (lepas memulihkan).
///
/// Di widget test defaultTargetPlatform default-nya Android, → logika tombol hanya di desktop
/// pendaftaran, jadi tiap test case eksplisit menimpanya menjadi Windows.
void main() {
  final Drama drama = mockFeatured.first;
  late List<FakePlatformPlayer> created;

  setUp(() {
    created = <FakePlatformPlayer>[];
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  FakePlatformPlayer? currentPlayer() =>
      created.isEmpty ? null : created.last;

  /// Eksekutor kasus uji di lingkungan desktop: widget tes default Android, di sini ditutupi dengan Windows
  /// Dan pastikan di-reset sebelum akujian selesai (foundation invariant check sebelum tearDown).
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
          playbackRepositoryProvider.overrideWithValue(MockPlaybackRepository()),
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

  testWidgets('Ketuk → maju 5 detik, tidak masuk kecepatan sementara', (WidgetTester tester) async {
    await runDesktop(tester, () async {
      await pumpDesktopPlayer(tester);
      final FakePlatformPlayer player = currentPlayer()!;

      await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump(const Duration(milliseconds: 100));

      expect(player.calls, contains('seek:0:00:05.000000'));
      expect(player.calls.where((String c) => c.startsWith('rate:')),
          everyElement('rate:1.0'));
      // Hapus timer penundaan prefetch episode berikutnya untuk menghindari 'Timer still pending'.
      await tester.pump(const Duration(seconds: 3));
    });
  });

  testWidgets('Tekan lama → masuk 2x sementara, lepas pulih kecepatan semula', (WidgetTester tester) async {
    await runDesktop(tester, () async {
      await pumpDesktopPlayer(tester);
      final FakePlatformPlayer player = currentPlayer()!;

      await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
      // Jika belum mencapai ambang 450ms: tidak boleh masuk ke mode kecepatan putar lebih cepat atau maju cepat.
      await tester.pump(const Duration(milliseconds: 200));
      expect(player.calls.where((String c) => c.startsWith('rate:')),
          everyElement('rate:1.0'));
      expect(player.calls.where((String c) => c.startsWith('seek:')), isEmpty);

      // Melebihi ambang: 2x sementara aktif, notifikasi muncul di atas.
      await tester.pump(const Duration(milliseconds: 400));
      expect(player.calls, contains('rate:2.0'));
      expect(find.text('Berputar 2x'), findsOneWidget);

      // Lepas jari: kembalikan kecepatan putar asli pengguna (default 1.0), pesan menghilang.
      await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump(const Duration(milliseconds: 100));
      final List<String> rates =
          player.calls.where((String c) => c.startsWith('rate:')).toList();
      expect(rates, contains('rate:2.0'));
      expect(rates.last, 'rate:1.0');
      expect(find.text('Berputar 2x'), findsNothing);
      // Tekan lama tidak menghasilkan pemutaran cepat.
      expect(player.calls.where((String c) => c.startsWith('seek:')), isEmpty);
    });
  });

  testWidgets('Saat 3x tekan lama naik ke tingkat berikutnya 4x, lepas kembali 3x',
      (WidgetTester tester) async {
    playbackRateNotifier.value = 3.0;
    addTearDown(() => playbackRateNotifier.value = kDefaultPlaybackRate);
    await runDesktop(tester, () async {
      await pumpDesktopPlayer(tester);
      final FakePlatformPlayer player = currentPlayer()!;

      await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump(const Duration(milliseconds: 500));
      expect(player.calls, contains('rate:4.0'));
      expect(find.text('Berputar 4x'), findsOneWidget);

      await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump(const Duration(milliseconds: 100));
      final List<String> rates =
          player.calls.where((String c) => c.startsWith('rate:')).toList();
      expect(rates.last, 'rate:3.0');
      expect(player.calls.where((String c) => c.startsWith('seek:')), isEmpty);
      // Hapus timer penundaan prefetch episode berikutnya untuk menghindari 'Timer still pending'.
      await tester.pump(const Duration(seconds: 3));
    });
  });

  testWidgets('Sudah di puncak 6x tekan lama tetap kecepatan semula, lepas tidak menambah ketukan maju cepat',
      (WidgetTester tester) async {
    playbackRateNotifier.value = 6.0;
    addTearDown(() => playbackRateNotifier.value = kDefaultPlaybackRate);
    await runDesktop(tester, () async {
      await pumpDesktopPlayer(tester);
      final FakePlatformPlayer player = currentPlayer()!;

      await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump(const Duration(milliseconds: 500));
      // Setelah mencapai tingkat tertinggi: tetap pada 6x secara keseluruhan, tidak akan turun ke 3x lama.
      expect(player.calls, contains('rate:6.0'));
      expect(player.calls, isNot(contains('rate:3.0')));

      await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump(const Duration(milliseconds: 100));
      final List<String> rates =
          player.calls.where((String c) => c.startsWith('rate:')).toList();
      expect(rates.last, 'rate:6.0');
      // Lepas tekan lama tidak boleh dianggap sebagai ketukan untuk pemutaran cepat.
      expect(player.calls.where((String c) => c.startsWith('seek:')), isEmpty);
      // Hapus timer penundaan prefetch episode berikutnya untuk menghindari 'Timer still pending'.
      await tester.pump(const Duration(seconds: 3));
    });
  });

  testWidgets('Selama menekan, waktu indikator menyegarkan mengikuti progres nyata', (WidgetTester tester) async {
    await runDesktop(tester, () async {
      await pumpDesktopPlayer(tester);
      final FakePlatformPlayer player = currentPlayer()!;

      await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('Berputar 2x'), findsOneWidget);
      // Titik awal tekan lama position=0, indikator harus menampilkan 00:00 / 02:00
      // (Episode pemutar palsu fixed 2 menit; 00:00 di kontrol bar adalah teks lain).
      expect(find.text('00:00 / 02:00'), findsOneWidget);

      // Posisi pemutaran maju: indikator harus mengikuti, bukan berhenti di titik awal tekan lama (issue #88).
      player.tickPosition(const Duration(seconds: 7));
      await tester.pump();
      expect(find.text('00:07 / 02:00'), findsOneWidget);
      expect(find.text('00:00 / 02:00'), findsNothing);

      await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump(const Duration(milliseconds: 100));
      // Hapus timer penundaan prefetch episode berikutnya untuk menghindari 'Timer still pending'.
      await tester.pump(const Duration(seconds: 3));
    });
  });

  testWidgets('Bar volume difokus tekan lama → tetap masuk kecepatan sementara, tidak menaikkan volume', (WidgetTester tester) async {
    await runDesktop(tester, () async {
      await pumpDesktopPlayer(tester);
      final FakePlatformPlayer player = currentPlayer()!;

      // Desktop: kontrol bar muncul dengan mouse, volume bar hanya dibuat dengan kontrol bar.
      final TestGesture mouse = await tester.createGesture(
        kind: PointerDeviceKind.mouse,
      );
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(const Offset(640, 360));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      // Nilai awal volume 1.0, progress bar 0.0, untuk membedakan dua Slider.
      final Finder volumeSlider = find.byWidgetPredicate(
        (Widget w) => w is Slider && w.value == 1.0,
      );
      expect(volumeSlider, findsOneWidget);
      final Slider slider = tester.widget<Slider>(volumeSlider);
      slider.focusNode!.requestFocus();
      await tester.pump();

      final int volumeCallsBefore = player.calls
          .where((String c) => c.startsWith('volume:'))
          .length;

      // Tekan lama →: slider volume dalam rantai fokus harus dilepaskan ke penekanan lama halaman.
      await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump(const Duration(milliseconds: 500));
      expect(player.calls, contains('rate:2.0'));
      expect(find.text('Berputar 2x'), findsOneWidget);
      // Tidak lagi menulis volume baru (tarik ke maksimal hanya berurutan volume: panggilan).
      expect(
        player.calls.where((String c) => c.startsWith('volume:')).length,
        volumeCallsBefore,
      );

      // Lepas jari untuk kembali, volume tetap tidak berubah.
      await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump(const Duration(milliseconds: 100));
      expect(player.calls.where((String c) => c.startsWith('volume:')).length,
          volumeCallsBefore);
      // Hapus timer penundaan prefetch episode berikutnya untuk menghindari 'Timer still pending'.
      await tester.pump(const Duration(seconds: 3));
    });
  });
}
