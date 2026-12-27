import 'package:apexduanju/data/mock_data.dart';
import 'package:apexduanju/data/repository/mock_repositories.dart';
import 'package:apexduanju/providers/data_providers.dart';
import 'package:apexduanju/screens/drama_detail_screen.dart';
import 'package:apexduanju/theme/app_colors.dart';
import 'package:apexduanju/theme/app_theme.dart';
import 'package:apexduanju/theme/detail_palette.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Halaman detail mengikuti tema terang/gelap global, tidak lagi terkunci gelap.
void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  Future<void> pumpDetail(WidgetTester tester, ThemeData theme) async {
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
          theme: theme,
          home: DramaDetailScreen(drama: mockHero),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
  }

  testWidgets('Tema terang: latar dan teks halaman detail memakai token terang, bukan dipaksa gelap', (WidgetTester tester) async {
    await pumpDetail(tester, AppTheme.light);
    final Scaffold scaffold = tester.widget<Scaffold>(
      find.byType(Scaffold).first,
    );
    expect(scaffold.backgroundColor, AppColors.light.page);
    expect(
      DetailPalette.of(tester.element(find.byType(Scaffold).first)).isDark,
      isFalse,
    );
  });

  testWidgets('Tema gelap: halaman detail mempertahankan gelap imersif', (WidgetTester tester) async {
    await pumpDetail(tester, AppTheme.dark);
    final Scaffold scaffold = tester.widget<Scaffold>(
      find.byType(Scaffold).first,
    );
    expect(scaffold.backgroundColor, AppTokens.detailBackground);
    expect(
      DetailPalette.of(tester.element(find.byType(Scaffold).first)).isDark,
      isTrue,
    );
  });
}
