import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:apexduanju/app.dart';
import 'package:apexduanju/data/repository/mock_repositories.dart';
import 'package:apexduanju/providers/data_providers.dart';

void main() {
  testWidgets('renders the five tab shell and switches pages', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        // 固定 mock 数据源，避免测试环境触碰网络与原生 SDK。
        overrides: [
          catalogRepositoryProvider.overrideWithValue(MockCatalogRepository()),
          playbackRepositoryProvider
              .overrideWithValue(MockPlaybackRepository()),
          rankRepositoryProvider.overrideWithValue(MockRankRepository()),
        ],
        child: const ApexApp(),
      ),
    );
    // 推进假时钟让 mock 仓库的延迟数据落地（pumpAndSettle 不推进无帧时段）。
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();

    expect(find.text('Rekomendasi Untukmu'), findsOneWidget);
    for (final String label in <String>['Beranda', 'Kategori', 'Nonton', 'Mengikuti', 'Saya']) {
      expect(find.text(label), findsOneWidget);
    }

    await tester.drag(find.byType(CustomScrollView), const Offset(0, -900));
    await tester.pumpAndSettle();
    expect(find.text('Pembaruan Terbaru'), findsOneWidget);
    await tester.drag(find.byType(CustomScrollView), const Offset(0, 1200));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Kategori'));
    await tester.pumpAndSettle();
    expect(find.text('Temukan drama berikutnya berdasarkan genre'), findsOneWidget);

    await tester.tap(find.text('Urban').first);
    await tester.pumpAndSettle();
    expect(find.text('Urban · Drama Pilihan'), findsOneWidget);
    await tester.tap(find.text('Semua'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Nonton'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Lihat Semua Episode'), findsWidgets);

    await tester.tap(find.text('Mengikuti'));
    await tester.pumpAndSettle();
    expect(find.text('Lanjut tepat dari tontonan terakhir'), findsOneWidget);
    expect(find.text('Favorit Saya'), findsOneWidget);

    await tester.tap(find.text('Riwayat'));
    await tester.pumpAndSettle();
    expect(find.text('Total 3 riwayat tontonan'), findsOneWidget);

    await tester.tap(find.text('Saya'));
    await tester.pumpAndSettle();
    // 会员体系未上线：入口按 _showMembershipEntry 隐藏。
    expect(find.text('Member VIP'), findsNothing);
    expect(find.text('Aktifkan Member'), findsNothing);
    expect(find.text('Riwayat Tontonan'), findsOneWidget);

    await tester.tap(find.text('Riwayat Tontonan'));
    await tester.pumpAndSettle();
    expect(find.text('Total 3 riwayat tontonan'), findsOneWidget);
    expect(find.text('Mengikuti'), findsWidgets);

    await tester.tap(find.text('Beranda'));
    await tester.pumpAndSettle();
    expect(find.text('Rekomendasi Untukmu'), findsOneWidget);

    expect(tester.takeException(), isNull);
  });

  testWidgets('rank board tabs render provider data and switch boards', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        // 与首个用例一致的 mock 数据源；榜单仓库走 MockRankRepository，
        // Tab 与条目均来自 rankPageProvider 的真实数据流。
        overrides: [
          catalogRepositoryProvider.overrideWithValue(MockCatalogRepository()),
          playbackRepositoryProvider
              .overrideWithValue(MockPlaybackRepository()),
          rankRepositoryProvider.overrideWithValue(MockRankRepository()),
        ],
        child: const ApexApp(),
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();

    // 榜单已降为子页面：从首页右上角的榜单入口进入。
    await tester.tap(find.byTooltip('Peringkat'));
    await tester.pumpAndSettle();
    // Tab 来自 RankPage.tabs，默认选中 selected==true 的「热播榜」。
    expect(find.text('Peringkat Terpopuler'), findsOneWidget);
    expect(find.text('Peringkat Drama Baru'), findsOneWidget);
    expect(find.text('Peringkat Tamat'), findsOneWidget);
    // 条目已渲染：第 1 名的名次文本存在。
    expect(find.text('1'), findsOneWidget);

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
}
