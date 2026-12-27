import 'package:apexduanju/data/local/watch_store.dart';
import 'package:apexduanju/data/mock_data.dart';
import 'package:apexduanju/data/repository/mock_repositories.dart';
import 'package:apexduanju/player/player_environment.dart';
import 'package:apexduanju/player/sleep_timer.dart';
import 'package:apexduanju/providers/data_providers.dart';
import 'package:apexduanju/providers/watch_providers.dart';
import 'package:apexduanju/screens/player_screen.dart';
import 'package:apexduanju/screens/watch_feed_screen.dart';
import 'package:apexduanju/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_clock.dart';
import 'support/fake_platform_player.dart';

/// Menggerakkan halaman putar nyata dan feed "Nonton Drama" dengan native player palsu, memverifikasi timer dalam kondisi nyata
/// Perilaku di rantai pemutaran: saat waktunya berakhir hentikan pemutaran dulu baru keluar halaman, progres tidak di-nol-kan, "putar sampai episode ini habis" tidak maraton,
/// Serta feed tidak memulihkan pemutaran setelah timer berakhir saat masuk dari feed.
void main() {
  late FakeClock clock;
  late List<FakePlatformPlayer> created;
  late ProviderContainer container;

  setUp(() {
    clock = FakeClock();
    created = <FakePlatformPlayer>[];
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  /// Setiap kali dibutuhkan pemutar, buat palsu, catat berdasarkan urutan pembuatan.
  PlayerEnvironment environment() {
    return PlayerEnvironment(
      now: clock.now,
      platformPlayerFactory: () {
        final FakePlatformPlayer player = FakePlatformPlayer();
        created.add(player);
        return player;
      },
    );
  }

  Future<void> pumpApp(
    WidgetTester tester, {
    required Size size,
    required Widget home,
  }) async {
    container = ProviderContainer(
      overrides: [
        catalogRepositoryProvider.overrideWithValue(MockCatalogRepository()),
        playbackRepositoryProvider.overrideWithValue(MockPlaybackRepository()),
        rankRepositoryProvider.overrideWithValue(MockRankRepository()),
      ],
    );
    addTearDown(container.dispose);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(theme: AppTheme.light, home: home),
      ),
    );
  }

  /// mock repository dengan delay sengaja, sebelum membuka stream harus menunggu satu frame lalu 350ms: maju waktu yang cukup.
  Future<void> settle(WidgetTester tester, [int rounds = 10]) async {
    for (int i = 0; i < rounds; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    await tester.pumpAndSettle();
  }

  /// Buka halaman pemutaran melalui entri asli dan tunggu hingga episode pertama mulai streaming, kembalikan hasil dari `openPlayer`.
  ///
  /// Tetap 1280x720: jika sisi terpendek ≥ 600, gunakan tata letak desktop, langsung beralih episode setelah selesai, tanpa mode potret.
  /// Animasi geser atas dan pre-fetch episode berdekatan, jalur terpendek. Kontrol tetap tampil setelah jeda, hanya bisa diklik dari masukannya.
  Future<Future<bool>> openFullPlayer(WidgetTester tester) async {
    await pumpApp(tester, size: const Size(1280, 720), home: const _HostPage());
    final BuildContext context = tester.element(find.text(_HostPage.label));
    final Future<bool> result = openPlayer(
      context,
      mockHero,
      environment: environment(),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await settle(tester);
    expect(created, hasLength(1), reason: 'Episode pertama seharusnya sudah mulai stream');
    await created.single.pause();
    await tester.pump();
    return result;
  }

  Future<void> pick(WidgetTester tester, String option) async {
    await tester.tap(find.byTooltip('Timer Mati Otomatis'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(option));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
  }

  /// 'Progress / Durasi' drama ini di riwayat tonton.
  String recordedProgress() {
    final List<WatchSnapshot> history =
        container.read(historyProvider).value ?? const <WatchSnapshot>[];
    return history
        .where((WatchSnapshot entry) => entry.seriesId == mockHero.id)
        .map(
          (WatchSnapshot entry) =>
              '${entry.progressSeconds}/${entry.durationSeconds}',
        )
        .join(',');
  }

  /// Di layout mode potret ponsel, kontrol otomatis tersembunyi setelah 2 detik putar: sentuh layar untuk memunculkannya.
  Future<void> revealControls(WidgetTester tester) async {
    await tester.tapAt(tester.getCenter(find.byType(PlayerScreen)));
    await tester.pump(const Duration(milliseconds: 100));
  }

  group('player', () {
    testWidgets(
      'episode-end mode closes the player at EOF instead of advancing',
      (WidgetTester tester) async {
        final Future<bool> result = await openFullPlayer(tester);
        final FakePlatformPlayer player = created.single;
        await pick(tester, 'Setelah Episode Ini');
        player.calls.clear();

        player.emitEpisodeEnd();
        await tester.pump();

        // Hentikan pemutaran tepat pada waktunya (dalam event loop yang sama), saat navigasi baru mulai keluar.
        expect(player.calls, contains('stop'));
        expect(player.disposed, isFalse);
        expect(find.byType(PlayerScreen), findsOneWidget);
        // Timer akan dihapus tepat waktu: entri bilah atas tidak lagi menampilkan 'setelah episode ini selesai' saat keluar.
        expect(find.text('Setelah Episode Ini'), findsNothing);

        await tester.pumpAndSettle();
        expect(
          player.calls.where((String call) => call.startsWith('open:')),
          isEmpty,
          reason: 'Tidak boleh maraton ke episode berikutnya',
        );
        expect(player.disposed, isTrue);
        expect(find.byType(PlayerScreen), findsNothing);
        expect(find.text(_HostPage.label), findsOneWidget);
        expect(await result, isTrue);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'without the timer, EOF still auto-advances to the next episode',
      (WidgetTester tester) async {
        await openFullPlayer(tester);
        final FakePlatformPlayer player = created.single;
        player.calls.clear();

        player.emitEpisodeEnd();
        await settle(tester);

        expect(
          player.calls.where((String call) => call.startsWith('open:')),
          hasLength(1),
          reason: 'Seharusnya membuka episode berikutnya',
        );
        expect(player.disposed, isFalse);
        expect(find.textContaining('Episode 2'), findsWidgets);
        expect(find.byType(PlayerScreen), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'countdown expiry stops playback at once and keeps the last progress',
      (WidgetTester tester) async {
        final Future<bool> result = await openFullPlayer(tester);
        final FakePlatformPlayer player = created.single;
        await pick(tester, '15 mnt');
        player.tickPosition(const Duration(seconds: 77));
        await tester.pump();
        player.calls.clear();

        clock.advance(const Duration(minutes: 15));
        await tester.pump(SleepTimer.tickInterval);

        // Hentikan pemutaran tepat pada waktunya, bukan menunggu dispose setelah navigasi keluar: aplikasi di background
        // Animasi keluar tidak dijalankan, dispose mungkin harus menunggu user kembali ke foreground.
        expect(player.calls, contains('stop'));
        expect(player.disposed, isFalse);
        expect(find.byType(PlayerScreen), findsOneWidget);
        // Posisi adalah sebelum stop; stop() berikutnya akan mengatur ulang status pemutar ke nol.
        await tester.pump();
        expect(recordedProgress(), '77/120');

        await tester.pumpAndSettle();
        expect(player.disposed, isTrue);
        expect(recordedProgress(), '77/120');
        expect(find.text(_HostPage.label), findsOneWidget);
        expect(await result, isTrue);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'countdown expiry during an auto-advance boot does not open the next episode',
      (WidgetTester tester) async {
        final Future<bool> result = await openFullPlayer(tester);
        final FakePlatformPlayer player = created.single;
        await tester.tap(find.byTooltip('Timer Mati Otomatis'));
        await tester.pumpAndSettle();

        // Timer dimulai dari saat dipilih, kemudian tick setiap 1000ms (fase sudah diketahui),
        // Agar 'tepat waktu' bisa dijadwalkan tepat di jendela keluar sebelum streaming episode berikutnya.
        await tester.tap(find.text('15 mnt'));
        await tester.pump();
        clock.advance(
          const Duration(minutes: 14, seconds: 59, milliseconds: 500),
        );

        // Episode ini selesai setengah detik selesai pemutaran, auto-play episode berikutnya dimulai: per episode 300ms +
        // Parsing 400ms + tunggu 1 frame + 350ms baru benar-benar mulai stream.
        await tester.pump(const Duration(milliseconds: 3040));
        player.calls.clear();
        player.emitEpisodeEnd();
        await tester.pump(const Duration(milliseconds: 750));
        clock.advance(const Duration(seconds: 1));

        // Tick timer jatuh sekitar 140ms sebelum streaming episode berikutnya: halaman pemutaran sedang keluar (masih mounted).
        await tester.pump(const Duration(milliseconds: 500));
        await settle(tester);

        expect(
          player.calls.where((String call) => call.startsWith('open:')),
          isEmpty,
          reason: 'Setelah waktunya habis tidak bo lagi memulai stream episode berikutnya',
        );
        expect(player.disposed, isTrue);
        expect(await result, isTrue);
        expect(find.text(_HostPage.label), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'episode-end EOF during the Back exit animation keeps the page below',
      (WidgetTester tester) async {
        final Future<bool> result = await openFullPlayer(tester);
        final FakePlatformPlayer player = created.single;
        await pick(tester, 'Setelah Episode Ini');

        await tester.tap(find.byTooltip('Kembali'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        expect(find.byType(PlayerScreen), findsOneWidget);

        player.emitEpisodeEnd();
        await tester.pumpAndSettle();

        expect(find.text(_HostPage.label), findsOneWidget);
        expect(player.disposed, isTrue);
        expect(await result, isFalse, reason: 'Pengguna sendiri yang keluar lewat tombol kembali');
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('watch feed', () {
    Future<void> pumpFeed(WidgetTester tester) async {
      await pumpApp(
        tester,
        size: const Size(390, 844),
        home: WatchFeedScreen(environment: environment()),
      );
      await settle(tester, 14);
    }

    Future<void> openFullFromFeed(WidgetTester tester) async {
      await tester.tap(find.text('Lihat Semua Episode'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await settle(tester, 12);
      expect(find.byType(PlayerScreen), findsOneWidget);
    }

    /// Feed informasi 350ms tiba, parsing butuh tambahan 700ms: pada saat ini pemutar pratinjau belum dibuat.
    Future<void> pumpFeedWhileLoading(WidgetTester tester) async {
      await pumpApp(
        tester,
        size: const Size(390, 844),
        home: WatchFeedScreen(environment: environment()),
      );
      for (int i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(created, isEmpty, reason: 'Preview masih me-resolve, belum ada pemutar');
    }

    /// Pemutar yang benar-benar sedang memainkan suara saat ini.
    List<FakePlatformPlayer> audible() => created
        .where((FakePlatformPlayer p) => p.state.playing && !p.disposed)
        .toList(growable: false);

    testWidgets('Masuk halaman putar saat preview masih me-resolve, juga tidak boleh bersuara bersamaan', (
      WidgetTester tester,
    ) async {
      await pumpFeedWhileLoading(tester);
      await tester.tap(find.text('Lihat Semua Episode'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await settle(tester, 12);

      expect(find.byType(PlayerScreen), findsOneWidget);
      expect(
        created,
        hasLength(greaterThan(1)),
        reason: 'Pemutar preview baru dibangun selama halaman putar terbuka',
      );
      expect(audible(), hasLength(1), reason: 'Preview tidak boleh bertumpuk suaranya dengan halaman putar');
      expect(tester.takeException(), isNull);
    });

    testWidgets('Preview yang baru selesai mulai stream saat halaman putar terbuka, setelah kembali tetap bersuara', (
      WidgetTester tester,
    ) async {
      await pumpFeedWhileLoading(tester);
      await tester.tap(find.text('Lihat Semua Episode'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await settle(tester, 12);

      await tester.tap(find.byTooltip('Kembali'));
      await tester.pumpAndSettle();
      await settle(tester, 6);

      expect(find.byType(PlayerScreen), findsNothing);
      final List<FakePlatformPlayer> playing = audible();
      expect(playing, hasLength(1), reason: 'Kembali ke feed harus tetap bersuara');
      expect(playing.single.calls, contains('play'));
      expect(tester.takeException(), isNull);
    });

    testWidgets('a sleep-timer close leaves the feed paused', (
      WidgetTester tester,
    ) async {
      await pumpFeed(tester);
      final FakePlatformPlayer feed = created.first;
      expect(feed.calls, contains('play'), reason: 'Feed sedang autoplay');

      await openFullFromFeed(tester);
      await revealControls(tester);
      await pick(tester, '15 mnt');
      feed.calls.clear();

      clock.advance(const Duration(minutes: 15));
      await tester.pump(SleepTimer.tickInterval);
      await tester.pumpAndSettle();

      expect(find.byType(PlayerScreen), findsNothing);
      expect(
        feed.calls,
        isNot(contains('play')),
        reason: 'Timer sudah mematikan layar penuh pemutar, feed tidak boleh bersuara lagi',
      );
      expect(
        audible(),
        isEmpty,
        reason: 'Kembali ke feed pun tidak boleh memulai jalur pemutar lain lalu bersuara',
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('leaving by Back resumes the feed as before', (
      WidgetTester tester,
    ) async {
      await pumpFeed(tester);
      final FakePlatformPlayer feed = created.first;

      await openFullFromFeed(tester);
      feed.calls.clear();
      await revealControls(tester);
      await tester.tap(find.byTooltip('Kembali'));
      await tester.pumpAndSettle();

      expect(find.byType(PlayerScreen), findsNothing);
      expect(feed.calls, contains('play'));
      expect(tester.takeException(), isNull);
    });
  });
}

class _HostPage extends StatelessWidget {
  const _HostPage();

  static const String label = '宿主页';

  @override
  Widget build(BuildContext context) {
    return const Scaffold(body: Center(child: Text(label)));
  }
}
