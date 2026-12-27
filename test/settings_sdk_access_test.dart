import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:apexduanju/app_state/profile.dart';
import 'package:apexduanju/providers/data_providers.dart';
import 'package:apexduanju/screens/settings_screen.dart';
import 'package:apexduanju/theme/app_theme.dart';

/// Syarat tampil pintu masuk debug SDK: nickname "Shangxuan" dan build ini membawa bridge SDK.
/// Linux dan platform lain memakai set kriteria yang sama (dulu langsung disembunyikan menurut Platform.isLinux).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    PackageInfo.setMockInitialValues(
      appName: 'ApexDrama',
      packageName: 'com.apexdrama.app',
      version: '1.8.0',
      buildNumber: '180',
      buildSignature: '',
    );
  });

  tearDown(() {
    profileNotifier.value = const UserProfile(nickname: 'Sahabat Drama', userId: '');
  });

  Future<void> pumpSettings(
    WidgetTester tester, {
    required bool sdkAvailable,
    required String nickname,
  }) async {
    profileNotifier.value = UserProfile(nickname: nickname, userId: '00000001');
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          dataModeProvider.overrideWith(
            () => DataModeNotifier(sdkAvailable: sdkAvailable),
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.light,
          home: const SettingsScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> runOnLinux(
    WidgetTester tester,
    Future<void> Function() body,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    try {
      await body();
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  }

  testWidgets('Di Linux saat ada bridge SDK, nickname debug bisa melihat pintu masuk debug SDK', (WidgetTester tester) async {
    await runOnLinux(tester, () async {
      await pumpSettings(tester, sdkAvailable: true, nickname: 'Shangxuan');
      expect(find.text('Debug SDK'), findsOneWidget);
    });
  });

  testWidgets('Build tanpa bridge SDK walau nickname cocok tidak menampilkan pintu masuk debug', (WidgetTester tester) async {
    await runOnLinux(tester, () async {
      await pumpSettings(tester, sdkAvailable: false, nickname: 'Shangxuan');
      expect(find.text('Debug SDK'), findsNothing);
    });
  });

  testWidgets('Nickname tidak cocok tetap menyembunyikan pintu masuk debug', (WidgetTester tester) async {
    await runOnLinux(tester, () async {
      await pumpSettings(tester, sdkAvailable: true, nickname: 'Sahabat Drama');
      expect(find.text('Debug SDK'), findsNothing);
    });
  });
}
