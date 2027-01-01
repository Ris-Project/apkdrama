import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:apexduanju/app_state/search_history.dart';
import 'package:apexduanju/data/repository/mock_repositories.dart';
import 'package:apexduanju/providers/data_providers.dart';
import 'package:apexduanju/screens/search_screen.dart';
import 'package:apexduanju/theme/app_theme.dart';
import 'package:apexduanju/widgets/soft_chip.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    searchHistory.value = const <String>[];
  });

  Future<void> pumpSearch(WidgetTester tester) async {
    tester.view.physicalSize = const Size(390, 844);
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
          darkTheme: AppTheme.dark,
          themeMode: ThemeMode.light,
          home: const SearchScreen(),
        ),
      ),
    );
    //mock repo memiliki penundaan buatan 350ms, perlu memajukan waktu secara eksplisit agar pencarian populer mendarat.
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
  }

  testWidgets('Riwayat kosong seluruh segmen tidak dirender', (WidgetTester tester) async {
    await pumpSearch(tester);

    expect(find.text('Riwayat Pencarian'), findsNothing);
    expect(find.text('Tebakan pencarianmu'), findsOneWidget);
  });

  testWidgets('Ada riwayat: ditampilkan terbaru di depan, dan ditaruh sebelum rekomendasi pencarian', (
    WidgetTester tester,
  ) async {
    searchHistory.value = <String>['CEO', 'Suami'];
    await pumpSearch(tester);

    expect(find.text('Riwayat Pencarian'), findsOneWidget);
    expect(find.text('CEO'), findsOneWidget);
    expect(find.text('Suami'), findsOneWidget);
    // Urutan vertikal: judul riwayat pencarian berada di atas judul rekomendasi pencarian.
    final double historyY = tester.getTopLeft(find.text('Riwayat Pencarian')).dy;
    final double guessY = tester.getTopLeft(find.text('Tebakan pencarianmu')).dy;
    expect(historyY, lessThan(guessY));
  });

  testWidgets('Ketuk kata riwayat langsung masuk keadaan hasil', (WidgetTester tester) async {
    //mock pencarian cocok berdasarkan judul yang mengandung,"Konglomerat"cocok dengan"Suami Kilat Pewaris Konglomerat".
    searchHistory.value = <String>['Konglomerat'];
    await pumpSearch(tester);

    await tester.tap(find.text('Konglomerat'));
    // Biarkan frame setelah klik membuat searchResultProvider terlebih dahulu, baru lanjutkan dengan mock delay 300ms.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();

    // Kondisi halaman utama (pencarian populer) telah diganti dengan kondisi hasil, dan kata pencarian telah dicatat ke daftar lokal.
    expect(find.text('Sedang Tren'), findsNothing);
    expect(find.textContaining('"Konglomerat"'), findsWidgets);
    expect(find.text('Suami Kilat Pewaris Konglomerat'), findsOneWidget);
  });

  testWidgets('Tekan lama kata riwayat hanya menghapus entri itu', (WidgetTester tester) async {
    searchHistory.value = <String>['CEO', 'Suami'];
    await pumpSearch(tester);

    await tester.longPress(find.text('CEO'));
    await tester.pumpAndSettle();

    expect(searchHistory.value, <String>['Suami']);
    expect(find.text('CEO'), findsNothing);
  });

  testWidgets('Setelah ketuk bersihkan seluruh segmen hilang, dan tidak salah mengetuk chip mana pun', (WidgetTester tester) async {
    searchHistory.value = <String>['CEO', 'Suami'];
    await pumpSearch(tester);

    await tester.ensureVisible(find.text('Kosongkan'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Kosongkan'));
    await tester.pumpAndSettle();

    expect(searchHistory.value, isEmpty);
    expect(find.text('Riwayat Pencarian'), findsNothing);
    // Masih di beranda: membersihkan bukanlah aksi pencarian.
    expect(find.text('Sedang Tren'), findsOneWidget);
  });

  testWidgets('Kapsul lunak tetap mempertahankan semantik tekan lama (regresi)', (WidgetTester tester) async {
    searchHistory.value = <String>['CEO'];
    await pumpSearch(tester);

    final SoftChip chip = tester.widget<SoftChip>(find.byType(SoftChip).first);
    expect(chip.onLongPress, isNotNull);
  });
}
