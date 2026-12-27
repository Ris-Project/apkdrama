import 'package:apexduanju/data/mock_data.dart';
import 'package:apexduanju/data/repository/mock_repositories.dart';
import 'package:apexduanju/player/player_environment.dart';
import 'package:apexduanju/player/sleep_timer.dart';
import 'package:apexduanju/providers/data_providers.dart';
import 'package:apexduanju/screens/player_screen.dart';
import 'package:apexduanju/theme/app_colors.dart';
import 'package:apexduanju/theme/app_theme.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_clock.dart';

/// Timer halaman putar: pintu masuk bar atas, panel pilihan, keluar saat waktunya, dan nilai balik `openPlayer`.
///
/// Di sini tidak inject pemutar (native library media_kit tidak tersedia dalam test, halaman putar degradasi jadi UI murni),
/// Hanya memverifikasi pintu masuk, panel dan "pop halaman putar saat waktunya habis"; rantai penghentian nyata lihat
/// `player_sleep_timer_playback_test.dart`。
void main() {
  late FakeClock clock;

  setUp(() {
    clock = FakeClock();
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  /// Letakkan halaman pemutaran di atas halaman host melalui entri asli, kembalikan hasil dari `openPlayer`:
  /// Penutupan otomatis mengembalikan nilai true, sedangkan kembali manual mengembalikan false.
  Future<Future<bool>> pumpPlayer(
    WidgetTester tester, {
    required Size size,
    double textScale = 1,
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
          home: const _HostPage(),
          builder: textScale == 1
              ? null
              : (BuildContext context, Widget? child) {
                  return MediaQuery(
                    data: MediaQuery.of(context)
                        .copyWith(textScaler: TextScaler.linear(textScale)),
                    child: child!,
                  );
                },
        ),
      ),
    );
    final BuildContext context = tester.element(find.text(_HostPage.label));
    final Future<bool> closedBySleepTimer = openPlayer(
      context,
      mockHero,
      environment: PlayerEnvironment(now: clock.now),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
    return closedBySleepTimer;
  }

  /// Pilih satu saat membuka panel. Hanya maju 600ms: keluar panel, masuk notifikasi, dan kurang dari satu tick,
  /// Masih masuk menit penuh pada titik masuk.
  Future<void> pick(WidgetTester tester, String option) async {
    await tester.tap(find.byTooltip('Timer Mati Otomatis'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(option));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
  }

  /// Setelah jam dinding mencapai waktu tujuan, dan memicu tick sekali.
  Future<void> reachDeadline(WidgetTester tester, Duration remaining) async {
    clock.advance(remaining);
    await tester.pump(SleepTimer.tickInterval);
  }

  Color? cellColor(WidgetTester tester, String label) {
    return tester
        .widget<Material>(
          find
              .ancestor(of: find.text(label), matching: find.byType(Material))
              .first,
        )
        .color;
  }

  testWidgets('sleep timer entry opens the options sheet with "off" selected', (
    WidgetTester tester,
  ) async {
    await pumpPlayer(tester, size: const Size(390, 844));
    expect(find.byTooltip('Timer Mati Otomatis'), findsOneWidget);
    // Perangkat baca layar membutuhkan nama di akses: saat nonaktif, ini hanyalah sebuah ikon.
    final SemanticsHandle semantics = tester.ensureSemantics();
    expect(find.bySemanticsLabel('Timer Mati Otomatis'), findsOneWidget);
    semantics.dispose();

    await tester.tap(find.byTooltip('Timer Mati Otomatis'));
    await tester.pumpAndSettle();

    for (final String label in const <String>[
      'Mati',
      '15 mnt',
      '30 mnt',
      '60 mnt',
      '90 mnt',
      'Setelah Episode Ini',
    ]) {
      expect(find.text(label), findsOneWidget, reason: 'Panel seharusnya memuat "$label"');
    }
    expect(cellColor(tester, 'Mati'), AppTokens.immersiveAccent);
    expect(cellColor(tester, '30 mnt'), isNot(AppTokens.immersiveAccent));
    expect(tester.takeException(), isNull);
  });

  testWidgets('picking a duration shows the countdown on the entry', (
    WidgetTester tester,
  ) async {
    await pumpPlayer(tester, size: const Size(390, 844));
    await pick(tester, '30 mnt');

    expect(find.text('30 mnt'), findsNothing, reason: 'Panel seharusnya sudah tertutup');
    expect(find.text('30:00'), findsOneWidget);

    await reachDeadline(tester, const Duration(seconds: 90));
    expect(find.text('28:30'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('countdown expiry pops the player and tells the page below', (
    WidgetTester tester,
  ) async {
    final Future<bool> closedBySleepTimer = await pumpPlayer(
      tester,
      size: const Size(390, 844),
    );
    await pick(tester, '15 mnt');
    final String? confirmation = snackBarText(tester);

    await reachDeadline(tester, const Duration(minutes: 15));
    await tester.pumpAndSettle();

    expect(find.byType(PlayerScreen), findsNothing);
    expect(find.text(_HostPage.label), findsOneWidget);
    // Pemanggil (misalnya, feed informasi 'nonton drama') mengetahui ini penutupan otomatis, bukan pengguna yang kembali sendiri.
    expect(await closedBySleepTimer, isTrue);
    // Setelah pilih ada konfirmasi pertama; setelah kembali ke halaman utama diganti yang lain.
    expect(confirmation, isNotNull);
    expect(snackBarText(tester), isNotNull);
    expect(snackBarText(tester), isNot(confirmation));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'countdown expiry also closes a sheet left open above the player',
    (WidgetTester tester) async {
      await pumpPlayer(tester, size: const Size(390, 844));
      await pick(tester, '15 mnt');
      await tester.tap(find.byTooltip('Timer Mati Otomatis'));
      await tester.pumpAndSettle();
      expect(find.text('90 mnt'), findsOneWidget);

      await reachDeadline(tester, const Duration(minutes: 15));
      await tester.pumpAndSettle();

      // Jika hanya pop sekali, panel akan ditutup, pemutar akan terus memutar sepanjang malam.
      expect(find.text('90 mnt'), findsNothing);
      expect(find.byType(PlayerScreen), findsNothing);
      expect(find.text(_HostPage.label), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'countdown expiry during the Back exit animation keeps the page below',
    (WidgetTester tester) async {
      final Future<bool> closedBySleepTimer = await pumpPlayer(
        tester,
        size: const Size(390, 844),
      );
      await pick(tester, '15 mnt');

      // 10 detik selesai, tekan tombol kembali: Rute mulai animasi keluar, halaman pemutaran masih mounted.
      clock.advance(const Duration(minutes: 14, seconds: 50));
      await tester.tap(find.byTooltip('Kembali'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.byType(PlayerScreen), findsOneWidget, reason: 'Halaman putar masih dalam animasi keluar');

      // Animasi keluar belum selesai saat waktunya: rute sudah dalam proses keluar, tidak bisa pop lagi.
      await reachDeadline(tester, const Duration(seconds: 10));
      await tester.pumpAndSettle();

      // Pop sekali lagi akan menghapus halaman di bawah halaman pemutaran, aplikasi berhenti di halaman kosong.
      expect(find.text(_HostPage.label), findsOneWidget);
      expect(find.byType(PlayerScreen), findsNothing);
      expect(await closedBySleepTimer, isFalse, reason: 'Pengguna sendiri yang keluar lewat tombol kembali');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('leaving by Back reports false to the caller', (
    WidgetTester tester,
  ) async {
    final Future<bool> closedBySleepTimer = await pumpPlayer(
      tester,
      size: const Size(390, 844),
    );
    await pick(tester, '30 mnt');

    await tester.tap(find.byTooltip('Kembali'));
    await tester.pumpAndSettle();

    expect(find.byType(PlayerScreen), findsNothing);
    expect(await closedBySleepTimer, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('episode-end mode shows on the entry and never fires on time', (
    WidgetTester tester,
  ) async {
    await pumpPlayer(tester, size: const Size(320, 640));
    await pick(tester, 'Setelah Episode Ini');

    expect(find.text('Setelah Episode Ini'), findsOneWidget);
    expect(tester.takeException(), isNull, reason: 'Potret tersempit tidak boleh overflow');

    await reachDeadline(tester, const Duration(hours: 2));
    await tester.pumpAndSettle();
    expect(find.byType(PlayerScreen), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'reopening the sheet highlights the running choice and can cancel it',
    (WidgetTester tester) async {
      await pumpPlayer(tester, size: const Size(390, 844));
      await pick(tester, '30 mnt');

      await tester.tap(find.byTooltip('Timer Mati Otomatis'));
      await tester.pumpAndSettle();
      expect(cellColor(tester, '30 mnt'), AppTokens.immersiveAccent);
      expect(cellColor(tester, 'Mati'), isNot(AppTokens.immersiveAccent));

      await tester.tap(find.text('Mati'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.text('30:00'), findsNothing);

      await reachDeadline(tester, const Duration(hours: 1));
      await tester.pumpAndSettle();
      expect(find.byType(PlayerScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('desktop layout offers the sleep timer from the top bar too', (
    WidgetTester tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    try {
      await pumpPlayer(tester, size: const Size(1280, 720));
      expect(find.byTooltip('Timer Mati Otomatis'), findsOneWidget);

      await pick(tester, '30 mnt');
      expect(find.text('30:00'), findsOneWidget);
      expect(tester.takeException(), isNull);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets(
    'armed entry and sheet survive the largest text scale on the narrowest phone',
    (WidgetTester tester) async {
      await pumpPlayer(tester, size: const Size(320, 640), textScale: 2);
      await pick(tester, 'Setelah Episode Ini');
      expect(find.text('Setelah Episode Ini'), findsOneWidget);
      expect(tester.takeException(), isNull, reason: 'Kapsul pintu masuk tidak boleh membuat bar atas overflow');

      await tester.tap(find.byTooltip('Timer Mati Otomatis'));
      await tester.pumpAndSettle();
      expect(find.text('90 mnt'), findsOneWidget);
      expect(tester.takeException(), isNull, reason: 'Baris judul dan kotak opsi panel tidak boleh overflow');
    },
  );
}

String? snackBarText(WidgetTester tester) {
  final Finder text = find.descendant(
    of: find.byType(SnackBar),
    matching: find.byType(Text),
  );
  if (text.evaluate().isEmpty) {
    return null;
  }
  return tester.widget<Text>(text.first).data;
}

class _HostPage extends StatelessWidget {
  const _HostPage();

  static const String label = '宿主页';

  @override
  Widget build(BuildContext context) {
    return const Scaffold(body: Center(child: Text(label)));
  }
}
