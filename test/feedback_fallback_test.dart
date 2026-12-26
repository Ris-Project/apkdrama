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

  test('summarizeNetwork 汇总代理环境与逐主机探活结果', () async {
    final String summary = await summarizeNetwork(
      prober: (String host) async => '$host dns=ok(2),https=404',
    );

    expect(summary, contains('proxy_env: http_proxy='));
    expect(summary, contains('$sdkApiHost dns=ok(2),https=404'));
    expect(summary, contains('sign.sxuan.top dns=ok(2),https=404'));
  });

  test('summarizeNetwork 探针抛错时降级为失败行', () async {
    final String summary = await summarizeNetwork(
      prober: (String host) async => throw StateError('boom'),
    );

    expect(summary, contains('$sdkApiHost probe=fail(StateError)'));
  });

  testWidgets('带回退原因打开反馈页时显示一键反馈卡片', (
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

  testWidgets('普通入口打开反馈页不显示回退卡片', (WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(theme: AppTheme.light, home: const FeedbackScreen()),
    );
    await tester.pump();

    expect(find.text('Data nyata gagal diambil, beralih ke data demo'), findsNothing);
  });
}
