import 'package:apexduanju/app_state/playback_prefs.dart';
import 'package:apexduanju/screens/playback_settings_screen.dart';
import 'package:apexduanju/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    surfaceTextureCompatNotifier.value = false;
  });

  Future<bool> alwaysKnownDevice() async => true;
  Future<bool> neverKnownDevice() async => false;

  test('Belum pernah memilih dan mengenai perangkat bermasalah otomatis aktif dan tersimpan', () async {
    await loadPlaybackPrefs();
    expect(surfaceTextureCompatNotifier.value, isFalse);

    await autoEnableSurfaceTextureCompatIfNeeded(
      knownDeviceDetector: alwaysKnownDevice,
    );

    expect(surfaceTextureCompatNotifier.value, isTrue);
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('playback.surfaceTextureCompat.v1'), isTrue);
  });

  test('Tidak mengenai perangkat bermasalah tidak auto-enable', () async {
    await loadPlaybackPrefs();

    await autoEnableSurfaceTextureCompatIfNeeded(
      knownDeviceDetector: neverKnownDevice,
    );

    expect(surfaceTextureCompatNotifier.value, isFalse);
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('playback.surfaceTextureCompat.v1'), isNull);
  });

  test('Setelah pengguna mematikan manual, deteksi otomatis tidak lagi menimpa', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'playback.surfaceTextureCompat.v1': false,
    });
    await loadPlaybackPrefs();

    await autoEnableSurfaceTextureCompatIfNeeded(
      knownDeviceDetector: alwaysKnownDevice,
    );

    expect(surfaceTextureCompatNotifier.value, isFalse);
  });

  test('Nilai kotor fallback ke default dan tidak dihitung pernah memilih, tetap bisa auto-enable oleh deteksi', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'playback.surfaceTextureCompat.v1': 'yes',
    });
    await loadPlaybackPrefs();
    expect(surfaceTextureCompatNotifier.value, isFalse);

    await autoEnableSurfaceTextureCompatIfNeeded(
      knownDeviceDetector: alwaysKnownDevice,
    );

    expect(surfaceTextureCompatNotifier.value, isTrue);
  });

  testWidgets('Output kompatibel bisa diaktifkan manual di setelan pemutar dan tersimpan', (
    WidgetTester tester,
  ) async {
    await loadPlaybackPrefs();
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: const PlaybackSettingsScreen(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Output video kompatibel'), findsOneWidget);
    final Finder tileSwitch = find.descendant(
      of: find.ancestor(
        of: find.text('Output video kompatibel'),
        matching: find.byType(Row),
      ),
      matching: find.byType(Switch),
    );
    await tester.tap(tileSwitch);
    await tester.pumpAndSettle();

    expect(surfaceTextureCompatNotifier.value, isTrue);
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('playback.surfaceTextureCompat.v1'), isTrue);
  });
}
