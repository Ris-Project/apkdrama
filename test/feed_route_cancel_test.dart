import 'package:apexduanju/app_state/route_observer.dart';
import 'package:apexduanju/data/repository/mock_repositories.dart';
import 'package:apexduanju/player/player_environment.dart';
import 'package:apexduanju/player/sleep_timer.dart';
import 'package:apexduanju/providers/data_providers.dart';
import 'package:apexduanju/screens/player_screen.dart';
import 'package:apexduanju/screens/watch_feed_screen.dart';
import 'package:apexduanju/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_clock.dart';
import 'support/fake_platform_player.dart';

/// Test "Nonton Drama" isomorf dengan produksi: MaterialApp wajib memasang [routeObserver].
///
/// Feed mengandalkan didPushNext / didPopNext milik RouteAware untuk batal dan pulih; sleep lama
/// Host test tidak memasang observer, cabang route ini sama sekali tidak pernah dijalankan, akhirnya terlewat
/// Dua masalah: "_loading tidak di-reset saat dilepas" dan "masih memulai di latar belakang setelah balikan stream tiba".
void main() {
  late FakeClock clock;
  late List<FakePlatformPlayer> created;
  late GlobalKey<_FeedHostState> hostKey;

  setUp(() {
    clock = FakeClock();
    created = <FakePlatformPlayer>[];
    hostKey = GlobalKey<_FeedHostState>();
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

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

  Future<void> pumpFeed(WidgetTester tester, {bool active = true}) async {
    tester.view.physicalSize = const Size(390, 844);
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
          navigatorObservers: <NavigatorObserver>[routeObserver],
          home: _FeedHost(
            key: hostKey,
            active: active,
            environment: environment(),
          ),
        ),
      ),
    );
  }

  Future<void> settle(WidgetTester tester, [int rounds = 12]) async {
    for (int i = 0; i < rounds; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    await tester.pumpAndSettle();
  }

  /// Pemutar yang benar-benar sedang mengeluarkan suara saat ini.
  List<FakePlatformPlayer> audible() => created
      .where((FakePlatformPlayer p) => p.state.playing && !p.disposed)
      .toList(growable: false);

  testWidgets('Setelah kembali dari timer, mengetuk gambar masih bisa mulai lagi (rantai batal tidak membuat keadaan loading macet)', (
    WidgetTester tester,
  ) async {
    await pumpFeed(tester);
    // Hanya maju 0.5s: feed masih dalam parsing, saat halaman pemutaran muncul _loading masih true.
    for (int i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(created, isEmpty, reason: 'Preview masih me-resolve, belum ada pemutar');

    await tester.tap(find.text('Lihat Semua Episode'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await settle(tester);
    expect(find.byType(PlayerScreen), findsOneWidget);

    // penutupan otomatis: keluar dari halaman pada waktunya, feed tetap diam.
    await tester.tapAt(tester.getCenter(find.byType(PlayerScreen)));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.byTooltip('Timer Mati Otomatis'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('15 mnt'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    clock.advance(const Duration(minutes: 15));
    await tester.pump(SleepTimer.tickInterval);
    await tester.pumpAndSettle();
    expect(find.byType(PlayerScreen), findsNothing);
    expect(audible(), isEmpty, reason: 'Setelah timer, feed tidak boleh bersuara sendiri');

    // Pengguna mengetuk layar: harus dapat memulai pemutaran kembali. Jika _loading tidak di-reset saat dilepaskan, tidak akan bisa diketik.
    created.clear();
    await tester.tap(find.byType(WatchFeedScreen));
    await settle(tester);
    expect(audible(), isNotEmpty, reason: 'Setelah kembali mengetuk gambar harus bisa memutar ulang');
    expect(tester.takeException(), isNull);
  });

  testWidgets('Balikan mulai stream tiba saat app sudah di background: tidak memulai sendiri di background', (WidgetTester tester) async {
    await pumpFeed(tester);
    for (int i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(created, isEmpty, reason: 'Preview masih me-resolve');

    // inactive: paused akan menghentikan penjadwalan frame, membuka stream akan terjebak di endOfFrame dan tidak bisa mengukur path sebenarnya.
    // inactive juga berarti 'tidak di foreground', produk tidak boleh memulai pemutaran.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    addTearDown(() {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    });

    // Parsing + streaming selesai saat "tidak di depan": tidak bisa play sendiri.
    await settle(tester);
    expect(created, isNotEmpty, reason: 'Pemutar memang dibangun selama periode meninggalkan foreground');
    expect(audible(), isEmpty, reason: 'Tidak di foreground tidak boleh bersuara otomatis');
    expect(tester.takeException(), isNull);
  });

  testWidgets('Ke background lalu kembali: preview yang sudah siap otomatis memulihkan pemutaran', (WidgetTester tester) async {
    await pumpFeed(tester);
    await settle(tester);
    expect(audible(), hasLength(1), reason: 'Preview sudah siap dan sedang memutar');
    final FakePlatformPlayer preview = audible().single;

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    addTearDown(() {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    });
    await tester.pump();
    expect(preview.state.playing, isFalse, reason: 'Ke background wajib langsung berhenti');

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await settle(tester);
    expect(preview.state.playing, isTrue, reason: 'Setelah kembali ke foreground harus memulihkan pemutaran');
    expect(audible(), hasLength(1), reason: 'Pemulihan tidak boleh membuka jalur ekstra');
    expect(tester.takeException(), isNull);
  });

  testWidgets('Keluar background saat resolve, kembali ke foreground hanya membangun satu jalur dan mulai normal', (
    WidgetTester tester,
  ) async {
    await pumpFeed(tester);
    for (int i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(created, isEmpty, reason: 'Preview masih me-resolve');
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    addTearDown(() {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    });
    await settle(tester);
    expect(created, hasLength(1), reason: 'Tidak di foreground hanya membangun jalur saat ini, tanpa pra-muat');
    expect(audible(), isEmpty);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await settle(tester);
    expect(audible(), hasLength(1), reason: 'Setelah kembali ke foreground harus mulai memutar normal');
    expect(created, hasLength(2), reason: 'Pemulihan hanya melengkapi pra-muat, tidak boleh memulai ulang jalur saat ini');
    expect(tester.takeException(), isNull);
  });

  testWidgets('Setelah pengguna pause manual, kembali ke foreground tidak memulihkan sendiri', (WidgetTester tester) async {
    await pumpFeed(tester);
    await settle(tester);
    final FakePlatformPlayer preview = audible().single;

    // Tekan layar untuk jeda (pengguna berhenti secara sengaja).
    await tester.tap(find.byType(WatchFeedScreen));
    await settle(tester);
    expect(preview.state.playing, isFalse, reason: 'Pengguna sudah pause manual');

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    addTearDown(() {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    });
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await settle(tester);
    expect(preview.state.playing, isFalse, reason: 'Kembali ke foreground tidak boleh menimpa pause manual pengguna');
    expect(audible(), isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Tab lain kembali ke foreground tidak memulai sendiri', (WidgetTester tester) async {
    await pumpFeed(tester, active: false);
    await settle(tester);
    expect(created, isEmpty, reason: 'Tab tidak di foreground tidak me-resolve');

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    addTearDown(() {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    });
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await settle(tester);
    expect(created, isEmpty, reason: 'Tab tidak di foreground, kembali ke foreground pun tidak boleh memulai pemutaran');
    expect(tester.takeException(), isNull);
  });

  testWidgets('Saat halaman putar menutupi, kembali ke foreground tidak memulai ulang stream feed', (WidgetTester tester) async {
    await pumpFeed(tester);
    await settle(tester);
    expect(audible(), hasLength(1));
    final int before = created.length;
    final NavigatorState navigator = tester.state<NavigatorState>(
      find.byType(Navigator),
    );
    navigator.push(
      MaterialPageRoute<void>(
        builder: (BuildContext context) =>
            const Scaffold(body: Text('盖住信息流的页面')),
      ),
    );
    await tester.pumpAndSettle();
    expect(audible(), isEmpty, reason: 'Saat tertutup melepas pemutar');

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    addTearDown(() {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    });
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await settle(tester);
    expect(created.length, before, reason: 'Saat tertutup, kembali ke foreground tidak boleh memulai stream ulang');
    expect(audible(), isEmpty);

    navigator.pop();
    await settle(tester);
    expect(audible(), hasLength(1), reason: 'Setelah route penutup ditarik, preview pulih');
    expect(tester.takeException(), isNull);
  });

  testWidgets('Setelah kembali dari timer, rebuild parent (listener fokus AppShell) tidak otomatis membuka ulang preview', (
    WidgetTester tester,
  ) async {
    await pumpFeed(tester);
    await settle(tester);
    expect(audible(), hasLength(1));

    await tester.tap(find.text('Lihat Semua Episode'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await settle(tester);
    expect(find.byType(PlayerScreen), findsOneWidget);

    // penutupan otomatis: keluar dari halaman pada waktunya, feed tetap diam.
    await tester.tapAt(tester.getCenter(find.byType(PlayerScreen)));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.byTooltip('Timer Mati Otomatis'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('15 mnt'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    clock.advance(const Duration(minutes: 15));
    await tester.pump(SleepTimer.tickInterval);
    await tester.pumpAndSettle();
    expect(find.byType(PlayerScreen), findsNothing);
    expect(audible(), isEmpty, reason: 'Setelah timer, feed tidak boleh bersuara sendiri');
    final int afterClose = created.length;

    // highlight-mode listener dari AppShell akan setState membangun ulang seluruh subtree; host
    // Rebuild dengan listener yang sama, active tetap tidak berubah - ini persis seperti "setelah kembali, layar tidak pulih,
    // Tapi jalan itu adalah "tapi segera membuka stream" setelah dibangun ulang.
    FocusManager.instance.highlightStrategy =
        FocusHighlightStrategy.alwaysTraditional;
    addTearDown(() {
      FocusManager.instance.highlightStrategy =
          FocusHighlightStrategy.automatic;
    });
    await settle(tester);
    expect(created.length, afterClose, reason: 'Rebuild tidak boleh membangun ulang pemutar');
    expect(audible(), isEmpty, reason: 'Rebuild tidak boleh otomatis membuka ulang preview');

    // penutupan otomatis juga tidak bisa dihentikan dengan"kembali ke foreground setelah ke background".
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    addTearDown(() {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    });
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await settle(tester);
    expect(created.length, afterClose, reason: 'Kembali ke foreground tidak boleh membangun ulang pemutar');
    expect(audible(), isEmpty, reason: 'Kembali ke foreground tidak boleh membuka kembali senyapnya timer');

    // Pengguna masih harus dapat memulihkan saat secara aktif mengetuk layar.
    await tester.tap(find.byType(WatchFeedScreen));
    await settle(tester);
    expect(audible(), hasLength(1), reason: 'Pengguna mengetuk gambar harus bisa memulihkan pemutaran');
    expect(tester.takeException(), isNull);
  });

  testWidgets('Setelah timer, mengganti halaman membuka kembali suara, kembali ke foreground setelahnya tetap bisa memulihkan', (
    WidgetTester tester,
  ) async {
    await pumpFeed(tester);
    await settle(tester);
    expect(audible(), hasLength(1));

    await tester.tap(find.text('Lihat Semua Episode'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await settle(tester);
    await tester.tapAt(tester.getCenter(find.byType(PlayerScreen)));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.byTooltip('Timer Mati Otomatis'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('15 mnt'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    clock.advance(const Duration(minutes: 15));
    await tester.pump(SleepTimer.tickInterval);
    await tester.pumpAndSettle();
    expect(find.byType(PlayerScreen), findsNothing);
    expect(audible(), isEmpty);

    // Pengguna beralih ke drama berikutnya: dengan niat yang jelas, lepaskan secara diam (atau tanda ini akan tetap ada sampai nanti,
    // (memblokir pemulihan ke depan dan retry gagal berikutnya).
    await tester.fling(find.byType(PageView), const Offset(0, -720), 1800);
    await settle(tester);
    expect(audible(), hasLength(1), reason: 'Setelah ganti halaman drama baru harus mulai diputar');
    final int afterSwipe = created.length;

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    addTearDown(() {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    });
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await settle(tester);
    expect(audible(), hasLength(1), reason: 'Senyap timer yang tersisa tidak boleh menghalangi pemulihan saat kembali ke foreground');
    expect(created.length, afterSwipe, reason: 'Pemulihan tidak boleh mulai stream dua kali');
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'macOS 切到后台或窗口失焦时保持播放不自动暂停',
    (WidgetTester tester) async {
      await pumpFeed(tester);
      await settle(tester);
      expect(audible(), hasLength(1), reason: 'Preview sudah siap dan sedang memutar');
      final FakePlatformPlayer preview = audible().single;

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      addTearDown(() {
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      });
      await tester.pump();
      expect(preview.state.playing, isTrue, reason: 'macOS kehilangan fokus tidak seharusnya pause pemutaran');

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await tester.pump();
      expect(preview.state.playing, isTrue, reason: 'macOS ke background tidak seharusnya pause pemutaran');
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );
}

/// Mensimulasikan AppShell: ia melakukan `setState` membangun ulang seluruh subtree saat mode input fokus berubah
/// （`addHighlightModeListener` → `_onHighlightModeChanged`）。
///
/// Di sini `active` tetap tidak berubah, hanya membangun ulang parent, ekuivalen dengan produksi setelah kembali ke halaman putar
/// Frame di mana AppShell membangun ulang `IndexedStack` karena berganti mode input.
class _FeedHost extends StatefulWidget {
  const _FeedHost({
    super.key,
    required this.active,
    required this.environment,
  });

  final bool active;
  final PlayerEnvironment environment;

  @override
  State<_FeedHost> createState() => _FeedHostState();
}

class _FeedHostState extends State<_FeedHost> {
  @override
  void initState() {
    super.initState();
    FocusManager.instance.addHighlightModeListener(_onHighlightModeChanged);
  }

  @override
  void dispose() {
    FocusManager.instance.removeHighlightModeListener(_onHighlightModeChanged);
    super.dispose();
  }

  void _onHighlightModeChanged(FocusHighlightMode mode) {
    if (mounted) {
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    return WatchFeedScreen(
      active: widget.active,
      environment: widget.environment,
    );
  }
}
