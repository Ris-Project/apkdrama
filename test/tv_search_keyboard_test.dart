import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:apexduanju/app_state/tv_prefs.dart';
import 'package:apexduanju/data/repository/mock_repositories.dart';
import 'package:apexduanju/providers/data_providers.dart';
import 'package:apexduanju/screens/search_screen.dart';
import 'package:apexduanju/theme/app_theme.dart';
import 'package:apexduanju/widgets/app_pill_button.dart';

void main() {
  const MethodChannel channel = MethodChannel('apexduanju/device');
  final List<String> calls = <String>[];

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    calls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (MethodCall call) async {
          calls.add(call.method);
          return true;
        });
  });

  tearDown(() {
    tvControlModeNotifier.value = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  Future<void> pumpSearch(WidgetTester tester) async {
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
          theme: AppTheme.dark,
          home: const SearchScreen(),
        ),
      ),
    );
    //autofocus membutuhkan satu frame untuk fokus dan satu lagi untuk panggilan pasca-frame; sekaligus majukan timer mock untuk pencarian populer dengan penundaan.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
  }

  testWidgets('Masuk halaman pencarian mode remote menampilkan keyboard dalam aplikasi tanpa text field', (
    WidgetTester tester,
  ) async {
    tvControlModeNotifier.value = true;

    await pumpSearch(tester);

    expect(find.byType(TextField), findsNothing);
    expect(find.text('A'), findsOneWidget);
    expect(find.text('Z'), findsOneWidget);
    expect(find.text('Hapus'), findsOneWidget);
    expect(find.widgetWithText(AppPillButton, 'Cari'), findsOneWidget);
    // Tata letak keyboard dalam aplikasi tidak lagi memakai sistem input method untuk dipaksakan muncul.
    expect(calls, isNot(contains('showKeyboard')));
  });

  testWidgets('Menekan tombol huruf merangkai pinyin dan menghapus karakter terakhir', (
    WidgetTester tester,
  ) async {
    tvControlModeNotifier.value = true;
    await pumpSearch(tester);

    await tester.tap(find.text('A'));
    await tester.pump();
    await tester.tap(find.text('B'));
    await tester.pump();
    expect(find.text('ab'), findsOneWidget);

    await tester.tap(find.text('Hapus'));
    await tester.pump();
    expect(find.text('ab'), findsNothing);
    expect(find.text('a'), findsOneWidget);
  });

  testWidgets('Setelah merangkai pinyin muncul saran Tionghoa di kanan, memilih kandidat mengirim pencarian', (
    WidgetTester tester,
  ) async {
    tvControlModeNotifier.value = true;
    await pumpSearch(tester);

    await tester.tap(find.text('A'));
    await tester.pump();
    await tester.tap(find.text('B'));
    await tester.pump();
    // debounce 350ms sebelum hasil saran muncul (mock menampilkan prefix sebelumnya).
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(find.text('ab Drama'), findsOneWidget);

    await tester.tap(find.text('ab Drama'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
    expect(find.textContaining('"ab Drama"'), findsWidgets);
  });

  testWidgets('Tombol pencarian keyboard hanya memindahkan fokus ke kandidat pertama, tidak langsung mencari', (
    WidgetTester tester,
  ) async {
    tvControlModeNotifier.value = true;
    await pumpSearch(tester);

    await tester.tap(find.text('A'));
    await tester.pump();
    await tester.tap(find.text('B'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(AppPillButton, 'Cari'));
    await tester.pump();

    // Fokus pada kata kandidat pertama, dan belum mengirimkan pencarian (judul tidak muncul di state hasil).
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      'search.suggest.first',
    );
    expect(find.textContaining('"ab Drama"'), findsNothing);
  });

  testWidgets('Masuk halaman pencarian mode non-remote tidak memanggil keyboard sistem', (
    WidgetTester tester,
  ) async {
    tvControlModeNotifier.value = false;

    await pumpSearch(tester);

    expect(calls, isNot(contains('showKeyboard')));
  });
}
