import 'package:apexduanju/app_state/profile.dart';
import 'package:apexduanju/app_state/tv_prefs.dart';
import 'package:apexduanju/data/repository/mock_repositories.dart';
import 'package:apexduanju/providers/data_providers.dart';
import 'package:apexduanju/screens/profile_screen.dart';
import 'package:apexduanju/services/dlna/dlna_manual.dart';
import 'package:apexduanju/theme/app_theme.dart';
import 'package:apexduanju/widgets/cast_manual_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Di mode remote TV, input dua popup "tambah TV manual" dan "edit nickname" sebelumnya telanjang
/// TextField: saat baru fokus keyboard tidak muncul, tombol OK juga tak merespons (akar sama dengan issue #166).
/// Saat membuka popup (autofocus mendapat fokus) sudah harus memanggil IM sistem secara paksa; mode non-remote tidak memanggil.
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

  Future<void> pumpManualDialog(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: ManualDeviceDialog(
          probe: ManualDeviceProbe(fetch: (_) async => null),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  Future<void> pumpProfileAndOpenNicknameSheet(
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          catalogRepositoryProvider.overrideWithValue(
            MockCatalogRepository(),
          ),
          playbackRepositoryProvider.overrideWithValue(
            MockPlaybackRepository(),
          ),
          rankRepositoryProvider.overrideWithValue(MockRankRepository()),
        ],
        child: MaterialApp(
          theme: AppTheme.light,
          darkTheme: AppTheme.dark,
          home: Scaffold(
            body: ProfileScreen(
              onOpenFollowing: (_) {},
              onOpenCategory: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();

    await tester.tap(find.text(profileNotifier.value.nickname));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();
  }

  testWidgets('Mode remote: popup tambah TV manual langsung memanggil keyboard sistem saat terbuka', (
    WidgetTester tester,
  ) async {
    tvControlModeNotifier.value = true;

    await pumpManualDialog(tester);

    expect(find.byType(TextField), findsOneWidget);
    expect(calls, contains('showKeyboard'));
  });

  testWidgets('Mode remote: popup edit nickname langsung memanggil keyboard sistem saat terbuka', (
    WidgetTester tester,
  ) async {
    tvControlModeNotifier.value = true;

    await pumpProfileAndOpenNicknameSheet(tester);

    expect(find.byType(TextField), findsOneWidget);
    expect(calls, contains('showKeyboard'));
  });

  testWidgets('Mode remote: saat sudah fokus, tekan tombol OK memanggil ulang keyboard sistem', (
    WidgetTester tester,
  ) async {
    tvControlModeNotifier.value = true;
    await pumpManualDialog(tester);
    calls.clear();

    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();

    expect(calls, contains('showKeyboard'));
  });

  testWidgets('Mode non-remote: popup terbuka tidak memanggil keyboard sistem', (
    WidgetTester tester,
  ) async {
    tvControlModeNotifier.value = false;

    await pumpManualDialog(tester);

    expect(calls, isNot(contains('showKeyboard')));
  });
}
