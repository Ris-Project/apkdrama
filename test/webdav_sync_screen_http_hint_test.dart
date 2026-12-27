import 'package:apexduanju/screens/webdav_sync_screen.dart';
import 'package:apexduanju/services/webdav_transport.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Saat alamat server menunjuk ke luar LAN namun memakai HTTP plaintext, peringatan risiko permanen di bawah input.
void main() {
  Future<void> pumpScreen(WidgetTester tester, String serverUrl) async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'webdav.server.v1': serverUrl,
    });
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(home: const WebDavSyncScreen()),
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder hint() => find.text(plaintextHttpWarning('http://dav.example.com')!);

  testWidgets('Alamat plaintext publik yang tersimpan: masuk halaman langsung terlihat peringatannya', (WidgetTester tester) async {
    await pumpScreen(tester, 'http://dav.example.com/dav/');
    expect(hint(), findsOneWidget);
  });

  testWidgets('Alamat plaintext LAN tidak memberi peringatan', (WidgetTester tester) async {
    await pumpScreen(tester, 'http://192.168.1.10:5005/dav');
    expect(hint(), findsNothing);
  });

  testWidgets('Mengubah alamat menjadi HTTP plaintext publik, peringatan langsung muncul; kembali ke https hilang', (
    WidgetTester tester,
  ) async {
    await pumpScreen(tester, 'https://dav.jianguoyun.com/dav/');
    expect(hint(), findsNothing);

    // Alamat server adalah input pertama di halaman.
    final Finder serverField = find.byType(TextField).first;
    await tester.enterText(serverField, 'http://nas.example.com/dav');
    await tester.pumpAndSettle();
    expect(hint(), findsOneWidget);

    await tester.enterText(serverField, 'https://nas.example.com/dav');
    await tester.pumpAndSettle();
    expect(hint(), findsNothing);
  });
}
