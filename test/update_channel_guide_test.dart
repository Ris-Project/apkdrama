import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:apexduanju/app_state/update_channel_prefs.dart';
import 'package:apexduanju/data/repository/mock_repositories.dart';
import 'package:apexduanju/providers/data_providers.dart';
import 'package:apexduanju/screens/app_shell.dart';
import 'package:apexduanju/theme/app_theme.dart';
import 'package:apexduanju/widgets/update_channel_guide.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    updateChannelNotifier.value = UpdateChannel.prerelease;
    updateChannelChosenNotifier.value = false;
    PackageInfo.setMockInitialValues(
      appName: 'ApexDrama',
      packageName: 'com.example.apexdrama',
      version: '1.10.0',
      buildNumber: '1100',
      buildSignature: '',
    );
  });

  Future<void> pumpGuide(
    WidgetTester tester, {
    required ValueChanged<UpdateChannel> onConfirm,
    required VoidCallback onPostpone,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: UpdateChannelGuide(
            onConfirm: onConfirm,
            onPostpone: onPostpone,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('Default memilih pra-rilis, teks tombol utama dan hasil konfirmasi benar', (tester) async {
    UpdateChannel? confirmed;
    var postponed = false;
    await pumpGuide(
      tester,
      onConfirm: (UpdateChannel c) => confirmed = c,
      onPostpone: () => postponed = true,
    );
    expect(find.text('Tetap di Saluran Pra-rilis'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey<String>('channel-guide-confirm')));
    await tester.pumpAndSettle();
    expect(confirmed, UpdateChannel.prerelease);
    expect(postponed, isFalse);
  });

  testWidgets('Setelah ketuk kartu stabil teks tombol utama berganti menjadi ganti ke kanal stabil', (tester) async {
    UpdateChannel? confirmed;
    await pumpGuide(
      tester,
      onConfirm: (UpdateChannel c) => confirmed = c,
      onPostpone: () {},
    );
    await tester.tap(
      find.byKey(const ValueKey<String>('channel-card-stable')),
    );
    await tester.pumpAndSettle();
    expect(find.text('Ganti ke Saluran Stabil'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey<String>('channel-guide-confirm')));
    await tester.pumpAndSettle();
    expect(confirmed, UpdateChannel.stable);
  });

  testWidgets('Ketuk "Nanti saja" menjalankan callback penundaan', (tester) async {
    var postponed = false;
    await pumpGuide(
      tester,
      onConfirm: (_) {},
      onPostpone: () => postponed = true,
    );
    await tester.tap(
      find.byKey(const ValueKey<String>('channel-guide-postpone')),
    );
    await tester.pumpAndSettle();
    expect(postponed, isTrue);
  });

  Future<void> pumpShell(WidgetTester tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          catalogRepositoryProvider.overrideWithValue(MockCatalogRepository()),
          playbackRepositoryProvider.overrideWithValue(MockPlaybackRepository()),
          rankRepositoryProvider.overrideWithValue(MockRankRepository()),
        ],
        child: MaterialApp(
          theme: AppTheme.light,
          darkTheme: AppTheme.dark,
          home: const AppShell(),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('Shell: belum pernah memilih kanal dan belum menunda, panduan muncul setelah frame pertama', (tester) async {
    await loadUpdateChannel();
    await pumpShell(tester);
    expect(find.textContaining('Selangkah lebih cepat'), findsOneWidget);
  });

  /// Pemeriksaan pembaruan yang diinisiasi oleh shell memiliki timer backoff retry, di akhir tes majukan jam palsu agar berjalan,
  /// Hindari kegagalan invarian 'Timer is still pending'.
  Future<void> flushTimers(WidgetTester tester) async {
    for (int i = 0; i < 3; i++) {
      await tester.pump(const Duration(seconds: 10));
    }
    await tester.pumpAndSettle();
  }

  testWidgets('Shell: setelah "Nanti saja" versi sama tidak dimunculkan lagi', (tester) async {
    await loadUpdateChannel();
    await pumpShell(tester);
    expect(find.textContaining('Selangkah lebih cepat'), findsOneWidget);
    await tester.tap(
      find.byKey(const ValueKey<String>('channel-guide-postpone')),
    );
    await tester.pumpAndSettle();
    expect(guidePostponedVersion, '1.10.0');
    // Rebuild shell dalam sesi yang sama untuk mensimulasi restart: versi yang sama tidak boleh muncul lagi.
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
    await pumpShell(tester);
    expect(find.textContaining('Selangkah lebih cepat'), findsNothing);
    await flushTimers(tester);
  });

  testWidgets('Shell: sudah pernah memilih kanal, panduan tidak muncul', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'update.channel.v1': 'stable',
    });
    await loadUpdateChannel();
    await pumpShell(tester);
    expect(find.textContaining('Selangkah lebih cepat'), findsNothing);
    await flushTimers(tester);
  });
}
