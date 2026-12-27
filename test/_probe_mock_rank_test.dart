// Regresi integrasi: memverifikasi struktur direktori dua tingkat dan sampel aktor MockRankRepository.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:apexduanju/data/repository/mock_repositories.dart';
import 'package:apexduanju/models/catalog.dart';
import 'package:apexduanju/providers/data_providers.dart';
import 'package:apexduanju/screens/rank_screen.dart';
import 'package:apexduanju/theme/app_theme.dart';

Future<void> _pump(WidgetTester tester) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        rankRepositoryProvider.overrideWithValue(MockRankRepository()),
      ],
      child: MaterialApp(theme: AppTheme.light, home: const RankScreen()),
    ),
  );
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('Konten default hanya satu set papan bernama sama, dan bisa beralih ke konten aktor', (tester) async {
    await _pump(tester);
    // Tiga peringkat default untuk konten 'Semua', peringkat dengan nama yang sama tidak muncul dua kali.
    expect(find.text('Peringkat Terpopuler'), findsOneWidget);
    expect(find.text('Peringkat Drama Baru'), findsOneWidget);
    expect(find.text('Peringkat Tamat'), findsOneWidget);
    // Kategori konten tingkat satu ada.
    expect(find.text('Semua'), findsOneWidget);
    expect(find.text('Drama Nyata'), findsOneWidget);
    expect(find.text('Aktor'), findsOneWidget);
    expect(find.text('1'), findsOneWidget);

    // Ubah ke aktor: bar aktor ditampilkan berdasarkan nama, dan tidak membuat drama palsu.
    await tester.tap(find.text('Aktor'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(find.text('Lin Wanxing'), findsOneWidget);
    expect(find.text('Song Zhiyao'), findsOneWidget);
    expect(find.text('7,0 jt populer'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // Ubah kembali ke drama: hanya ada dua papan peringkatnya.
    await tester.tap(find.text('Drama Nyata'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(find.text('Peringkat Terpopuler'), findsOneWidget);
    expect(find.text('Peringkat Drama Baru'), findsOneWidget);
    expect(find.text('Peringkat Tamat'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  test('Repo Mock mengembalikan entri berbeda menurut content/board', () async {
    final MockRankRepository repo = MockRankRepository();
    final RankPage hot = await repo.rankPage(
      contentId: 'all',
      boardId: 'all_hot',
    );
    final RankPage done = await repo.rankPage(
      contentId: 'all',
      boardId: 'all_done',
    );
    final RankPage actor = await repo.rankPage(contentId: 'actor');
    expect(hot.contentId, 'all');
    expect(hot.boardId, 'all_hot');
    expect(hot.entries.map((RankEntry e) => e.rank), isNotEmpty);
    expect(hot.entries.every((RankEntry e) => e.drama != null), isTrue);
    expect(done.entries.first.drama!.id, isNot(hot.entries.first.drama!.id));
    expect(actor.entries.length, 3);
    expect(actor.entries.every((RankEntry e) => e.isActor), isTrue);
    expect(actor.entries.every((RankEntry e) => e.drama == null), isTrue);
    expect(
      actor.tabs
          .where((RankTab t) => t.selected)
          .map((RankTab t) => t.contentId),
      <String>['actor'],
    );
    // Daftar peringkat dengan nama yang sama tetap terpisah di dalam direktori (misalnya, 'Semua' dan 'drama' masing-masing memiliki daftar 'sedang tren').
    expect(actor.tabs.where((RankTab t) => t.label == 'Peringkat Terpopuler').length, 2);
  });
}
