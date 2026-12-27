import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:apexduanju/data/repository/mock_repositories.dart';
import 'package:apexduanju/providers/data_providers.dart';
import 'package:apexduanju/screens/home_screen.dart';
import 'package:apexduanju/theme/app_theme.dart';
import 'package:apexduanju/widgets/drama_card.dart';

/// Urutan episode dalam grid saat ini (mengambil seriesId menurut urutan render).
List<String> _gridOrder(WidgetTester tester) => tester
    .widgetList<DramaCard>(find.byType(DramaCard))
    .map((DramaCard card) => card.drama.id)
    .toList(growable: false);

Future<void> _pumpHome(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1200, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    ProviderScope(
      // Gunakan data sumber mock yang tetap, hindari tes lingkungan mengakses jaringan dan native SDK.
      overrides: [
        catalogRepositoryProvider.overrideWithValue(MockCatalogRepository()),
      ],
      child: MaterialApp(
        theme: AppTheme.light,
        home: const Scaffold(body: HomeScreen()),
      ),
    ),
  );
  // Majukan waktu mock agar data delay dari repositori mock disimpan.
  await tester.pump(const Duration(milliseconds: 500));
  await tester.pumpAndSettle();
}

Future<void> _tapShuffle(WidgetTester tester) async {
  await tester.tap(find.text('Ganti'));
  await tester.pump(const Duration(milliseconds: 500));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('Setelah ketuk "Ganti" berganti ke set konten lain', (WidgetTester tester) async {
    await _pumpHome(tester);
    final Set<String> before = _gridOrder(tester).toSet();
    expect(before.length, greaterThan(1));

    await _tapShuffle(tester);

    final Set<String> after = _gridOrder(tester).toSet();
    // Permintaan kunci: konten itu sendiri harus berubah, bukan mengurutkan ulang batch yang sama.
    expect(after.intersection(before).length, lessThan(before.length));
  });

  testWidgets('Mengetuk "Ganti" berulang, tiap kali mengganti satu set', (WidgetTester tester) async {
    await _pumpHome(tester);
    Set<String> previous = _gridOrder(tester).toSet();

    for (int click = 1; click <= 3; click++) {
      await _tapShuffle(tester);
      final Set<String> current = _gridOrder(tester).toSet();
      expect(
        current.intersection(previous).length,
        lessThan(previous.length),
        reason: 'Ketukan ke-$click tidak mengganti konten',
      );
      previous = current;
    }
  });

  testWidgets('Setelah ganti kanal "Ganti" tetap berfungsi', (WidgetTester tester) async {
    await _pumpHome(tester);

    await tester.tap(find.text('Drama'));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
    final Set<String> before = _gridOrder(tester).toSet();
    expect(before.length, greaterThan(1));

    await _tapShuffle(tester);

    final Set<String> after = _gridOrder(tester).toSet();
    expect(after.intersection(before).length, lessThan(before.length));
  });
}
