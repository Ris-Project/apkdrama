import 'package:apexduanju/app_state/tv_prefs.dart';
import 'package:apexduanju/data/repository/mock_repositories.dart';
import 'package:apexduanju/providers/data_providers.dart';
import 'package:apexduanju/screens/home_screen.dart';
import 'package:apexduanju/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Carousel beranda tidak cocok di TV: desktop sudah lama disembunyikan karena rasio jendela lebar timpang (dan tak ada slot konten
/// konten), tapi penilaian sembunyi hanya mengenali platform desktop, Android TV lolos, banner masih menguasai setengah layar
/// dan bertabrakan dengan pergerakan fokus tombol kiri-kanan remote. Di mode remote TV carousel sebaiknya disembunyikan.
void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  tearDown(() {
    tvControlModeNotifier.value = false;
  });

  Future<void> pumpHome(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 720);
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
          home: const Scaffold(body: HomeScreen()),
        ),
      ),
    );
    //penundaan buatan di mock repo perlu memajukan jam palsu secara eksplisit agar feed mendarat.
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
  }

  testWidgets('Mode remote TV menyembunyikan carousel beranda', (tester) async {
    tvControlModeNotifier.value = true;
    await pumpHome(tester);

    expect(find.byType(PageView), findsNothing);
  });

  // widget test berjalan di host desktop, Platform.isWindows selalu benar, cabang desktop sudah disembunyikan
  // aktifkan carousal. Untuk mode non-remote, hanya bisa menutupi 4 kombinasi dengan fungsi murni.
  group('homeCarouselVisible', () {
    test('Mobile dan non-mode-remote dipertahankan', () {
      expect(
        homeCarouselVisible(isDesktop: false, tvMode: false),
        isTrue,
      );
    });

    test('Mobile tapi mode remote disembunyikan', () {
      expect(
        homeCarouselVisible(isDesktop: false, tvMode: true),
        isFalse,
      );
    });

    test('Desktop menyembunyikan apapun mode remote atau tidak', () {
      expect(
        homeCarouselVisible(isDesktop: true, tvMode: false),
        isFalse,
      );
      expect(
        homeCarouselVisible(isDesktop: true, tvMode: true),
        isFalse,
      );
    });
  });
}
