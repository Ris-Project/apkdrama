import 'package:apexduanju/screens/feedback_screen.dart';
import 'package:apexduanju/services/net_diagnostics.dart';
import 'package:apexduanju/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  test('summarizeNetwork merangkum lingkungan proxy dan hasil probe per host', () async {
    final String summary = await summarizeNetwork(
      prober: (String host) async => '$host dns=ok(2),https=404',
    );

    expect(summary, contains('proxy_env: http_proxy='));
    expect(summary, contains('$sdkApiHost dns=ok(2),https=404'));
    expect(summary, contains('sign.sxuan.top dns=ok(2),https=404'));
  });

  test('summarizeNetwork saat probe melempar error degradasi jadi baris gagal', () async {
    final String summary = await summarizeNetwork(
      prober: (String host) async => throw StateError('boom'),
    );

    expect(summary, contains('$sdkApiHost probe=fail(StateError)'));
  });

  testWidgets('Membuka halaman masukan dengan alasan fallback menampilkan kartu masukan sekali klik', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: const FeedbackScreen(fallbackReason: 'Jaringan bermasalah, periksa koneksi lalu coba lagi'),
      ),
    );
    await tester.pump();

    expect(find.text('Data nyata gagal diambil, beralih ke data demo'), findsOneWidget);
    expect(find.text('Laporkan masalah ini (GitHub Issue)'), findsOneWidget);
    expect(find.textContaining('Jaringan bermasalah, periksa koneksi lalu coba lagi'), findsOneWidget);
  });

  testWidgets('Pintu masuk biasa membuka halaman masukan tanpa kartu fallback', (WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(theme: AppTheme.light, home: const FeedbackScreen()),
    );
    await tester.pump();

    expect(find.text('Data nyata gagal diambil, beralih ke data demo'), findsNothing);
  });
}
