import 'package:apexduanju/theme/app_theme.dart';
import 'package:apexduanju/widgets/update_channel_guide.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// TV 1080p (fisik 1920×1080, dpr 2.0) tinggi logisnya hanya 540,
/// Isi popup panduan kanal overflow 25px pada tinggi ini, tombol "Nanti saja" di bawah tertutup.
void main() {
  testWidgets('Panduan jendela lebar pada ukuran logis 960×540 tidak overflow dan tombol bawah terlihat', (tester) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Builder(
          builder: (BuildContext context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => showUpdateChannelGuide(context),
                child: const Text('打开引导'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('打开引导'));
    await tester.pumpAndSettle();

    // Tidak ada overflow exception RenderFlex.
    expect(tester.takeException(), isNull);

    // Tombol "Nanti Saja" harus seluruhnya berada di dalam viewport logis 540 tinggi (tidak perlu scroll untuk terlihat).
    final Finder postpone = find.byKey(
      const ValueKey<String>('channel-guide-postpone'),
    );
    expect(postpone, findsOneWidget);
    final Rect rect = tester.getRect(postpone);
    expect(rect.bottom, lessThanOrEqualTo(540));
    expect(find.text('Kapan pun bisa diganti di Pengaturan → Saluran Pembaruan'), findsOneWidget);
    final Rect hintRect = tester.getRect(
      find.text('Kapan pun bisa diganti di Pengaturan → Saluran Pembaruan'),
    );
    expect(hintRect.bottom, lessThanOrEqualTo(540));
  });
}
