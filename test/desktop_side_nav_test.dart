import 'package:apexduanju/app.dart';
import 'package:apexduanju/data/repository/mock_repositories.dart';
import 'package:apexduanju/providers/data_providers.dart';
import 'package:apexduanju/screens/following_screen.dart';
import 'package:apexduanju/screens/rank_screen.dart';
import 'package:apexduanju/screens/recent_updates_screen.dart';
import 'package:apexduanju/widgets/app_bottom_nav.dart';
import 'package:apexduanju/widgets/app_side_nav.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// Entri sidebar liquid glass desktop dan navigasi bawah mobile dipisahkan:
/// Indeks halaman diseragamkan (0 Beranda ... 6 Saya), desktop tambahan dua halaman papan peringkat / rilis terbaru,
/// Mobile tetap 5 item dan pemetaan tidak bergeser (Ikuti Drama halaman 5, Saya halaman 6).
void main() {
  test('Navigasi bawah 5 item dipetakan ke indeks halaman 0/1/2/5/6, sidebar 7 item memetakan 0..6', () {
    expect(
      AppBottomNav.entries.map((AppNavEntry e) => e.tab),
      <int>[0, 1, 2, 5, 6],
    );
    expect(
      AppBottomNav.entries.map((AppNavEntry e) => e.label),
      <String>['Beranda', 'Kategori', 'Nonton', 'Mengikuti', 'Saya'],
    );
    expect(AppSideNav.entries.map((AppNavEntry e) => e.tab), <int>[
      0,
      1,
      2,
      3,
      4,
      5,
      6,
    ]);
    expect(
      AppSideNav.entries.map((AppNavEntry e) => e.label),
      <String>['Beranda', 'Kategori', 'Nonton', 'Peringkat', 'Pembaruan Terbaru', 'Mengikuti', 'Saya'],
    );
  });

  Future<void> pumpApp(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          catalogRepositoryProvider.overrideWithValue(MockCatalogRepository()),
          playbackRepositoryProvider.overrideWithValue(MockPlaybackRepository()),
          rankRepositoryProvider.overrideWithValue(MockRankRepository()),
        ],
        child: const ApexApp(),
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
  }

  /// Timer penundaan untuk membersihkan data mock di akhir, menghindari error timer yang tertunda.
  Future<void> drain(WidgetTester tester) async {
    for (int i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  }

  testWidgets('Jendela lebar: sidebar punya Papan Peringkat/Pembaruan Terbaru, memilih mengganti halaman tanpa panah kembali', (
    WidgetTester tester,
  ) async {
    await pumpApp(tester, const Size(1400, 900));

    expect(find.text('Peringkat'), findsWidgets);
    expect(find.text('Pembaruan Terbaru'), findsWidgets);
    expect(find.byType(AppSideNav), findsOneWidget);
    expect(find.byType(AppBottomNav), findsNothing);

    await tester.tap(find.text('Peringkat').first);
    await tester.pumpAndSettle();
    expect(find.byType(RankScreen), findsOneWidget);
    expect(
      find.byIcon(Icons.arrow_back_ios_new_rounded),
      findsNothing,
      reason: 'Tab level satu tidak seharusnya menampilkan tombol kembali',
    );

    await tester.tap(find.text('Pembaruan Terbaru').first);
    await tester.pumpAndSettle();
    expect(find.byType(RecentUpdatesScreen), findsOneWidget);
    expect(find.byIcon(Icons.arrow_back_ios_new_rounded), findsNothing);

    await drain(tester);
  });

  testWidgets('Jendela sempit: navigasi bawah tanpa Papan Peringkat/Pembaruan Terbaru, Ikuti Drama tetap terjangkau', (
    WidgetTester tester,
  ) async {
    await pumpApp(tester, const Size(390, 844));

    expect(find.byType(AppBottomNav), findsOneWidget);
    expect(find.byType(AppSideNav), findsNothing);
    expect(find.text('Peringkat'), findsNothing);
    expect(find.text('Pembaruan Terbaru'), findsWidgets, reason: 'Judul blok beranda memang ada');

    await tester.tap(find.text('Mengikuti'));
    await tester.pumpAndSettle();
    expect(find.byType(FollowingScreen), findsOneWidget);

    await drain(tester);
  });

  testWidgets('Jendela lebar: tombol bawah menyembunyikan sidebar menjadi ikon saja, dibuka memulihkan label', (
    WidgetTester tester,
  ) async {
    await pumpApp(tester, const Size(1400, 900));
    expect(find.byIcon(Icons.keyboard_double_arrow_left_rounded), findsOneWidget);

    await tester.tap(find.byIcon(Icons.keyboard_double_arrow_left_rounded));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.keyboard_double_arrow_right_rounded), findsOneWidget);
    expect(find.text('Peringkat'), findsNothing, reason: 'Keadaan tersembunyi tidak menampilkan label entri');
    expect(find.byTooltip('Peringkat'), findsWidgets, reason: 'Label beralih ke Tooltip (termasuk Tooltip yang sudah ada di bar atas beranda)');
    // Lebar dalam keadaan menyusut: lebar sidebar secara keseluruhan jauh lebih kecil daripada keadaan terbuka.
    final AppSideNav nav = tester.widget<AppSideNav>(find.byType(AppSideNav));
    expect(nav.collapsed, isTrue);

    await tester.tap(find.byIcon(Icons.keyboard_double_arrow_right_rounded));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(find.text('Peringkat'), findsWidgets);

    await drain(tester);
  });
}
