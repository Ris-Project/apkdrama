import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart' as media;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:apexduanju/app_state/search_history.dart';
import 'package:apexduanju/data/local/watch_store.dart';
import 'package:apexduanju/data/mock_data.dart';
import 'package:apexduanju/data/repository/mock_repositories.dart';
import 'package:apexduanju/data/repository/repositories.dart';
import 'package:apexduanju/models/danmaku_cue.dart';
import 'package:apexduanju/models/drama.dart';
import 'package:apexduanju/models/playback.dart';
import 'package:apexduanju/models/series_detail.dart';
import 'package:apexduanju/player/player_environment.dart';
import 'package:apexduanju/providers/data_providers.dart';
import 'package:apexduanju/screens/category_screen.dart';
import 'package:apexduanju/screens/downloads_screen.dart';
import 'package:apexduanju/screens/drama_detail_screen.dart';
import 'package:apexduanju/screens/following_screen.dart';
import 'package:apexduanju/screens/home_screen.dart';
import 'package:apexduanju/screens/membership_screen.dart';
import 'package:apexduanju/screens/playback_settings_screen.dart';
import 'package:apexduanju/screens/player_screen.dart';
import 'package:apexduanju/screens/profile_screen.dart';
import 'package:apexduanju/screens/rank_screen.dart';
import 'package:apexduanju/screens/recent_updates_screen.dart';
import 'package:apexduanju/screens/search_screen.dart';
import 'package:apexduanju/screens/settings_screen.dart';
import 'package:apexduanju/screens/watch_feed_screen.dart';
import 'package:apexduanju/theme/app_theme.dart';
import 'package:apexduanju/widgets/drama_card.dart';
import 'package:apexduanju/widgets/soft_chip.dart';

