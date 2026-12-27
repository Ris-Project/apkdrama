import 'package:apexduanju/app_state/tv_prefs.dart';
import 'package:apexduanju/screens/webdav_sync_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Di Android TV fokus ke text field tidak otomatis memunculkan keyboard sistem (pemanggilan implisit Flutter tertahan,
/// issue #135 sudah diverifikasi STRATEGY di halaman pencarian), akun / sandi aplikasi halaman WebDAV
/// Input dan sejenisnya wajib memanggil keyboard native secara paksa di mode remote, kalau tidak remote sama sekali tidak bisa mengisi
/// （issue #166）。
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

  Future<void> pumpScreen(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(home: WebDavSyncScreen()),
      ),
    );
    await tester.pumpAndSettle();
  }

  // Alamat server ada di kotak input pertama di halaman, akun di kedua, dan kata sandi aplikasi di ketiga.
  Finder usernameField() => find.byType(TextField).at(1);
  Finder passwordField() => find.byType(TextField).at(2);

  testWidgets('Mode remote: mengetuk input akun memanggil keyboard sistem secara paksa', (WidgetTester tester) async {
    tvControlModeNotifier.value = true;
    await pumpScreen(tester);

    await tester.tap(usernameField());
    await tester.pump();
    await tester.pump();

    expect(calls, contains('showKeyboard'));
  });

  testWidgets('Mode remote: mengetuk input sandi aplikasi memanggil keyboard sistem secara paksa', (
    WidgetTester tester,
  ) async {
    tvControlModeNotifier.value = true;
    await pumpScreen(tester);

    await tester.tap(passwordField());
    await tester.pump();
    await tester.pump();

    expect(calls, contains('showKeyboard'));
  });

  testWidgets('Mode remote: saat sudah fokus, tekan tombol OK memanggil ulang keyboard sistem', (
    WidgetTester tester,
  ) async {
    tvControlModeNotifier.value = true;
    await pumpScreen(tester);

    // Fokuskan dulu kotak akun (langkah ini tidak dihitung), baru tekan tombol konfirmasi remote.
    await tester.tap(usernameField());
    await tester.pumpAndSettle();
    calls.clear();

    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();

    expect(calls, contains('showKeyboard'));
  });

  testWidgets('Mode non-remote: mengetuk input tidak memanggil keyboard sistem', (WidgetTester tester) async {
    tvControlModeNotifier.value = false;
    await pumpScreen(tester);

    await tester.tap(usernameField());
    await tester.pumpAndSettle();

    expect(calls, isNot(contains('showKeyboard')));
  });
}
