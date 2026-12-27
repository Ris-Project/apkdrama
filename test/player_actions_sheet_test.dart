import 'package:apexduanju/app_state/playback_prefs.dart';
import 'package:apexduanju/theme/app_theme.dart';
import 'package:apexduanju/widgets/player_actions_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    portraitControlsModeNotifier.value = kDefaultPortraitControlsMode;
  });

  Future<void> pumpSheet(
    WidgetTester tester, {
    required bool showPortraitControls,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: Scaffold(
          body: PlayerActionsSheet(
            autoPlay: true,
            onAutoPlayChanged: (_) {},
            volume: 0.8,
            muted: false,
            onVolumeChanged: (_) {},
            qualityLabel: '',
            onQuality: () {},
            onDanmakuSettings: () {},
            downloadLabel: 'Unduh Episode Ini',
            downloadDone: false,
            showPortraitControls: showPortraitControls,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('Panel setelan halaman putar bisa mengganti tiga tingkat control bar potret', (WidgetTester tester) async {
    await pumpSheet(tester, showPortraitControls: true);

    expect(find.text('Bilah kontrol portrait'), findsOneWidget);
    expect(find.text('Muncul saat ketuk, tanpa jeda'), findsOneWidget);

    await tester.tap(find.text('Bilah kontrol portrait'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Selalu tampil'));
    await tester.pumpAndSettle();

    expect(
      portraitControlsModeNotifier.value,
      PortraitControlsMode.alwaysVisible,
    );
    // Saat lapisan pilihan ditutup, kembali ke popup lapisan dasar, nilai sinkron ke gear baru.
    expect(find.text('Selalu tampil'), findsOneWidget);
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('playback.portraitControls.v1'), 'alwaysVisible');
  });

  testWidgets('Non-potret tidak menampilkan baris control bar potret', (WidgetTester tester) async {
    await pumpSheet(tester, showPortraitControls: false);

    expect(find.text('Bilah kontrol portrait'), findsNothing);
  });
}
