import 'package:apexduanju/app_state/danmaku_prefs.dart';
import 'package:apexduanju/widgets/danmaku_settings_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('Panel danmaku desktop tersusun horizontal rapat dan tidak overflow', (WidgetTester tester) async {
    danmakuSettingsNotifier.value = const DanmakuSettings();
    await tester.binding.setSurfaceSize(const Size(800, 600));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: Center(child: DanmakuSettingsPanel())),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);

    // Ukuran font dan kecepatan pemutaran disusun secara horizontal: tingkat kecepatan berdekatan di baris yang sama.
    expect(
      tester.getCenter(find.text('11')).dy,
      tester.getCenter(find.text('13')).dy,
    );
    expect(
      tester.getCenter(find.text('Sangat Lambat')).dy,
      tester.getCenter(find.text('Lambat')).dy,
    );
    // Posisi muncul tiga kotak juga disusun secara horizontal.
    expect(
      tester.getCenter(find.text('Atas')).dy,
      tester.getCenter(find.text('Bawah')).dy,
    );

    // Panel tidak boleh mengisi seluruh viewport (implementasi lama setiap level menempati satu baris, tinggi konten mendekati 700).
    // Shell Dialog akan memenuhi ruang yang tersedia, diukur area konten sebenarnya.
    final Size content = tester.getSize(find.byType(SingleChildScrollView));
    expect(content.height, lessThan(620));
    expect(content.width, lessThanOrEqualTo(440));
  });
}
