import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:apexduanju/theme/app_theme.dart';
import 'package:apexduanju/widgets/setting_tile.dart';

/// Regresi: baris bernilai "nilai + panah" wajib menempel ke tepi kanan kartu.
/// Pernah karena judul Expanded dan nilai Flexible sama-sama flex:1 membagi dua sisa lebar,
/// Nilai dan panah terdorong ke tengah kartu (di jendela lebar Windows tampak sebagai satu kolom terpisah di tengah).
void main() {
  /// pump a card of specified width, returns (card rectangle, arrow rectangle).
  Future<(Rect, Rect)> pumpTile(
    WidgetTester tester, {
    required double cardWidth,
    required String title,
    String? value,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: cardWidth,
              child: Material(
                key: const ValueKey<String>('card'),
                child: SettingTile(
                  icon: Icons.hd_outlined,
                  title: title,
                  value: value,
                  onTap: () {},
                ),
              ),
            ),
          ),
        ),
      ),
    );
    return (
      tester.getRect(find.byKey(const ValueKey<String>('card'))),
      tester.getRect(find.byIcon(Icons.chevron_right_rounded)),
    );
  }

  testWidgets('Jendela lebar desktop: panah baris nilai menempel kanan, tidak jatuh di tengah kartu', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(1000, 400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final (Rect card, Rect chevron) = await pumpTile(
      tester,
      cardWidth: 960,
      title: '清晰度选择',
      value: '1080P',
    );

    expect(card.width, 960);
    expect(card.right - chevron.right, 16, reason: 'Panah harus menempel padding kartu');
    expect(chevron.right, greaterThan(card.center.dx), reason: 'Tidak boleh jatuh di tengah');
  });

  testWidgets('Layar sempit: nilai panjang terpotong, bukan overflow atau menghimpit judul', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final (Rect card, Rect chevron) = await pumpTile(
      tester,
      cardWidth: 288,
      title: 'Situs Resmi Aplikasi',
      value: 'apexdrama.sxapex.com',
    );

    expect(tester.takeException(), isNull);
    expect(card.right - chevron.right, 16);
    expect(find.text('Situs Resmi Aplikasi'), findsOneWidget);
  });

  testWidgets('Baris tanpa nilai dan baris bernilai panah di tepi kanan yang sama', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1000, 400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final (_, Rect withValue) = await pumpTile(
      tester,
      cardWidth: 960,
      title: 'Periksa Pembaruan',
      value: 'v1.6.1',
    );
    final (_, Rect withoutValue) = await pumpTile(
      tester,
      cardWidth: 960,
      title: 'Setelan Privasi',
    );

    expect(withValue.right, withoutValue.right);
  });
}
