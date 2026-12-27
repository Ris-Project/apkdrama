import 'package:apexduanju/app_state/boss_key_prefs.dart';
import 'package:apexduanju/screens/playback_settings_screen.dart';
import 'package:apexduanju/theme/app_theme.dart';
import 'package:apexduanju/widgets/setting_tile.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Finder _switchFor(String title) => find.descendant(
  of: find.widgetWithText(SettingTile, title),
  matching: find.byType(Switch),
);

Future<void> _runDesktopSettingsTest(WidgetTester tester) async {
  tester.view.physicalSize = const Size(800, 600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    MaterialApp(theme: AppTheme.light, home: const PlaybackSettingsScreen()),
  );
  await tester.pumpAndSettle();

  expect(find.text('Tombol Boss'), findsWidgets);
  await tester.ensureVisible(_switchFor('Tombol Boss'));
  await tester.pumpAndSettle();
  await tester.tap(_switchFor('Tombol Boss'));
  await tester.pumpAndSettle();
  expect(bossKeyEnabledNotifier.value, isFalse);

  await tester.ensureVisible(_switchFor('Jeda otomatis saat disembunyikan'));
  await tester.pumpAndSettle();
  await tester.tap(_switchFor('Jeda otomatis saat disembunyikan'));
  await tester.pumpAndSettle();
  expect(bossAutoStopNotifier.value, isFalse);

  final SharedPreferences prefs = await SharedPreferences.getInstance();
  expect(prefs.getBool('bossKey.enabled.v1'), isFalse);
  expect(prefs.getBool('bossKey.autoStop.v1'), isFalse);
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    bossKeyEnabledNotifier.value = true;
    bossAutoStopNotifier.value = true;
    bossKeyComboNotifier.value = BossKeyCombo.defaultCombo;
  });

  tearDown(() {
    bossKeyEnabledNotifier.value = true;
    bossAutoStopNotifier.value = true;
    bossKeyComboNotifier.value = BossKeyCombo.defaultCombo;
  });

  testWidgets('Di desktop boss key dan toggle auto pause bisa diganti dan tersimpan', (WidgetTester tester) async {
    // pemeriksaan invarian foundation sebelum addTearDown, harus direset di dalam tubuh kasus uji.
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    try {
      await _runDesktopSettingsTest(tester);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('Popup penangkap kombinasi memilih kombinasi baru dan tersimpan', (WidgetTester tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    try {
      tester.view.physicalSize = const Size(800, 600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: const PlaybackSettingsScreen(),
        ),
      );
      await tester.pumpAndSettle();

      // Kombinasi default ditampilkan di bar kombinasi.
      expect(find.text('Ctrl+Alt+B'), findsOneWidget);

      await tester.ensureVisible(find.text('Kombinasi tombol'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Kombinasi tombol'));
      await tester.pumpAndSettle();
      expect(find.text('Atur Kombinasi Tombol Boss'), findsOneWidget);

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.keyK);
      await tester.pump();
      expect(find.text('Ctrl+Alt+K'), findsWidgets);

      await tester.tap(find.text('Pakai Kombinasi Ini'));
      await tester.pumpAndSettle();
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyK);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);

      expect(bossKeyComboNotifier.value.label, 'Ctrl+Alt+K');
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      expect(
        BossKeyCombo.tryParse(prefs.getString('bossKey.combo.v1'))?.label,
        'Ctrl+Alt+K',
      );
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('Platform non-desktop tidak menampilkan seksi boss key', (WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(theme: AppTheme.light, home: const PlaybackSettingsScreen()),
    );
    await tester.pumpAndSettle();

    expect(find.text('Tombol Boss'), findsNothing);
    expect(find.text('Jeda otomatis saat disembunyikan'), findsNothing);
  });
}
