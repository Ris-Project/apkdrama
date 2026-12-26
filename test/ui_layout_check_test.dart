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
    // 搜索历史是全局通知器，用例间残留会让搜索页多出一段布局。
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
        // 布局测试固定走 mock 数据源，避免测试环境触碰网络与原生 SDK。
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
    // mock 仓库带 350ms 人为延迟；pumpAndSettle 不会推进无帧调度的假时钟，
    // 需显式推进时间让异步数据落地。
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
    // 轮播在桌面版隐藏后首屏更短，目标可能贴着视口底边，
    // 先确保完全可见再点，否则命中会被遮挡。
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
      // 推进假时钟让 mock 仓库的延迟数据落地。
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

      // mock 环境聚合数据不带多季信息：季行不显示，页面主体照常渲染。
      expect(find.byKey(const Key('detail-season-row')), findsNothing);
      expect(find.text('Pilih Episode'), findsOneWidget);
      expect(find.text('Putar Sekarang'), findsOneWidget);
      // 聚合数据就绪后，相关推荐区渲染 seriesDetail 返回的列表。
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

    // 多季聚合数据就绪后出现季行，默认选中第 1 季（3 集）。
    expect(find.byKey(const Key('detail-season-row')), findsOneWidget);
    expect(find.text('第一季'), findsOneWidget);
    expect(find.text('第二季'), findsOneWidget);
    expect(find.text('3'), findsOneWidget);
    expect(find.text('4'), findsNothing);

    // 切到第 2 季：分集按新 seriesId 重新拉取（6 集）。
    await tester.tap(find.text('第二季'));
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
      expect(find.text('Trending'), findsOneWidget);
      // mock 热搜榜来自 mockFeatured：前三名标题必须渲染出来
      // （同时出现在猜你想搜 chip 里，因此是 findsWidgets）。
      expect(find.text('Suami Kilat Pewaris Konglomerat'), findsWidgets);
      expect(find.text('Lahir Kembali: Comeback dari Nol'), findsWidgets);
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
    expect(find.text('Trending'), findsOneWidget);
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
    expect(find.text('Trending'), findsOneWidget);
    expect(find.text('Suami Kilat Pewaris Konglomerat'), findsWidgets);
  });

  testWidgets('search suggestions wait for the 350ms debounce', (
    WidgetTester tester,
  ) async {
    await pumpScreen(tester, const SearchScreen(), size: const Size(390, 844));
    await tester.enterText(find.byType(TextField), 'Suami');
    // debounce 未到不请求联想词。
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
    // mock 搜索按标题包含匹配：只有「闪婚老公是财阀」命中。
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
      // 筛选面板来自 filterPanelProvider：mock 返回「题材」一组 12 个选项。
      expect(find.text('Genre'), findsOneWidget);
      expect(
        find.descendant(of: find.byType(SoftChip), matching: find.text('Urban')),
        findsOneWidget,
      );
      // 「全部」态：全量真实短剧网格（空 selections = 不筛选）。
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

    // mock 12 部按 6 条/页分页：首页应有「加载更多」与「已显示 6 部」。
    expect(find.text('Menampilkan 6 judul'), findsOneWidget);
    final Finder loadMore = find.text('Muat lagi');
    expect(loadMore, findsOneWidget);

    await tester.tap(loadMore);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();

    // 第二页追加后拿全 12 部，「加载更多」消失、计数复位为「共 N 部」。
    // SliverGrid 懒加载只构建可见卡片，这里以计数与按钮消失为准。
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

    // 「全部」先加载第二页（共 12 部）。
    await tester.tap(find.text('Muat lagi'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(find.text('Total 12 judul'), findsOneWidget);

    // 切到「古装」筛选：追加页作废，只展示该题材首页（3 部）。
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
        // 用真实桌面的横屏窗口：竖屏尺寸下「宽屏布局」与「全屏态」恰好同时
        // 翻转，图标错用布局标志的 bug 测不出来（Windows 窗口永远是横的）。
        size: const Size(1280, 720),
      );

      // 未进全屏时按钮必须是「全屏」：图标要跟窗口全屏标志走，
      // 不能跟横屏布局走。
      expect(find.byTooltip('Layar Penuh'), findsWidgets);
      expect(find.byTooltip('Keluar Layar Penuh'), findsNothing);

      await tester.tap(find.byTooltip('Layar Penuh').first);
      await tester.pump();
      // 进全屏：先藏标题栏再设全屏。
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
      // 退全屏：先出全屏再恢复标题栏。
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
    // macOS 的置顶入口是原生标题栏图钉（apexduanju/window_pin，见
    // macos/Runner/MainFlutterWindow.swift），Dart 只在退页时发 unpin 复位。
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
      // 顶栏不再有 Dart 侧图钉入口，置顶按钮只在原生标题栏上。
      expect(find.byTooltip('窗口置顶'), findsNothing);
      expect(find.byTooltip('取消置顶'), findsNothing);
      expect(calls, isEmpty);

      // 退页：dispose 必须发 unpin 复位，避免窗口永久悬浮。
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
    // 切集复用了相邻集预解析结果：开流失败会丢弃缓存自动重试一次，再失败
    // 才落到错误态，所以比不带预取时多一次 open。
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
    // 开播后会在后台预解析下一集（mock 有 400ms 延迟），把计时器走完，
    // 否则页面销毁后测试会报「A Timer is still pending」。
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
    // 尺寸已知也不该出现入口：小窗通道只在桌面（Windows / macOS）注册。
    backend.setVideoSize(1280, 720);
    await tester.pumpAndSettle();
    // 等下一集预解析的延时任务落地，否则测试结束时会报 pending timer。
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
    // macOS 与 Windows 共用同一套入口判据与小窗布局，只是原生实现不同。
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

    // 竖屏片源：比例与换向请求原生效到同一通道。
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
    // 先把视图恢复到正常尺寸再 pump：exit 的 setState 会以主窗口布局渲染
    // 一帧，右侧操作栏在 216 高的小窗尺寸里会溢出（Windows 用例靠先等
    // 控制层自动隐藏避开了这一点）。
    tester.view.physicalSize = const Size(800, 600);
    await tester.pump();
    expect(find.byTooltip('Buka jendela kecil'), findsOneWidget);
    expect(calls.last.method, 'exit');
    // 开播后会在后台预解析下一集（mock 有 400ms 延迟），收尾把计时器走完，
    // 否则测试结束时会报「A Timer is still pending」。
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
    // 原生拒绝后回滚：仍是主窗口形态，入口还能再点一次。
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
    // 开播后会在后台预解析下一集（mock 有 400ms 延迟），收尾把计时器走完，
    // 否则测试结束时会报「A Timer is still pending」。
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

    // 「全部」态：全量剧集网格（mock filter 无筛选返回 12 部）。
    expect(find.byType(DramaCard), findsWidgets);
    expect(find.text('Semua Drama'), findsOneWidget);

    // 点「古装」chip → watch filterResultProvider('genre=古装')。
    await tester.tap(
      find.descendant(of: find.byType(SoftChip), matching: find.text('Kostum')),
    );
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();

    expect(find.text('Kostum · Drama Pilihan'), findsOneWidget);
    expect(find.text('Total 3 judul'), findsOneWidget);
    expect(find.byType(DramaCard), findsNWidgets(3));
    expect(find.text('Terlempar ke Kerajaan: Selir yang Berani'), findsOneWidget);

    // 点回每组第一项「全部」（value=''）→ 回全量列表，标题复位。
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
    // 「年代」在横滑列表靠后，先滚动到可见再点选。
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

    // 组内单选：后选的「年代」替换「古装」，不做并集（mock 里年代仅 1 部）。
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

    // mock 数据里没有 category=现言 的剧：结果为空 → EmptyState。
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
    // 「看全部」清空筛选回全量列表。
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
      // Tab 与条目均来自 rankPageProvider（MockRankRepository）。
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

    // 点 Tab 换 rankPageProvider([contentId, boardId]) 的数据源。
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
    // 移动端竖屏把清晰度收进「播放设置」；这里验证右栏入口能打开清晰度面板。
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
    // 纯 UI 环境下 bundle 未解析，面板呈现解析中空态而不是崩溃。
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
    // 纯 UI 环境下 Player 未就绪，右侧操作栏与底部兜底控制行会同时渲染
    // 倍速入口（Windows 因走桌面布局只渲染一处）。两者打开同一面板，取第一个。
    await tester.tap(find.text('Kecepatan').first);
    await tester.pumpAndSettle();
    expect(find.text('Putar dengan kecepatan'), findsOneWidget);
    expect(find.text('0.5x'), findsOneWidget);
    expect(find.text('2.0x'), findsOneWidget);
    expect(find.text('4.0x'), findsOneWidget);
    expect(find.text('5.0x'), findsOneWidget);

    // 选中 5x 后关闭面板，并同步两处倍速按钮的文案。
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
    // 追加的 override：watch providers 走真实 WatchStore，
    // 数据来自 SharedPreferences mock 初始值（不触碰插件）。
    await seedWatchStore(
      history: _storeDramaA,
      historyOlder: _storeDramaB,
      favorite: _storeFavorite,
    );

    // 继续观看：最新的甲在上，进度条按 progress/duration 渲染。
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
    // 收藏横滑 rail 来自同一 store 的收藏列表。
    expect(find.text('Favorit Saya'), findsOneWidget);
    expect(find.text('Drama Favorit C'), findsOneWidget);

    // 历史：计数 + 时间倒序。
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

    // 收藏网格：快照重建的 DramaCard（rating 0 时 meta 只显示分类）。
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

    // 单条删除：删掉最新的甲，乙仍在。
    await tester.tap(find.byTooltip('Hapus Catatan').first);
    await tester.pumpAndSettle();
    expect(find.text('Total 1 riwayat tontonan'), findsOneWidget);
    expect(find.text('Drama Tersimpan A'), findsNothing);
    expect(find.text('Drama Tersimpan B'), findsOneWidget);

    // 清空：现有按钮接线 clearHistory，列表被空态替换。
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

    // toggle 写入 store 并落盘（mock prefs），图标随状态切换。
    await tester.tap(find.byTooltip('Favorit'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Hapus Favorit'), findsOneWidget);

    // 新的 ProviderScope 重新读 store：追剧收藏页出现该剧。
    await pumpScreen(
      tester,
      following(FollowingTab.favorites),
      size: const Size(390, 844),
    );
    expect(find.byType(DramaCard), findsOneWidget);
    expect(find.text(mockHero.title), findsOneWidget);

    // 再次进详情页：收藏态已持久化，取消收藏后追剧页回到空态。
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

/// 详情页折叠测试用：固定返回 30 集，避免 mock 数据只有 3 集。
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

/// 追加用例的 store 播种：按 WatchStore 的真实 JSON schema 写入
/// SharedPreferences mock 初始值，让 providers 直接读真实数据流。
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

/// 追加用例的固定快照：甲最新（at 2000）、乙更早（at 1000）、丙是收藏。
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

  // 播放页改成「先 play:false 开流、seek 到位再起播」后，起播会显式调
  // play/pause；假播放器不实现会抛 UnimplementedError，页面直接落错误态。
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

/// 固定返回多季聚合数据，验证详情页季 Tab 的交互数据流。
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

/// 「season-two」返回 6 集，其余 seriesId 走 mock 实现，便于断言切季后重拉。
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
