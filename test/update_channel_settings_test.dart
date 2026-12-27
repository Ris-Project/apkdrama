import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:apexduanju/app_state/update_channel_prefs.dart';
import 'package:apexduanju/data/repository/mock_repositories.dart';
import 'package:apexduanju/providers/data_providers.dart';
import 'package:apexduanju/screens/settings_screen.dart';
import 'package:apexduanju/theme/app_theme.dart';
import 'package:apexduanju/widgets/pill_segmented_control.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    updateChannelNotifier.value = UpdateChannel.prerelease;
    updateChannelChosenNotifier.value = false;
  });

  Future<void> pumpSettings(WidgetTester tester) async {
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
          theme: AppTheme.light,
          home: const SettingsScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder channelTile() => find.ancestor(
    of: find.text('Saluran Pembaruan'),
    matching: find.byType(InkWell),
  );

  Future<void> scrollToChannelTile(WidgetTester tester) async {
    await tester.scrollUntilVisible(
      find.text('Saluran Pembaruan'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
  }

  testWidgets('Kanal pembaruan berupa segmen kapsul, keduanya dalam satu baris, default memilih pra-rilis', (
    WidgetTester tester,
  ) async {
    await pumpSettings(tester);
    await scrollToChannelTile(tester);
    expect(find.text('Saluran Pembaruan'), findsOneWidget);
    final Finder control = find.descendant(
      of: channelTile(),
      matching: find.byType(PillSegmentedControl),
    );
    expect(control, findsOneWidget);
    final PillSegmentedControl widget =
        tester.widget<PillSegmentedControl>(control);
    expect(widget.labels, <String>['Stabil', 'Pra-rilis']);
    expect(widget.selectedIndex, 1);
    expect(
      find.descendant(
        of: channelTile(),
        matching: find.byIcon(Icons.chevron_right_rounded),
      ),
      findsNothing,
    );
  });

  testWidgets('Setelah ketuk segmen stabil notifier diperbarui dan tersimpan sebagai terpilih', (
    WidgetTester tester,
  ) async {
    await pumpSettings(tester);
    await scrollToChannelTile(tester);
    await tester.tap(
      find.descendant(of: channelTile(), matching: find.text('Stabil')),
    );
    await tester.pumpAndSettle();
    expect(updateChannelNotifier.value, UpdateChannel.stable);
    expect(updateChannelChosenNotifier.value, isTrue);
    final PillSegmentedControl widget = tester.widget<PillSegmentedControl>(
      find.descendant(
        of: channelTile(),
        matching: find.byType(PillSegmentedControl),
      ),
    );
    expect(widget.selectedIndex, 0);

    await tester.tap(
      find.descendant(of: channelTile(), matching: find.text('Pra-rilis')),
    );
    await tester.pumpAndSettle();
    expect(updateChannelNotifier.value, UpdateChannel.prerelease);
  });
}
