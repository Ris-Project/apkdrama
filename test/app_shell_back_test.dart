import 'package:apexduanju/app.dart';
import 'package:apexduanju/data/repository/mock_repositories.dart';
import 'package:apexduanju/providers/data_providers.dart';
import 'package:apexduanju/screens/watch_feed_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// Dua set semantik tombol "kembali" sistem:
///
/// - Remote / keyboard-mouse (traditional): konvergen bertahap — area konten → navigasi → beranda → keluar;
/// - Ponsel layar sentuh: langsung diserahkan ke sistem, tidak boleh memindahkan fokus ke navigasi. Yang terakhir akan membuat
///   `WatchFeedScreen.active` menjadi false, nonton drama di-pause tanpa suara.
void main() {
  Future<void> pumpShell(WidgetTester tester) async {
    tester.view.physicalSize = const Size(390, 844);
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
    await tester.tap(find.text('Nonton'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<WatchFeedScreen>(find.byType(WatchFeedScreen)).active,
      isTrue,
    );
  }

  bool feedActive(WidgetTester tester) =>
      tester.widget<WatchFeedScreen>(find.byType(WatchFeedScreen)).active;

  /// setelah nonton drama menjadi aktif, akan mem-parse data mock (dengan delay sengaja). Di akhir hapus semua timer
  /// Jika sudah selesai, atau akan muncul 'A Timer is still pending' saat tes berakhir.
  Future<void> drainFeedTimers(WidgetTester tester) async {
    for (int i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    await tester.pumpAndSettle();
  }

  testWidgets('Ponsel sentuhan tekan kembali tidak memindahkan fokus ke navigasi, nonton drama tidak terputus', (
    WidgetTester tester,
  ) async {
    FocusManager.instance.highlightStrategy = FocusHighlightStrategy.alwaysTouch;
    addTearDown(() {
      FocusManager.instance.highlightStrategy =
          FocusHighlightStrategy.automatic;
    });
    await pumpShell(tester);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      isNot('nav2'),
      reason: 'Sentuhan kembali tidak boleh memindahkan fokus ke navigasi',
    );
    expect(feedActive(tester), isTrue, reason: 'Memindahkan fokus tidak boleh membuat nonton drama ter-pause');
    await drainFeedTimers(tester);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Remote tekan kembali tetap konvergen bertahap ke navigasi', (WidgetTester tester) async {
    FocusManager.instance.highlightStrategy =
        FocusHighlightStrategy.alwaysTraditional;
    addTearDown(() {
      FocusManager.instance.highlightStrategy =
          FocusHighlightStrategy.automatic;
    });
    await pumpShell(tester);

    final bool handled = await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    expect(handled, isTrue);
    expect(
      feedActive(tester),
      isFalse,
      reason: 'Remote kembali menarik fokus ke navigasi, feed ikut berhenti',
    );
    await drainFeedTimers(tester);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Fokus remote berhenti di navigasi lalu beralih ke sentuhan, nonton drama tidak boleh terus tertekan', (
    WidgetTester tester,
  ) async {
    FocusManager.instance.highlightStrategy =
        FocusHighlightStrategy.alwaysTraditional;
    addTearDown(() {
      FocusManager.instance.highlightStrategy =
          FocusHighlightStrategy.automatic;
    });
    await pumpShell(tester);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(feedActive(tester), isFalse, reason: 'Dengan remote, fokus sudah diterima navigasi');

    // Pengguna beralih ke sentuhan: fokus navigasi lama masih ada, tetapi seharusnya tidak terus berhenti untuk menonton drama.
    FocusManager.instance.highlightStrategy = FocusHighlightStrategy.alwaysTouch;
    await tester.pumpAndSettle();

    expect(
      feedActive(tester),
      isTrue,
      reason: 'Setelah mode input berganti wajib rebuild, tidak boleh memakai status pause mode sebelumnya',
    );
    await drainFeedTimers(tester);
    expect(tester.takeException(), isNull);
  });
}
