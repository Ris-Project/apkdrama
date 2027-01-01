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
        // Gunakan sumber data mock yang tetap, hindari tes lingkungan menyentuh jaringan dan SDK native.
        overrides: [
          catalogRepositoryProvider.overrideWithValue(MockCatalogRepository()),
          playbackRepositoryProvider
              .overrideWithValue(MockPlaybackRepository()),
          rankRepositoryProvider.overrideWithValue(MockRankRepository()),
        ],
        child: const ApexApp(),
      ),
    );
    // Dorong jam palsu agar data tertunda dari repositori mock terealisasikan (pumpAndSettle tidak maju saat tidak ada frame).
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

    await tester.tap(find.text('Perkotaan').first);
    await tester.pumpAndSettle();
    expect(find.text('Perkotaan · Drama Pilihan'), findsOneWidget);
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
    // Sistem anggota belum diluncurkan: masuk disembunyikan berdasarkan _showMembershipEntry.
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
        // mock data source yang konsisten dengan use case pertama; repository ranking menggunakan MockRankRepository,
        // Tab dan item berasal dari data stream nyata dari rankPageProvider.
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

    // Papan peringkat telah menjadi sub-halaman: masuk melalui pintu papan peringkat di pojok kanan atas halaman utama.
    await tester.tap(find.byTooltip('Peringkat'));
    await tester.pumpAndSettle();
    // Tab dari RankPage.tabs, secara default dipilih yang"papan peringkat tren"dengan selected==true.
    expect(find.text('Peringkat Terpopuler'), findsOneWidget);
    expect(find.text('Peringkat Drama Baru'), findsOneWidget);
    expect(find.text('Peringkat Tamat'), findsOneWidget);
    // Item sudah dirender: teks peringkat untuk tempat ke-1 ada.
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
