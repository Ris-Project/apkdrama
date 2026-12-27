import 'package:apexduanju/data/mock_data.dart';
import 'package:apexduanju/data/repository/mock_repositories.dart';
import 'package:apexduanju/models/drama.dart';
import 'package:apexduanju/providers/data_providers.dart';
import 'package:apexduanju/screens/player_screen.dart';
import 'package:apexduanju/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Timing pembukaan panel pilih episode halaman putar: baru masuk halaman putar mengetuk pilih episode berkali-kali hanya boleh membuka satu lapis.
///
/// Daftar musim yang dibutuhkan panel saat cache miss harus menunggu satu permintaan detail, saat halaman putar baru mulai episode juga belum
/// kembali; di dua jeda menunggu ini pengguna akan mengetuk berkali-kali, titik regresinya "tidak boleh menumpuk popup berlapis-lapis".
///
/// Di sini tidak inject pemutar (lingkungan test tidak punya native library media_kit, halaman putar degradasi jadi UI murni),
/// Di layout lanskap tombol pilih episode tetap bisa dipakai, pas menutup skenario "sudah masuk halaman putar tapi episode belum tiba".
void main() {
  final Drama drama = mockHero;

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  /// Mode lanskap: bukan layout kompak, dalam lingkungan UI murni masih ada tombol masuk dengan tooltip 'Pilih Episode'.
  Future<void> pumpPlayer(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 800);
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
          home: PlayerScreen(drama: drama),
        ),
      ),
    );
    // Hanya satu frame: episode pertama dan detail masih dalam perjalanan, ini adalah lokasi pelaporan kerusakan.
    await tester.pump();
  }

  testWidgets('Panel terbuka, mengetuk pintu masuk berulang tidak menumpuk lapisan kedua', (WidgetTester tester) async {
    await pumpPlayer(tester);

    await tester.tap(find.byTooltip('Pilih Episode'));
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsOneWidget);

    // Klik berurutan tidak akan menumpuk panel: klik kedua jatuh di overlay (tutup), titik masuk juga tidak ditembus.
    await tester.tap(find.byTooltip('Pilih Episode'), warnIfMissed: false);
    await tester.pump();
    expect(find.byType(BottomSheet), findsOneWidget);
  });

  testWidgets('Setelah ketuk panel langsung terbuka, episode tiba menyusul', (WidgetTester tester) async {
    await pumpPlayer(tester);

    await tester.tap(find.byTooltip('Pilih Episode'));
    await tester.pump();

    // Tunggu permintaan apa pun: panel sudah terlihat, tampilkan dulu indikator loading.
    expect(find.byType(BottomSheet), findsOneWidget);
    expect(find.text('Memuat episode…'), findsOneWidget);

    // Setelah episode kembali, tambahkan kembali di panel yang sama, tidak perlu menutup dan membuka ulang.
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsOneWidget);
    expect(find.text('Memuat episode…'), findsNothing);
    expect(find.byType(GridView), findsOneWidget);
  });
}