void main() {
  setUp(() {
    // Riwayat pencarian adalah notifikasi global, sisa antar kasus akan membuat halaman pencarian memiliki tata letak ekstra.
    searchHistory.value = const <String>[];
  });

  final List<Size> sizes = <Size>[
    const Size(320, 640),
    const Size(390, 844),
    const Size(800, 1000),
  ];

  Future<void> pumpScreen(
    WidgetTester tester,
    Widget screen, {
    required Size size,
    bool dark = false,
    double textScale = 1,
    PlaybackRepository? playbackRepository,
    CatalogRepository? catalogRepository,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        // Tes layout selalu pakai sumber data mock, hindari tes lingkungan menyentuh jaringan dan SDK native.
        overrides: [
          catalogRepositoryProvider.overrideWithValue(
            catalogRepository ?? MockCatalogRepository(),
          ),
          playbackRepositoryProvider.overrideWithValue(
            playbackRepository ?? MockPlaybackRepository(),
          ),
          rankRepositoryProvider.overrideWithValue(MockRankRepository()),
        ],
        child: MaterialApp(
          theme: AppTheme.light,
          darkTheme: AppTheme.dark,
          themeMode: dark ? ThemeMode.dark : ThemeMode.light,
          builder: textScale == 1
              ? null
              : (BuildContext context, Widget? child) {
                  final MediaQueryData data = MediaQuery.of(context);
                  return MediaQuery(
                    data: data.copyWith(
                      textScaler: TextScaler.linear(textScale),
                    ),
                    child: child!,
                  );
                },
          home: screen,
        ),
      ),
    );
    //mock repo memiliki penundaan buatan 350ms; pumpAndSettle tidak akan memajukan jam palsu tanpa penjadwalan frame,
    // Perlu secara eksplisit memajukan waktu agar data asinkron tersimpan.
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  }

  Widget following(FollowingTab tab) {
    return Scaffold(
      body: FollowingScreen(
        selectedTab: tab,
        onTabChanged: (FollowingTab _) {},
      ),
    );
  }

  const Widget profile = Scaffold(
    body: ProfileScreen(onOpenFollowing: _absorbTab, onOpenCategory: _noop),
  );

  for (final Size size in sizes) {
    testWidgets('tab screens layout at $size', (WidgetTester tester) async {
      await pumpScreen(tester, const Scaffold(body: HomeScreen()), size: size);
      await pumpScreen(
        tester,
        const Scaffold(body: CategoryScreen()),
        size: size,
      );
      await pumpScreen(tester, const Scaffold(body: RankScreen()), size: size);
      await pumpScreen(
        tester,
        following(FollowingTab.continueWatching),
        size: size,
      );
      await pumpScreen(tester, following(FollowingTab.favorites), size: size);
      await pumpScreen(tester, following(FollowingTab.history), size: size);
      await pumpScreen(tester, profile, size: size);
    });

    testWidgets('secondary screens layout at $size', (
      WidgetTester tester,
    ) async {
      await pumpScreen(tester, DramaDetailScreen(drama: mockHero), size: size);
      await pumpScreen(tester, PlayerScreen(drama: mockHero), size: size);
      await pumpScreen(tester, const MembershipScreen(), size: size);
      await pumpScreen(tester, DownloadsScreen(onBrowse: _noop), size: size);
      await pumpScreen(tester, const RecentUpdatesScreen(), size: size);
      await pumpScreen(tester, const SettingsScreen(), size: size);
      await pumpScreen(tester, const PlaybackSettingsScreen(), size: size);
    });
  }

  testWidgets('recent updates switches day and lists dramas', (
    WidgetTester tester,
  ) async {
    await pumpScreen(
      tester,
      const RecentUpdatesScreen(),
      size: const Size(390, 844),
    );
    expect(find.text('Hari Ini'), findsOneWidget);
    expect(find.byType(DramaCard), findsWidgets);

    await tester.tap(find.text('Besok'));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byType(DramaCard), findsWidgets);
  });

  testWidgets('home recent-updates entry opens the calendar page', (
    WidgetTester tester,
  ) async {
    await pumpScreen(
      tester,
      const Scaffold(body: HomeScreen()),
      size: const Size(390, 844),
    );
    final Finder more = find.text('Lihat Lainnya');
    await tester.dragUntilVisible(
      more,
      find.byType(CustomScrollView),
      const Offset(0, -220),
    );
    // Carousel disembunyikan di desktop versi, layar pertama lebih pendek, target mungkin menempel di dasar viewport,
    // Pastikan sudah terlihat sempurna sebelum diklik, kalau tidak, tekanannya akan tertutup.
    await tester.ensureVisible(more);
    await tester.pumpAndSettle();
    await tester.tap(more);
    await tester.pumpAndSettle();
    expect(find.byType(RecentUpdatesScreen), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('detail switches to the info tab', (WidgetTester tester) async {
    await pumpScreen(
      tester,
      DramaDetailScreen(drama: mockHero),
      size: const Size(390, 844),
    );
    await tester.tap(find.text('Detail'));
    await tester.pumpAndSettle();
    expect(find.text('Kategori'), findsOneWidget);
    expect(find.text('Status'), findsOneWidget);
    expect(find.text('Semua episode sudah rilis'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('detail folds episode grid to the first 20', (
    WidgetTester tester,
  ) async {
    await pumpScreen(
      tester,
      DramaDetailScreen(drama: mockHero),
      size: const Size(390, 844),
      playbackRepository: _ThirtyEpisodePlaybackRepository(),
    );

    expect(find.text('20'), findsOneWidget);
    expect(find.text('21'), findsNothing);
    expect(find.textContaining('Buka semua'), findsOneWidget);

    await tester.tap(find.textContaining('Buka semua'));
    await tester.pumpAndSettle();
    expect(find.text('21'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('settings header back button hugs the left edge', (
    WidgetTester tester,
  ) async {
    const Size size = Size(390, 844);

    for (final bool dark in <bool>[false, true]) {
      await pumpScreen(tester, const SettingsScreen(), size: size, dark: dark);

      final Finder backButton = find.byTooltip('Kembali');
      expect(backButton, findsOneWidget);
      final double backDx = tester.getTopLeft(backButton).dx;
      expect(backDx, lessThan(20), reason: 'back icon must hug the left edge');

      final double titleCenterDx = tester.getCenter(find.text('Pengaturan')).dx;
      expect(
        (titleCenterDx - size.width / 2).abs(),
        lessThan(4),
        reason: 'title must stay horizontally centered',
      );
    }
  });

  testWidgets('dark mode renders every primary screen', (
    WidgetTester tester,
  ) async {
    const Size size = Size(390, 844);
    await pumpScreen(
      tester,
      const Scaffold(body: HomeScreen()),
      size: size,
      dark: true,
    );
    await pumpScreen(
      tester,
      const Scaffold(body: CategoryScreen()),
      size: size,
      dark: true,
    );
    await pumpScreen(
      tester,
      const Scaffold(body: RankScreen()),
      size: size,
      dark: true,
    );
    await pumpScreen(
      tester,
      following(FollowingTab.continueWatching),
      size: size,
      dark: true,
    );
    await pumpScreen(tester, profile, size: size, dark: true);
    await pumpScreen(
      tester,
      DramaDetailScreen(drama: mockHero),
      size: size,
      dark: true,
    );
    await pumpScreen(
      tester,
      PlayerScreen(drama: mockHero),
      size: size,
      dark: true,
    );
    await pumpScreen(tester, const SettingsScreen(), size: size, dark: true);
    await pumpScreen(tester, const MembershipScreen(), size: size, dark: true);
  });

  testWidgets('scrolled content has no overflow', (WidgetTester tester) async {
    const Size size = Size(390, 844);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    Future<void> pump(Widget screen) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            catalogRepositoryProvider.overrideWithValue(
              MockCatalogRepository(),
            ),
            playbackRepositoryProvider.overrideWithValue(
              MockPlaybackRepository(),
            ),
            rankRepositoryProvider.overrideWithValue(MockRankRepository()),
          ],
          child: MaterialApp(
            theme: AppTheme.light,
            darkTheme: AppTheme.dark,
            home: screen,
          ),
        ),
      );
      // Majukan jam palsu agar data tertunda dari repositori mock dapat disimpan.
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();
    }

    await pump(const Scaffold(body: HomeScreen()));
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -700));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await pump(const Scaffold(body: CategoryScreen()));
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -600));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await pump(const Scaffold(body: RankScreen()));
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -700));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await pump(following(FollowingTab.continueWatching));
    await tester.drag(find.byType(ListView).first, const Offset(0, -400));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await pump(following(FollowingTab.favorites));
    await tester.drag(find.byType(GridView), const Offset(0, -500));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await pump(following(FollowingTab.history));
    await tester.drag(find.byType(ListView), const Offset(0, -400));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await pump(profile);
    await tester.drag(find.byType(ListView), const Offset(0, -400));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await pump(const SettingsScreen());
    await tester.drag(find.byType(ListView), const Offset(0, -400));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await pump(const MembershipScreen());
    await tester.drag(
      find.byType(SingleChildScrollView),
      const Offset(0, -400),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await pump(DramaDetailScreen(drama: mockHero));
    await tester.drag(
      find.byType(SingleChildScrollView).first,
      const Offset(0, -500),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('large text scale 1.3 does not overflow', (
    WidgetTester tester,
  ) async {
    const Size size = Size(390, 844);

    await pumpScreen(
      tester,
      const Scaffold(body: HomeScreen()),
      size: size,
      textScale: 1.3,
    );
    await pumpScreen(
      tester,
      const Scaffold(body: CategoryScreen()),
      size: size,
      textScale: 1.3,
    );
    await pumpScreen(
      tester,
      const Scaffold(body: RankScreen()),
      size: size,
      textScale: 1.3,
    );
    await pumpScreen(
      tester,
      following(FollowingTab.continueWatching),
      size: size,
      textScale: 1.3,
    );
    await pumpScreen(tester, profile, size: size, textScale: 1.3);
    await pumpScreen(
      tester,
      DramaDetailScreen(drama: mockHero),
      size: size,
      textScale: 1.3,
    );
    await pumpScreen(
      tester,
      const SettingsScreen(),
      size: size,
      textScale: 1.3,
    );
    await pumpScreen(
      tester,
      const PlaybackSettingsScreen(),
      size: size,
      textScale: 1.3,
    );
    await pumpScreen(
      tester,
      const MembershipScreen(),
      size: size,
      textScale: 1.3,
    );
  });

  testWidgets(
    'detail renders recommendations and hides season row when single season',
    (WidgetTester tester) async {
      await pumpScreen(
        tester,
        DramaDetailScreen(drama: mockHero),
        size: const Size(390, 844),
      );

      // data agregat di lingkungan mock tidak memiliki informasi musim: baris musim tidak ditampilkan, halaman utama dirender normal.
      expect(find.byKey(const Key('detail-season-row')), findsNothing);
      expect(find.text('Pilih Episode'), findsOneWidget);
      expect(find.text('Putar Sekarang'), findsOneWidget);
      // Setelah data agregasi siap, area rekomendasi terkait merender daftar yang dikembalikan oleh seriesDetail.
      expect(find.text('Rekomendasi Terkait'), findsOneWidget);
      expect(find.text(mockDramas[1].title), findsOneWidget);
      expect(find.text(mockDramas[2].title), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('detail uses server recommendation title instead of Rekomendasi Terkait', (
    WidgetTester tester,
  ) async {
    final SeriesDetailData comic = SeriesDetailData(
      drama: mockHero,
      recommend: <Drama>[mockDramas[1], mockDramas[2]],
      recommendTitle: '更多漫剧',
    );

    await pumpScreen(
      tester,
      DramaDetailScreen(drama: mockHero),
      size: const Size(390, 844),
      catalogRepository: _RecommendCatalog(comic),
    );

    expect(find.text('Lainnya · Drama Animasi'), findsOneWidget);
    expect(find.text('Rekomendasi Terkait'), findsNothing);
    expect(find.text(mockDramas[1].title), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('detail hides recommendation section when list is empty', (
    WidgetTester tester,
  ) async {
    final SeriesDetailData empty = SeriesDetailData(
      drama: mockHero,
      recommendTitle: '',
    );

    await pumpScreen(
      tester,
      DramaDetailScreen(drama: mockHero),
      size: const Size(390, 844),
      catalogRepository: _RecommendCatalog(empty),
    );

    expect(find.text('Rekomendasi Terkait'), findsNothing);
    expect(find.text('Lihat Lainnya'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('multi-season detail shows season row and refetches episodes', (
    WidgetTester tester,
  ) async {
    const Size size = Size(390, 844);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final SeriesDetailData multiSeason = SeriesDetailData(
      drama: mockHero,
      seasons: const <SeasonInfo>[
        SeasonInfo(
          seriesId: 'flash-marriage',
          title: '第一季',
          index: 1,
          episodeCount: 3,
        ),
        SeasonInfo(
          seriesId: 'season-two',
          title: '第二季',
          index: 2,
          episodeCount: 6,
        ),
      ],
      isMultiSeason: true,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          catalogRepositoryProvider.overrideWithValue(
            _MultiSeasonCatalog(detail: multiSeason),
          ),
          playbackRepositoryProvider.overrideWithValue(
            _SeasonPlaybackRepository(),
          ),
          rankRepositoryProvider.overrideWithValue(MockRankRepository()),
        ],
        child: MaterialApp(
          theme: AppTheme.light,
          darkTheme: AppTheme.dark,
          home: DramaDetailScreen(drama: mockHero),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();

    // Setelah data multi-musim siap, bar musim muncul, pilih musim 1 secara default (3 episode).
    expect(find.byKey(const Key('detail-season-row')), findsOneWidget);
    expect(find.text('Musim 1'), findsOneWidget);
    expect(find.text('Musim 2'), findsOneWidget);
    expect(find.text('3'), findsOneWidget);
    expect(find.text('4'), findsNothing);

    // Ubah ke musim 2: episode diambil ulang dengan seriesId baru (6 episode).
    await tester.tap(find.text('Musim 2'));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
    expect(find.text('4'), findsOneWidget);
    expect(find.text('6'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('search screen layout at 320 / 390 / 800', (
    WidgetTester tester,
  ) async {
    for (final Size size in sizes) {
      await pumpScreen(tester, const SearchScreen(), size: size);
      expect(find.text('Tebakan pencarianmu'), findsOneWidget);
      expect(find.text('Sedang Tren'), findsOneWidget);
      // mock papan peringkat populer dari mockFeatured: tiga judul teratas harus dirender
      // (Muncul di chip rekomendasi pencarian, jadi adalah findsWidgets).
      expect(find.text('Suami Kilat Pewaris Konglomerat'), findsWidgets);
      expect(find.text('Lahir Kembali: Bangkit dari Nol'), findsWidgets);
      expect(find.text('Terlempar ke Kerajaan: Selir yang Berani'), findsWidgets);
    }
  });

  testWidgets('search screen renders in dark mode', (
    WidgetTester tester,
  ) async {
    await pumpScreen(
      tester,
      const SearchScreen(),
      size: const Size(390, 844),
      dark: true,
    );
    expect(find.text('Sedang Tren'), findsOneWidget);
    expect(find.text('Suami Kilat Pewaris Konglomerat'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('search screen survives 320 width and 1.3 text scale', (
    WidgetTester tester,
  ) async {
    await pumpScreen(
      tester,
      const SearchScreen(),
      size: const Size(320, 640),
      textScale: 1.3,
    );
    expect(find.text('Sedang Tren'), findsOneWidget);
    expect(find.text('Suami Kilat Pewaris Konglomerat'), findsWidgets);
  });

  testWidgets('search suggestions wait for the 350ms debounce', (
    WidgetTester tester,
  ) async {
    await pumpScreen(tester, const SearchScreen(), size: const Size(390, 844));
    await tester.enterText(find.byType(TextField), 'Suami');
    //debounce belum mencapai batas, tidak meminta kata saran.
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Suami Drama'), findsNothing);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(find.text('Suami Drama'), findsOneWidget);
    expect(find.text('Suami Tamat'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('submitting a query shows the result grid', (
    WidgetTester tester,
  ) async {
    await pumpScreen(tester, const SearchScreen(), size: const Size(390, 844));
    await tester.enterText(find.byType(TextField), 'Konglomerat');
    await tester.tap(find.text('Cari'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    // Pencarian mock mencocokkan bagian judul: hanya "Menikah Kilat dengan Suami Konglomerat" yang kena.
    expect(find.byType(DramaCard), findsOneWidget);
    expect(find.text('Suami Kilat Pewaris Konglomerat'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final Size size in sizes) {
    testWidgets('category screen renders real filter panel at $size', (
      WidgetTester tester,
    ) async {
      await pumpScreen(
        tester,
        const Scaffold(body: CategoryScreen()),
        size: size,
      );
      // Panel filter dari filterPanelProvider: mock kembalikan 'genre' 12 opsi.
      expect(find.text('Genre'), findsOneWidget);
      expect(
        find.descendant(of: find.byType(SoftChip), matching: find.text('Perkotaan')),
        findsOneWidget,
      );
      // Status 'Semua': tampilan grid drama pendek penuh (kosongkan selections = tidak ada filter).
      expect(find.byType(DramaCard), findsWidgets);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('category screen appends the next filter page', (
    WidgetTester tester,
  ) async {
    await pumpScreen(
      tester,
      const Scaffold(body: CategoryScreen()),
      size: const Size(390, 844),
    );

    // mock 12 judul dibagi 6/halaman: halaman pertama harus ada"muat lebih banyak"dan"6 judul ditampilkan".
    expect(find.text('Menampilkan 6 judul'), findsOneWidget);
    final Finder loadMore = find.text('Muat lagi');
    expect(loadMore, findsOneWidget);

    await tester.tap(loadMore);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();

    // Setelah halaman kedua ditambahkan, total 12 drama tercapai, 'Muat lebih' menghilang, penghitung direset ke 'Total N drama'.
    // SliverGrid lazy loading hanya membangun kartu yang terlihat, di sini dihitung dengan menghilangnya tombol.
    expect(loadMore, findsNothing);
    expect(find.text('Total 12 judul'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('category filter switch discards stale appended pages', (
    WidgetTester tester,
  ) async {
    await pumpScreen(
      tester,
      const Scaffold(body: CategoryScreen()),
      size: const Size(390, 844),
    );

    // "Semua" memuat halaman kedua terlebih dahulu (total 12 drama). 
    await tester.tap(find.text('Muat lagi'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(find.text('Total 12 judul'), findsOneWidget);

    // Ganti filter "period kuno": halaman tambahan dibuang, hanya tampil beranda genre tersebut (3 judul).
    await tester.tap(
      find.descendant(of: find.byType(SoftChip), matching: find.text('Kostum')),
    );
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();

    expect(find.text('Kostum · Drama Pilihan'), findsOneWidget);
    expect(find.text('Total 3 judul'), findsOneWidget);
    expect(find.byType(DramaCard), findsNWidgets(3));
    expect(tester.takeException(), isNull);
  });

  testWidgets('player Windows fullscreen hides and restores native title bar', (
    WidgetTester tester,
  ) async {
    const MethodChannel channel = MethodChannel('window_manager');
    final List<MethodCall> calls = <MethodCall>[];
    final TestDefaultBinaryMessenger messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (MethodCall call) async {
      calls.add(call);
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    try {
      await pumpScreen(
        tester,
        PlayerScreen(drama: mockHero),
        // Gunakan jendela desktop landscape di ukuran portrait: 'layout lebar' dan 'mode fullscreen' secara
        // Terbalik, bug ikon salah menggunakan flag layout tidak terdeteksi (jendela Windows selalu lanskap).
        size: const Size(1280, 720),
      );

      // Saat tidak dalam mode layar penuh, tombol harus berupa 'Layar Penuh': ikon harus mengikuti status layar penuh jendela,
      // Tidak bisa mengikuti layout lanskap.
      expect(find.byTooltip('Layar Penuh'), findsWidgets);
      expect(find.byTooltip('Keluar Layar Penuh'), findsNothing);

      await tester.tap(find.byTooltip('Layar Penuh').first);
      await tester.pump();
      // Masuk layar penuh: sembunyikan bilah judul dulu baru set layar penuh.
      expect(
        calls.map((MethodCall call) => call.method),
        containsAllInOrder(<String>['setTitleBarStyle', 'setFullScreen']),
      );
      final Map<Object?, Object?> enterTitleArgs =
          calls
                  .firstWhere(
                    (MethodCall call) => call.method == 'setTitleBarStyle',
                  )
                  .arguments
              as Map<Object?, Object?>;
      expect(enterTitleArgs['titleBarStyle'], 'hidden');
      expect(enterTitleArgs['windowButtonVisibility'], isFalse);

      calls.clear();
      await tester.tap(find.byTooltip('Keluar Layar Penuh').first);
      await tester.pump();
      // Keluar layar penuh: keluar dari layar penuh dulu baru pulihkan bilah judul.
      expect(
        calls.map((MethodCall call) => call.method),
        containsAllInOrder(<String>['setFullScreen', 'setTitleBarStyle']),
      );
      final Map<Object?, Object?> leaveTitleArgs =
          calls
                  .lastWhere(
                    (MethodCall call) => call.method == 'setTitleBarStyle',
                  )
                  .arguments
              as Map<Object?, Object?>;
      expect(leaveTitleArgs['titleBarStyle'], 'normal');
      expect(tester.takeException(), isNull);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('macOS player page unpins via native channel on disposal', (
    WidgetTester tester,
  ) async {
    // Titik masuk pin di macOS adalah pin bilah judul asli (apexduanju/window_pin, lihat
    //macos/Runner/MainFlutterWindow.swift) , Dart hanya mengirim unpin reset saat keluar dari halaman.
    const MethodChannel channel = MethodChannel('apexduanju/window_pin');
    final List<MethodCall> calls = <MethodCall>[];
    final TestDefaultBinaryMessenger messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (MethodCall call) async {
      calls.add(call);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    try {
      await pumpScreen(
        tester,
        PlayerScreen(drama: mockHero),
        size: const Size(1280, 720),
      );
      // Top bar tidak lagi memiliki Dart pin, tombol pin hanya di native title bar.
      expect(find.byTooltip('窗口置顶'), findsNothing);
      expect(find.byTooltip('取消置顶'), findsNothing);
      expect(calls, isEmpty);

      // Keluar dari halaman: dispose harus mengirimkan unpin untuk reset, hindari jendela melayang permanen.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      expect(
        calls.map((call) => call.method),
        contains('unpin'),
      );
      expect(tester.takeException(), isNull);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('player page never sends unpin off macOS', (WidgetTester tester) async {
    const MethodChannel channel = MethodChannel('apexduanju/window_pin');
    final List<MethodCall> calls = <MethodCall>[];
    final TestDefaultBinaryMessenger messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (MethodCall call) async {
      calls.add(call);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    await pumpScreen(
      tester,
      PlayerScreen(drama: mockHero),
      size: const Size(1280, 720),
    );
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    expect(calls, isEmpty);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('Windows mini player restores on Escape, button and disposal', (
    WidgetTester tester,
  ) async {
    const MethodChannel channel = MethodChannel('apexduanju/mini_player');
    final List<MethodCall> calls = <MethodCall>[];
    final backend = _MiniPlayerBackend();
    final TestDefaultBinaryMessenger messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (MethodCall call) async {
      calls.add(call);
      if (call.method == 'exit') {
        await Future<void>.value();
        tester.view.physicalSize = const Size(800, 600);
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await pumpScreen(
      tester,
      PlayerScreen(
        drama: mockHero,
        environment: PlayerEnvironment(platformPlayerFactory: () => backend),
      ),
      size: const Size(800, 600),
    );
    final State<StatefulWidget> player = tester.state(find.byType(PlayerScreen));
    expect(backend.opens, 1);
    expect(find.byTooltip('Buka jendela kecil'), findsNothing);

    backend.setVideoSize(1280, 720, rotate: 90);
    await tester.pumpAndSettle();

    Future<void> enter(Size size) async {
      await tester.tap(find.byTooltip('Buka jendela kecil'));
      await tester.pump();
      tester.view.physicalSize = size;
      await tester.pump();
      expect(find.byTooltip('Pilih Episode'), findsNothing);
      expect(find.byTooltip('Kembali ke jendela pemutar'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }

    await enter(const Size(208, 156));
    expect(calls.first.method, 'setAspectRatio');
    expect(calls.first.arguments, 720 / 1280);
    expect(calls.where((call) => call.method == 'enter').single.arguments, isTrue);
    await tester.dragFrom(const Offset(14, 65), const Offset(40, 10));
    expect(
      calls.map((call) => call.method),
      <String>['setAspectRatio', 'enter', 'drag'],
    );
    backend.setPlaying(true);
    await tester.pump();
    await tester.pump(const Duration(seconds: 4));
    expect(find.byTooltip('Kembali ke jendela pemutar').hitTestable(), findsNothing);
    backend.failOpen = true;
    await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.byTooltip('Mundur 10 detik'), findsNothing);
    expect(find.byTooltip('Kembali ke jendela pemutar').hitTestable(), findsOneWidget);
    await tester.pumpAndSettle();
    expect(find.text('Pemutaran gagal, silakan coba lagi'), findsOneWidget);
    expect(find.byTooltip('Mundur 10 detik'), findsNothing);
    backend.setPlaying(false);
    backend.failOpen = false;
    await tester.tap(find.text('Coba Lagi'));
    await tester.pumpAndSettle();
    // Mengubah episode menggunakan hasil pra-parsis episode berdekatan: kegagalan membuka stream akan membuang cache dan mencoba ulang otomatis sekali, jika gagal lagi
    // Baru sampai ke status error, jadi satu kali open lebih banyak dibandingkan tanpa pre-fetch.
    expect(backend.opens, 4);
    expect(find.byTooltip('Mundur 10 detik'), findsOneWidget);
    expect(calls.where((call) => call.method == 'setOrientation'), isEmpty);
    backend.setVideoSize(720, 1280, rotate: 270);
    await tester.pump();
    backend.setVideoSize(1920, 1080);
    await tester.pump();
    backend.setVideoSize(720, 1280);
    await tester.pump();
    expect(
      calls.where((call) => call.method == 'setOrientation')
          .map((call) => call.arguments),
      <bool>[false, true],
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(find.byTooltip('Buka jendela kecil'), findsOneWidget);
    backend.setVideoSize(720, 1280, rotate: 270);
    await tester.pumpAndSettle();
    await enter(const Size(216, 384));
    expect(calls.last.arguments, isFalse);
    await tester.tap(find.byTooltip('Kembali ke jendela pemutar'));
    await tester.pump();
    expect(tester.state(find.byType(PlayerScreen)), same(player));
    backend.setVideoSize(720, 1280);
    await tester.pumpAndSettle();
    await enter(const Size(384, 216));
    expect(calls.last.arguments, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    expect(
      calls.where((call) => call.method == 'setAspectRatio')
          .map((call) => call.arguments),
      <double>[
        720 / 1280, 1280 / 720, 1920 / 1080, 720 / 1280, 1280 / 720, 720 / 1280,
      ],
    );
    expect(calls.map((call) => call.method), <String>[
      'setAspectRatio', 'enter', 'drag',
      'setAspectRatio', 'setOrientation',
      'setAspectRatio',
      'setAspectRatio', 'setOrientation',
      'exit',
      'setAspectRatio', 'enter', 'exit',
      'setAspectRatio', 'enter', 'exit',
    ]);
    // Setelah episode dimulai, parsing untuk episode berikutnya dilakukan di background (mock delay 400ms), tunggu timer selesai,
    // Kalau tidak, setelah halaman dihancurkan, pengujian akan muncul 'A Timer is still pending'.
    await tester.pump(const Duration(milliseconds: 500));
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('mini player entry stays hidden on mobile', (
    WidgetTester tester,
  ) async {
    final backend = _MiniPlayerBackend();
    await pumpScreen(
      tester,
      PlayerScreen(
        drama: mockHero,
        environment: PlayerEnvironment(platformPlayerFactory: () => backend),
      ),
      size: const Size(390, 844),
    );
    // Jika ukurannya sudah diketahui, seharusnya tidak ada entri: kanal jendela kecil hanya terdaftar di desktop (Windows / macOS).
    backend.setVideoSize(1280, 720);
    await tester.pumpAndSettle();
    // Tugas tunda untuk parsing episode berikutnya harus selesai dulu, jika tidak akan ada pending timer saat tes berakhir.
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Buka jendela kecil'), findsNothing);
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('mini player entry works on macOS', (
    WidgetTester tester,
  ) async {
    const MethodChannel channel = MethodChannel('apexduanju/mini_player');
    final List<MethodCall> calls = <MethodCall>[];
    final backend = _MiniPlayerBackend();
    final TestDefaultBinaryMessenger messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (MethodCall call) async {
      calls.add(call);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await pumpScreen(
      tester,
      PlayerScreen(
        drama: mockHero,
        environment: PlayerEnvironment(platformPlayerFactory: () => backend),
      ),
      size: const Size(800, 600),
    );
    backend.setVideoSize(1280, 720);
    await tester.pumpAndSettle();
    // macOS dan Windows menggunakan kriteria masuk dan tata letak jendela kecil yang sama, hanya implementasi aslinya yang berbeda.
    expect(find.byTooltip('Buka jendela kecil'), findsOneWidget);

    await tester.tap(find.byTooltip('Buka jendela kecil'));
    await tester.pump();
    tester.view.physicalSize = const Size(384, 216);
    await tester.pump();
    expect(
      calls.where((call) => call.method == 'setAspectRatio').single.arguments,
      1280 / 720,
    );
    expect(calls.where((call) => call.method == 'enter').single.arguments, isFalse);
    expect(find.byTooltip('Kembali ke jendela pemutar'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.dragFrom(const Offset(14, 65), const Offset(40, 10));
    await tester.pump();
    expect(calls.last.method, 'drag');

    // Sumber drama mode potret: rasio dan permintaan orientasi dikirim ke channel yang sama.
    backend.setVideoSize(720, 1280);
    await tester.pump();
    expect(
      calls.where((call) => call.method == 'setAspectRatio').last.arguments,
      720 / 1280,
    );
    expect(
      calls.where((call) => call.method == 'setOrientation').single.arguments,
      isTrue,
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    // Kembalikan tampilan ke ukuran normal sebelum pump: setState saat exit akan merender dengan layout jendela utama
    // Satu frame, bilah operasi kanan akan meluap di ukuran jendela kecil 216 tinggi (pada Windows kasusnya menunggu dulu
    // Penyembunyian otomatis kontrol menghindari titik ini).
    tester.view.physicalSize = const Size(800, 600);
    await tester.pump();
    expect(find.byTooltip('Buka jendela kecil'), findsOneWidget);
    expect(calls.last.method, 'exit');
    // Setelah episode dimulai, parsing untuk episode berikutnya dilakukan di background (mock delay 400ms), saat selesai timer berakhir,
    // Kalau tidak, saat pengujian berakhir akan muncul 'A Timer is still pending'.
    await tester.pump(const Duration(milliseconds: 500));
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('mini player entry failure keeps the entry available', (
    WidgetTester tester,
  ) async {
    const MethodChannel channel = MethodChannel('apexduanju/mini_player');
    final backend = _MiniPlayerBackend();
    int enterCalls = 0;
    final TestDefaultBinaryMessenger messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (MethodCall call) async {
      if (call.method == 'enter') {
        enterCalls++;
        throw PlatformException(code: 'window', message: 'enter failed');
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await pumpScreen(
      tester,
      PlayerScreen(
        drama: mockHero,
        environment: PlayerEnvironment(platformPlayerFactory: () => backend),
      ),
      size: const Size(800, 600),
    );
    backend.setVideoSize(1280, 720);
    await tester.pumpAndSettle();
    expect(find.byTooltip('Buka jendela kecil'), findsOneWidget);

    await tester.tap(find.byTooltip('Buka jendela kecil'));
    await tester.pumpAndSettle();
    // Setelah ditolak native: kembali ke bentuk window utama, masukan masih bisa diklik lagi.
    expect(find.byTooltip('Buka jendela kecil'), findsOneWidget);
    expect(find.byTooltip('Kembali ke jendela pemutar'), findsNothing);

    await tester.tap(find.byTooltip('Buka jendela kecil'));
    await tester.pumpAndSettle();
    expect(enterCalls, 2);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('mini player progress slider seeks', (
    WidgetTester tester,
  ) async {
    const MethodChannel channel = MethodChannel('apexduanju/mini_player');
    final backend = _MiniPlayerBackend();
    final TestDefaultBinaryMessenger messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (MethodCall call) async => null);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await pumpScreen(
      tester,
      PlayerScreen(
        drama: mockHero,
        environment: PlayerEnvironment(platformPlayerFactory: () => backend),
      ),
      size: const Size(800, 600),
    );
    backend.setVideoSize(1280, 720);
    backend.setDuration(const Duration(seconds: 100));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Buka jendela kecil'));
    await tester.pump();
    tester.view.physicalSize = const Size(384, 216);
    await tester.pump();
    expect(find.byType(Slider), findsOneWidget);

    await tester.drag(find.byType(Slider), const Offset(40, 0));
    await tester.pumpAndSettle();
    expect(backend.lastSeek, isNotNull);
    expect(backend.lastSeek!.inSeconds, greaterThan(30));
    expect(backend.lastSeek!.inSeconds, lessThanOrEqualTo(100));
    // Setelah episode dimulai, parsing untuk episode berikutnya dilakukan di background (mock delay 400ms), saat selesai timer berakhir,
    // Kalau tidak, saat pengujian berakhir akan muncul 'A Timer is still pending'.
    await tester.pump(const Duration(milliseconds: 500));
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('category filter chip tap refreshes the result grid', (
    WidgetTester tester,
  ) async {
    await pumpScreen(
      tester,
      const Scaffold(body: CategoryScreen()),
      size: const Size(390, 844),
    );

    // "Semua": Grid drama lengkap (filter mock mengembalikan 12 drama).
    expect(find.byType(DramaCard), findsWidgets);
    expect(find.text('Semua Drama'), findsOneWidget);

    // Tekan chip 'Klasik' → watch filterResultProvider('genre=Klasik').
    await tester.tap(
      find.descendant(of: find.byType(SoftChip), matching: find.text('Kostum')),
    );
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();

    expect(find.text('Kostum · Drama Pilihan'), findsOneWidget);
    expect(find.text('Total 3 judul'), findsOneWidget);
    expect(find.byType(DramaCard), findsNWidgets(3));
    expect(find.text('Terlempar ke Kerajaan: Selir yang Berani'), findsOneWidget);

    // Tekan kembali ke item pertama setiap grup 'Semua' (value='') → kembali ke daftar lengkap, judul direset.
    await tester.tap(
      find.descendant(of: find.byType(SoftChip), matching: find.text('Semua')),
    );
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(find.text('Semua Drama'), findsOneWidget);
    expect(find.byType(DramaCard), findsWidgets);
  });

  testWidgets('category filter keeps one selection per group', (
    WidgetTester tester,
  ) async {
    await pumpScreen(
      tester,
      const Scaffold(body: CategoryScreen()),
      size: const Size(390, 844),
    );

    await tester.tap(
      find.descendant(of: find.byType(SoftChip), matching: find.text('Kostum')),
    );
    await tester.pump(const Duration(milliseconds: 120));
    // "Tahunan" di bagian akhir daftar geser horizontal, scroll dulu ke yang terlihat baru dipilih.
    await tester.scrollUntilVisible(
      find.descendant(of: find.byType(SoftChip), matching: find.text('Era')),
      60,
      scrollable: find
          .descendant(
            of: find.byType(SingleChildScrollView),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(of: find.byType(SoftChip), matching: find.text('Era')),
    );
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();

    // Pilihan dalam grup: 'era' yang dipilih nanti menggantikan 'perioda kuno', tidak melakukan union (di mock hanya ada 1 era).
    expect(find.text('Era · Drama Pilihan'), findsOneWidget);
    expect(find.text('Total 1 judul'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('category filter with no match shows empty state', (
    WidgetTester tester,
  ) async {
    await pumpScreen(
      tester,
      const Scaffold(body: CategoryScreen()),
      size: const Size(390, 844),
    );

    // Data mock tidak punya drama dengan category=romansa modern: hasilnya kosong → EmptyState.
    final Finder romanChip = find.descendant(
      of: find.byType(SoftChip),
      matching: find.text('Roman Modern'),
    );
    await tester.ensureVisible(romanChip);
    await tester.pumpAndSettle();
    await tester.tap(romanChip);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();

    expect(find.text('Genre ini sedang disiapkan'), findsOneWidget);
    expect(find.byType(DramaCard), findsNothing);
    // "Lihat Semua" mengosongkan filter dan kembali ke daftar lengkap.
    await tester.tap(find.text('Lihat Semua'));
    await tester.pumpAndSettle();
    expect(find.text('Semua Drama'), findsOneWidget);
    expect(find.byType(DramaCard), findsWidgets);
  });

  testWidgets('rank screen renders provider data at 320 / 390 / 800', (
    WidgetTester tester,
  ) async {
    for (final Size size in sizes) {
      await pumpScreen(tester, const Scaffold(body: RankScreen()), size: size);
      // Tab dan entry berasal dari rankPageProvider (MockRankRepository).
      expect(find.text('Peringkat Terpopuler'), findsOneWidget);
      expect(find.text('Peringkat Drama Baru'), findsOneWidget);
      expect(find.text('Peringkat Tamat'), findsOneWidget);
      expect(find.text('1'), findsOneWidget);
    }
  });

  testWidgets('rank screen survives 320 width and 1.3 text scale', (
    WidgetTester tester,
  ) async {
    await pumpScreen(
      tester,
      const Scaffold(body: RankScreen()),
      size: const Size(320, 640),
      textScale: 1.3,
    );
    expect(find.text('Peringkat Terpopuler'), findsOneWidget);
    expect(find.text('1'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('watch feed renders the first drama and a play CTA', (
    WidgetTester tester,
  ) async {
    await pumpScreen(
      tester,
      const Scaffold(body: WatchFeedScreen(active: false)),
      size: const Size(390, 844),
    );

    expect(find.textContaining('Lihat Semua Episode'), findsWidgets);
    expect(find.text('Rekomendasi'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('rank screen switches boards via tabs', (
    WidgetTester tester,
  ) async {
    await pumpScreen(
      tester,
      const Scaffold(body: RankScreen()),
      size: const Size(390, 844),
    );
    expect(find.text('Peringkat Terpopuler'), findsOneWidget);
    expect(find.text('Peringkat Drama Baru'), findsOneWidget);
    expect(find.text('Peringkat Tamat'), findsOneWidget);

    // Tekan Tab untuk mengganti sumber data rankPageProvider([contentId, boardId]).
    await tester.tap(find.text('Peringkat Drama Baru'));
    await tester.pumpAndSettle();
    expect(find.text('Peringkat Terpopuler'), findsOneWidget);
    expect(find.text('1'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('Peringkat Tamat'));
    await tester.pumpAndSettle();
    expect(find.text('1'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('player quality sheet opens from the playback settings sheet', (
    WidgetTester tester,
  ) async {
    // Di mode potret mobile, kualitas dipindahkan ke 'Pengaturan pemutaran'; di sini verifikasi bahwa pintu kanan dapat membuka panel kualitas.
    await pumpScreen(
      tester,
      PlayerScreen(drama: mockHero),
      size: const Size(390, 844),
    );
    await tester.tap(find.byTooltip('Setelan Pemutaran'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Kualitas'));
    await tester.pumpAndSettle();
    expect(find.text('Kualitas'), findsOneWidget);
    // Dalam lingkungan murni UI, bundle belum diurai, panel menampilkan status kosan 'sedang mengurai' bukannya crash.
    expect(find.text('Alamat pemutar masih diresolusi, tunggu sebentar…'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.byTooltip('Tutup'));
    await tester.pumpAndSettle();
    expect(find.text('Kualitas'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('player speed sheet updates the rail label', (
    WidgetTester tester,
  ) async {
    await pumpScreen(
      tester,
      PlayerScreen(drama: mockHero),
      size: const Size(320, 640),
    );
    // Dalam lingkungan murni UI, Player belum siap, bilah operasi kanan dan baris kontrol fallback di bagian bawah akan dirender bersamaan
    // Masuk kecepatan putar (Windows karena menggunakan layout desktop hanya merender satu tempat). Keduanya membuka panel yang sama, ambil yang pertama.
    await tester.tap(find.text('Kecepatan').first);
    await tester.pumpAndSettle();
    expect(find.text('Putar dengan kecepatan'), findsOneWidget);
    expect(find.text('0.5x'), findsOneWidget);
    expect(find.text('2.0x'), findsOneWidget);
    expect(find.text('4.0x'), findsOneWidget);
    expect(find.text('5.0x'), findsOneWidget);

    // Tutup panel setelah dipilih 5x, sinkronkan teks tombol kecepatan di dua tempat.
    await tester.tap(find.text('5.0x'));
    await tester.pumpAndSettle();
    expect(find.text('5x'), findsWidgets);
    expect(find.text('Kecepatan'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  test('player sheet zone is the middle third', () {
    expect(isPlayerSheetZone(10, 300), isFalse);
    expect(isPlayerSheetZone(100, 300), isTrue);
    expect(isPlayerSheetZone(150, 300), isTrue);
    expect(isPlayerSheetZone(200, 300), isTrue);
    expect(isPlayerSheetZone(290, 300), isFalse);
  });

  test('paused indicator only shows on mobile with a ready player', () {
    expect(
      shouldShowPausedIndicator(
        mobile: true,
        hasPlayer: true,
        playing: false,
        loading: false,
        hasError: false,
      ),
      isTrue,
    );
    expect(
      shouldShowPausedIndicator(
        mobile: true,
        hasPlayer: true,
        playing: true,
        loading: false,
        hasError: false,
      ),
      isFalse,
    );
    expect(
      shouldShowPausedIndicator(
        mobile: false,
        hasPlayer: true,
        playing: false,
        loading: false,
        hasError: false,
      ),
      isFalse,
    );
    expect(
      shouldShowPausedIndicator(
        mobile: true,
        hasPlayer: false,
        playing: false,
        loading: false,
        hasError: false,
      ),
      isFalse,
    );
    expect(
      shouldShowPausedIndicator(
        mobile: true,
        hasPlayer: true,
        playing: false,
        loading: true,
        hasError: false,
      ),
      isFalse,
    );
    expect(
      shouldShowPausedIndicator(
        mobile: true,
        hasPlayer: true,
        playing: false,
        loading: false,
        hasError: true,
      ),
      isFalse,
    );
  });

  test('next preload episode respects the last episode', () {
    expect(nextPreloadEpisode(1, 3), 2);
    expect(nextPreloadEpisode(2, 3), 3);
    expect(nextPreloadEpisode(3, 3), 0);
    expect(nextPreloadEpisode(1, 0), 0);
  });

  test('vertical swipe commits only past threshold or fast flick', () {
    expect(
      swipeCommitDirection(dy: -300, velocity: 0, height: 800),
      1,
    );
    expect(
      swipeCommitDirection(dy: -100, velocity: -900, height: 800),
      1,
    );
    expect(
      swipeCommitDirection(dy: -100, velocity: 0, height: 800),
      0,
    );
    expect(
      swipeCommitDirection(dy: 300, velocity: 0, height: 800),
      -1,
    );
    expect(
      swipeCommitDirection(dy: 100, velocity: 0, height: 800),
      0,
    );
  });

  testWidgets('player vertical swipe advances to the next episode', (
    WidgetTester tester,
  ) async {
    await pumpScreen(
      tester,
      PlayerScreen(drama: mockHero),
      size: const Size(390, 844),
    );
    expect(find.text('Episode 1'), findsOneWidget);

    await tester.drag(find.byType(PlayerScreen), const Offset(0, -400));
    await tester.pump(const Duration(milliseconds: 320));
    await tester.pumpAndSettle();

    expect(find.text('Episode 2'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('player survives a second drag during the swipe animation', (
    WidgetTester tester,
  ) async {
    await pumpScreen(
      tester,
      PlayerScreen(drama: mockHero),
      size: const Size(390, 844),
    );

    await tester.drag(find.byType(PlayerScreen), const Offset(0, -400));
    await tester.pump(const Duration(milliseconds: 40));
    await tester.drag(find.byType(PlayerScreen), const Offset(0, -400));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();

    expect(find.text('Episode 2'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('player mobile layout hides next episode and adds settings entry', (
    WidgetTester tester,
  ) async {
    await pumpScreen(
      tester,
      PlayerScreen(drama: mockHero),
      size: const Size(390, 844),
    );

    expect(find.text('Episode Berikutnya'), findsNothing);
    expect(find.byTooltip('Setelan Pemutaran'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('player mobile settings sheet lists playback options', (
    WidgetTester tester,
  ) async {
    await pumpScreen(
      tester,
      PlayerScreen(drama: mockHero),
      size: const Size(390, 844),
    );

    await tester.tap(find.byTooltip('Setelan Pemutaran'));
    await tester.pumpAndSettle();

    expect(find.text('Kualitas'), findsOneWidget);
    expect(find.text('Setelan Danmaku'), findsOneWidget);
    expect(find.text('Putar otomatis'), findsOneWidget);
    expect(find.text('Volume'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('player desktop layout keeps the next episode panel', (
    WidgetTester tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    try {
      await pumpScreen(
        tester,
        PlayerScreen(drama: mockHero),
        size: const Size(800, 1000),
      );

      expect(find.text('Episode Berikutnya'), findsOneWidget);
      expect(find.byTooltip('Setelan Pemutaran'), findsNothing);
      expect(tester.takeException(), isNull);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('following tabs render data from the persisted watch store', (
    WidgetTester tester,
  ) async {
    // Override tambahan: watch providers pakai WatchStore asli,
    // Data berasal dari SharedPreferences nilai awal mock (tidak menyentuh plugin).
    await seedWatchStore(
      history: _storeDramaA,
      historyOlder: _storeDramaB,
      favorite: _storeFavorite,
    );

    // Lanjut menonton: yang terbaru di atas, bilah kemajuan dirender berdasarkan progress/duration.
    await pumpScreen(
      tester,
      following(FollowingTab.continueWatching),
      size: const Size(390, 844),
    );
    expect(find.text('Drama Tersimpan A'), findsOneWidget);
    expect(find.text('Drama Tersimpan B'), findsOneWidget);
    expect(find.text('Sampai episode 3 dari 80 episode'), findsOneWidget);
    expect(find.text('Ditonton 45%'), findsOneWidget);
    expect(find.text('Ditonton 30%'), findsOneWidget);
    final double topA = tester.getTopLeft(find.text('Drama Tersimpan A')).dy;
    final double topB = tester.getTopLeft(find.text('Drama Tersimpan B')).dy;
    expect(topA, lessThan(topB), reason: 'continue list is time-desc');
    // Rail geser horizontal koleksi berasal dari daftar koleksi di store yang sama.
    expect(find.text('Favorit Saya'), findsOneWidget);
    expect(find.text('Drama Favorit C'), findsOneWidget);

    // Riwayat: diurut menurut hitungan + waktu (terbaru dulu).
    await pumpScreen(
      tester,
      following(FollowingTab.history),
      size: const Size(390, 844),
    );
    expect(find.text('Total 2 riwayat tontonan'), findsOneWidget);
    expect(find.text('Drama Tersimpan A'), findsOneWidget);
    expect(find.text('Drama Tersimpan B'), findsOneWidget);
    expect(find.text('Sampai episode 3 dari 80 episode'), findsOneWidget);
    final double historyTopA = tester.getTopLeft(find.text('Drama Tersimpan A')).dy;
    final double historyTopB = tester.getTopLeft(find.text('Drama Tersimpan B')).dy;
    expect(historyTopA, lessThan(historyTopB), reason: 'history is time-desc');

    // Koleksi grid: DramaCard yang dibangun ulang dari snapshot (saat rating 0, meta hanya menampilkan kategori).
    await pumpScreen(
      tester,
      following(FollowingTab.favorites),
      size: const Size(390, 844),
    );
    expect(find.byType(DramaCard), findsOneWidget);
    expect(find.text('Drama Favorit C'), findsOneWidget);
    expect(find.text('Total 52 episode'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('history rows delete individually and clear all', (
    WidgetTester tester,
  ) async {
    await seedWatchStore(history: _storeDramaA, historyOlder: _storeDramaB);
    await pumpScreen(
      tester,
      following(FollowingTab.history),
      size: const Size(390, 844),
    );
    expect(find.text('Total 2 riwayat tontonan'), findsOneWidget);

    // delete satu item: hapus yang terbaru, yang lama masih ada.
    await tester.tap(find.byTooltip('Hapus Catatan').first);
    await tester.pumpAndSettle();
    expect(find.text('Total 1 riwayat tontonan'), findsOneWidget);
    expect(find.text('Drama Tersimpan A'), findsNothing);
    expect(find.text('Drama Tersimpan B'), findsOneWidget);

    // Kosongkan: tombol yang ada terhubung ke clearHistory, daftar diganti dengan state kosong.
    await tester.ensureVisible(find.text('Kosongkan'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Kosongkan'));
    await tester.pumpAndSettle();
    expect(find.text('Belum ada riwayat tontonan'), findsOneWidget);
    expect(find.text('Total 1 riwayat tontonan'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('detail favorite toggle syncs with following favorites', (
    WidgetTester tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await pumpScreen(
      tester,
      DramaDetailScreen(drama: mockHero),
      size: const Size(390, 844),
    );
    expect(find.byTooltip('Favorit'), findsOneWidget);
    expect(find.byTooltip('Hapus Favorit'), findsNothing);

    // toggle menulis ke store dan disimpan (mock prefs), ikon berubah sesuai status. 
    await tester.tap(find.byTooltip('Favorit'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Hapus Favorit'), findsOneWidget);

    // ProviderScope baru membaca ulang store: halaman koleksi drama ikutan muncul.
    await pumpScreen(
      tester,
      following(FollowingTab.favorites),
      size: const Size(390, 844),
    );
    expect(find.byType(DramaCard), findsOneWidget);
    expect(find.text(mockHero.title), findsOneWidget);

    // Masuk ke halaman detail lagi: status koleksi sudah tersimpan, setelah menghapus koleksi, halaman ikuti drama kembali ke keadaan kosong.
    await pumpScreen(
      tester,
      DramaDetailScreen(drama: mockHero),
      size: const Size(390, 844),
    );
    expect(find.byTooltip('Hapus Favorit'), findsOneWidget);
    await tester.tap(find.byTooltip('Hapus Favorit'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Favorit'), findsOneWidget);

    await pumpScreen(
      tester,
      following(FollowingTab.favorites),
      size: const Size(390, 844),
    );
    expect(find.text('Belum ada drama favorit'), findsOneWidget);
    expect(find.byType(DramaCard), findsNothing);
    expect(tester.takeException(), isNull);
  });
}

/// Untuk test lipatan halaman detail: selalu mengembalikan 30 episode, menghindari data mock hanya 3 episode.
class _ThirtyEpisodePlaybackRepository implements PlaybackRepository {
  @override
  Future<List<EpisodeInfo>> episodes(String seriesId) async {
    return List<EpisodeInfo>.generate(
      30,
      (int i) => EpisodeInfo(
        id: '$seriesId-ep${i + 1}',
        seriesId: seriesId,
        number: i + 1,
        title: '第${i + 1}集',
        playable: true,
      ),
    );
  }

  @override
  Future<PlaybackBundle> resolve(String episodeId) {
    throw UnimplementedError();
  }

  @override
  void invalidate(String episodeId) {}

  @override
  Future<PlaybackBundle> resolveForPlayback(String episodeId) =>
      resolve(episodeId);

  @override
  Future<List<DanmakuCue>> danmaku(String seriesId, String episodeId) async {
    return const <DanmakuCue>[];
  }
}

/// Penanaman store untuk test case tambahan: ditulis menurut schema JSON asli WatchStore
/// Nilai awal mock SharedPreferences, agar providers langsung membaca aliran data nyata.
Future<void> seedWatchStore({
  WatchSnapshot? history,
  WatchSnapshot? historyOlder,
  WatchSnapshot? favorite,
}) async {
  SharedPreferences.setMockInitialValues(<String, Object>{
    if (history != null)
      WatchStore.historyKey: WatchStore.encodeEntries(<WatchSnapshot>[
        history,
        ?historyOlder,
      ]),
    if (favorite != null)
      WatchStore.favoritesKey: WatchStore.encodeEntries(<WatchSnapshot>[
        favorite,
      ]),
  });
}

/// Snapshot tetap untuk test case tambahan: A terbaru (at 2000), B lebih awal (at 1000), C koleksi.
const WatchSnapshot _storeDramaA = WatchSnapshot(
  seriesId: 'store-drama-a',
  title: 'Drama Tersimpan A',
  category: '都市',
  kind: '短剧',
  episodes: 80,
  coverColorsSeed: 'store-drama-a-Drama Tersimpan A',
  lastEpisodeNumber: 3,
  lastEpisodeTitle: 'Memasuki Kota',
  progressSeconds: 90,
  durationSeconds: 200,
  lastWatchAt: 2000,
);

const WatchSnapshot _storeDramaB = WatchSnapshot(
  seriesId: 'store-drama-b',
  title: 'Drama Tersimpan B',
  category: '古装',
  kind: '短剧',
  episodes: 66,
  coverColorsSeed: 'store-drama-b-Drama Tersimpan B',
  lastEpisodeNumber: 7,
  lastEpisodeTitle: 'Tuan Muda Jangan Mengganggu',
  progressSeconds: 60,
  durationSeconds: 200,
  lastWatchAt: 1000,
);

const WatchSnapshot _storeFavorite = WatchSnapshot(
  seriesId: 'store-favorite-c',
  title: 'Drama Favorit C',
  category: '爱情',
  kind: '短剧',
  episodes: 52,
  coverColorsSeed: 'store-favorite-c-Drama Favorit C',
  lastEpisodeNumber: 1,
  lastEpisodeTitle: 'Laut Musim Panas',
  progressSeconds: 0,
  durationSeconds: 0,
  lastWatchAt: 500,
);

void _noop() {}

class _MiniPlayerBackend extends media.PlatformPlayer {
  _MiniPlayerBackend() : super(configuration: const media.PlayerConfiguration());

  int opens = 0;
  bool failOpen = false;
  Duration? lastSeek;

  void setDuration(Duration duration) {
    state = state.copyWith(duration: duration);
    durationController.add(duration);
  }

  @override
  Future<void> seek(Duration duration) async {
    lastSeek = duration;
  }

  void setVideoSize(int width, int height, {int rotate = 0}) {
    videoParamsController.add(
      media.VideoParams(dw: width, dh: height, rotate: rotate),
    );
  }

  void setPlaying(bool playing) {
    playingController.add(playing);
  }

  @override
  Future<void> open(media.Playable playable, {bool play = true}) async {
    opens++;
    videoParamsController.add(const media.VideoParams());
    if (failOpen) throw StateError('open failed');
  }

  Future<void> setProperty(String key, String value) async {}

  // Setelah halaman pemutaran diubah menjadi 'play:false dulu lalu seek ke posisi baru', pemutaran akan secara eksplisit memanggil
  // play/pause; pemutar palsu yang tidak mengimplementasikan akan melempar UnimplementedError, halaman langsung ke status error.
  @override
  Future<void> play() async {}

  @override
  Future<void> pause() async {}

  @override
  Future<void> setRate(double rate) async {}

  @override
  Future<void> setVolume(double volume) async {}

  @override
  Future<void> stop() async {}
}

void _absorbTab(FollowingTab _) {}

/// Selalu mengembalikan data agregat multi-musim, memverifikasi aliran data interaksi Tab musim di halaman detail.
class _RecommendCatalog extends MockCatalogRepository {
  _RecommendCatalog(this.detail);

  final SeriesDetailData detail;

  @override
  Future<SeriesDetailData> seriesDetail(String seriesId) async {
    await Future<void>.delayed(const Duration(milliseconds: 300));
    return detail;
  }
}

class _MultiSeasonCatalog extends MockCatalogRepository {
  _MultiSeasonCatalog({required this.detail});

  final SeriesDetailData detail;

  @override
  Future<SeriesDetailData> seriesDetail(String seriesId) async {
    await Future<void>.delayed(const Duration(milliseconds: 300));
    return detail;
  }
}

/// "season-two" mengembalikan 6 episode, seriesId lain memakai implementasi mock, memudahkan asersi re-fetch setelah ganti musim.
class _SeasonPlaybackRepository extends MockPlaybackRepository {
  @override
  Future<List<EpisodeInfo>> episodes(String seriesId) async {
    if (seriesId != 'season-two') {
      return super.episodes(seriesId);
    }
    await Future<void>.delayed(const Duration(milliseconds: 300));
    return List<EpisodeInfo>.generate(6, (int i) {
      return EpisodeInfo(
        id: 'season-two-ep${i + 1}',
        seriesId: seriesId,
        number: i + 1,
        title: '第${i + 1}集',
        playable: true,
      );
    });
  }
}
