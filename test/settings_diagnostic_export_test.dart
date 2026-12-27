import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:apexduanju/screens/settings_screen.dart';
import 'package:apexduanju/theme/app_theme.dart';

/// Nilai balik / perilaku kanal share di-inject menurut masing-masing kasus.
const String _shareChannel = 'dev.fluttercommunity.plus/share';
const String _pathProviderChannel = 'plugins.flutter.io/path_provider';

/// Teks laporan: isi file yang dibagikan harus byte-per-byte konsisten dengannya.
const String _report = 'Log Diagnostik ApexDrama\nformat=1\napp_version=1.6.1+161\n';

Future<String> _fixedReport({
  required String appVersion,
  required String platform,
  required String osVersion,
}) async => _report;

TestDefaultBinaryMessenger get _messenger =>
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

void main() {
  final List<Object?> clipboardWrites = <Object?>[];
  final List<MethodCall> shareCalls = <MethodCall>[];
  late Directory tempDir;

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    // Versi tetap, nomor versi di header dan di sebelah kanan 'Tentang Kami' bisa diassert.
    PackageInfo.setMockInitialValues(
      appName: 'ApexDrama',
      packageName: 'com.apexdrama.app',
      version: '1.6.1',
      buildNumber: '161',
      buildSignature: '',
    );
    clipboardWrites.clear();
    shareCalls.clear();
    tempDir = await Directory.systemTemp.createTemp('apex_export_test');
    _messenger.setMockMethodCallHandler(SystemChannels.platform, (
      MethodCall call,
    ) async {
      if (call.method == 'Clipboard.setData') {
        clipboardWrites.add(call.arguments);
      }
      return null;
    });
    // Plugin berbagi akan menempatkan XFile.fromData ke direktori sementara, di sini diberikan direktori yang dapat diperiksa.
    _messenger.setMockMethodCallHandler(
      const MethodChannel(_pathProviderChannel),
      (MethodCall call) async => tempDir.path,
    );
  });

  tearDown(() async {
    _messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    _messenger.setMockMethodCallHandler(
      const MethodChannel(_pathProviderChannel),
      null,
    );
    _messenger.setMockMethodCallHandler(
      const MethodChannel(_shareChannel),
      null,
    );
    await tempDir.delete(recursive: true);
  });

  /// Masukkan laporan tetap, hindari pengujian antarmuka menyentuh direktori cache nyata.
  Future<List<Map<String, String>>> pumpSettings(
    WidgetTester tester, {
    DiagnosticReportBuilder? builder,
  }) async {
    final List<Map<String, String>> arguments = <Map<String, String>>[];
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: AppTheme.light,
          home: SettingsScreen(
            buildDiagnosticReport:
                builder ??
                ({
                  required String appVersion,
                  required String platform,
                  required String osVersion,
                }) async {
                  arguments.add(<String, String>{
                    'appVersion': appVersion,
                    'platform': platform,
                    'osVersion': osVersion,
                  });
                  return _report;
                },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return arguments;
  }

  Future<void> openExportDialog(WidgetTester tester) async {
    final Finder tile = find.text('Ekspor Log Diagnostik');
    await tester.scrollUntilVisible(
      tile,
      120,
      scrollable: find.byType(Scrollable),
    );
    await tester.pumpAndSettle();
    await tester.tap(tile);
    await tester.pumpAndSettle();
  }

  /// Plugin berbagi benar-benar akan menulis file sementara, future dart:io hanya selesai pada event loop yang sesungguhnya.
  /// Pada jam palsu, bergantian memberikan waktu nyata dan pump, menunggu panggilan channel berbagi selesai.
  Future<void> tapShareAndSettle(WidgetTester tester) async {
    await tester.tap(find.text('Bagikan File'));
    for (int i = 0; i < 30 && shareCalls.isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }
    await tester.pumpAndSettle();
  }

  testWidgets('export entry sits right before Tentang Kami and explains scope', (
    WidgetTester tester,
  ) async {
    await pumpSettings(tester);

    final Finder exportTile = find.text('Ekspor Log Diagnostik');
    final Finder aboutTile = find.text('Tentang Kami');
    expect(exportTile, findsOneWidget);
    expect(
      tester.getTopLeft(exportTile).dy,
      lessThan(tester.getTopLeft(aboutTile).dy),
    );

    await openExportDialog(tester);
    expect(find.text('Ekspor Log Diagnostik'), findsNWidgets(2)); // Baris + judul dialog
    expect(find.textContaining('hanya tercatat di perangkat'), findsOneWidget);
    expect(find.textContaining('tidak diunggah otomatis'), findsOneWidget);
    expect(find.textContaining('kamu yang putuskan'), findsOneWidget);
    expect(find.text('Salin Teks'), findsOneWidget);
    expect(find.text('Bagikan File'), findsOneWidget);
  });

  testWidgets('dialog survives a narrow screen with large text', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: AppTheme.light,
          builder: (BuildContext context, Widget? child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(1.3)),
            child: child!,
          ),
          home: SettingsScreen(buildDiagnosticReport: _fixedReport),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await openExportDialog(tester);

    expect(tester.takeException(), isNull);
    expect(find.text('Salin Teks'), findsOneWidget);
    expect(find.text('Bagikan File'), findsOneWidget);
  });

  testWidgets('copy puts the report on the clipboard', (
    WidgetTester tester,
  ) async {
    final List<Map<String, String>> arguments = await pumpSettings(tester);
    await openExportDialog(tester);

    await tester.tap(find.text('Salin Teks'));
    await tester.pumpAndSettle();

    expect(clipboardWrites, <Object?>[
      <String, Object?>{'text': _report},
    ]);
    expect(find.text('Log diagnostik sudah disalin, langsung tempel & kirim'), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);

    // Versi diambil dari informasi build: nomor versi + nomor build, sesuai dengan produk release.
    expect(arguments.single['appVersion'], '1.6.1+161');
    expect(arguments.single['platform'], isNotEmpty);
    expect(arguments.single['osVersion'], isNotEmpty);
  });

  testWidgets('share sends a UTF-8 .txt file anchored to the entry', (
    WidgetTester tester,
  ) async {
    _messenger.setMockMethodCallHandler(const MethodChannel(_shareChannel), (
      MethodCall call,
    ) async {
      shareCalls.add(call);
      return 'dev.fluttercommunity.plus/share/success';
    });
    await pumpSettings(tester);
    await openExportDialog(tester);

    await tapShareAndSettle(tester);

    final MethodCall share = shareCalls.single;
    expect(share.method, 'share');
    final Map<Object?, Object?> args = share.arguments as Map<Object?, Object?>;
    final List<Object?> paths = args['paths']! as List<Object?>;
    expect(paths, hasLength(1));
    final String path = paths.single! as String;
    expect(path, endsWith('.txt'));
    expect(File(path).readAsStringSync(), _report);
    expect(
      File(path).readAsBytesSync(),
      utf8.encode(_report),
      reason: 'File wajib berencoding UTF-8',
    );
    expect(args['mimeTypes'], <Object?>['text/plain']);
    // Anchor lapisan iPad / macOS: lebar, tinggi, dan posisi semuanya harus diberikan.
    for (final String key in <String>[
      'originX',
      'originY',
      'originWidth',
      'originHeight',
    ]) {
      expect(args[key], isNotNull, reason: key);
    }
    expect(find.text('Diserahkan ke berbagi sistem'), findsOneWidget);
  });

  testWidgets('cancelled share is not an error', (WidgetTester tester) async {
    _messenger.setMockMethodCallHandler(const MethodChannel(_shareChannel), (
      MethodCall call,
    ) async {
      shareCalls.add(call);
      return ''; // dismissed
    });
    await pumpSettings(tester);
    await openExportDialog(tester);

    await tapShareAndSettle(tester);

    expect(shareCalls.single.method, 'share');
    expect(tester.takeException(), isNull);
    expect(find.text('Diserahkan ke berbagi sistem'), findsNothing);
    expect(find.textContaining('tidak bisa dipanggil'), findsNothing);
    expect(find.textContaining('Gagal'), findsNothing);
  });

  testWidgets('failed share tells the user to copy instead', (
    WidgetTester tester,
  ) async {
    _messenger.setMockMethodCallHandler(const MethodChannel(_shareChannel), (
      MethodCall call,
    ) async {
      shareCalls.add(call);
      throw PlatformException(code: 'unavailable');
    });
    await pumpSettings(tester);
    await openExportDialog(tester);

    await tapShareAndSettle(tester);

    expect(tester.takeException(), isNull);
    expect(find.text('Berbagi sistem tidak bisa dipanggil, salin teks lalu kirim manual'), findsOneWidget);
    expect(clipboardWrites, isEmpty, reason: 'Saat gagal tidak boleh senyap-senyap menulis clipboard');
  });

  testWidgets('unavailable share result is neither success nor error', (
    WidgetTester tester,
  ) async {
    // Plugin di platform seperti Windows tidak melaporkan hasil, channel mengembalikan unavailable; plugin meletakkan null
    // Nilai kembalian juga dipetakan ke hasil yang sama. Saat ini tidak dapat mengklaim sudah dibagikan, juga tidak boleh melaporkan kegagalan.
    _messenger.setMockMethodCallHandler(const MethodChannel(_shareChannel), (
      MethodCall call,
    ) async {
      shareCalls.add(call);
      return 'dev.fluttercommunity.plus/share/unavailable';
    });
    await pumpSettings(tester);
    await openExportDialog(tester);

    await tapShareAndSettle(tester);

    expect(shareCalls.single.method, 'share');
    expect(tester.takeException(), isNull);
    expect(find.text('Diserahkan ke berbagi sistem'), findsNothing);
    expect(find.textContaining('tidak bisa dipanggil'), findsNothing);
    expect(find.textContaining('Gagal'), findsNothing);
    expect(find.byType(SnackBar), findsNothing);
    expect(clipboardWrites, isEmpty, reason: 'Hasil tak diketahui tidak boleh senyap-senyap menulis clipboard');
  });

  testWidgets('report failure suggests retrying', (WidgetTester tester) async {
    await pumpSettings(
      tester,
      builder:
          ({
            required String appVersion,
            required String platform,
            required String osVersion,
          }) async {
            throw StateError('cache unavailable');
          },
    );
    await openExportDialog(tester);

    await tester.tap(find.text('Salin Teks'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('Ekspor gagal, bisa dicoba lagi nanti'), findsOneWidget);
    expect(clipboardWrites, isEmpty);
  });
}
