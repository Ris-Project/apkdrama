import 'package:apexduanju/data/mock_data.dart';
import 'package:apexduanju/data/repository/mock_repositories.dart';
import 'package:apexduanju/models/drama.dart';
import 'package:apexduanju/player/player_environment.dart';
import 'package:apexduanju/player/screen_rotation.dart';
import 'package:apexduanju/providers/data_providers.dart';
import 'package:apexduanju/screens/player_screen.dart';
import 'package:apexduanju/theme/app_theme.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_platform_player.dart';

/// "Putar gambar" desktop halaman putar: loop state machine, RotatedBox di akar App dan
/// Transposisi MediaQuery, penyatuan platform dan pemulihan saat keluar halaman.
///
/// Pembungkus rotasi di MaterialApp.builder (mencerminkan struktur ApexApp), karena pilih episode /
/// Overlay seperti kecepatan memakai root navigator, hanya berputar di dalam halaman putar akan melewatkan overlay.
void main() {
  final Drama drama = mockFeatured.first;
  late List<FakePlatformPlayer> created;
  // Log pemanggilan SystemChannels.platform: ketat pada 'portraitUp' untuk layar penuh Android
  // Perilaku inti ini, bahkan saat kembali ke test landscape juga masih error.
  final List<MethodCall> platformCalls = <MethodCall>[];
  // Untuk setiap tes, hanya boleh addPointer sekali untuk pointer mouse, revealControls digunakan berulang kali.
  TestGesture? mousePointer;
  bool pointerAdded = false;

  setUp(() {
    created = <FakePlatformPlayer>[];
    platformCalls.clear();
    mousePointer = null;
    pointerAdded = false;
    SharedPreferences.setMockInitialValues(<String, Object>{});
    screenRotationTurns.value = 0;
  });

  tearDown(() {
    screenRotationTurns.value = 0;
  });

  /// Platform desktop / penutup kasus uji eksekutor: widget tes default Android, secara eksplisit menutupi
  /// Dan pastikan di-reset sebelum akujian selesai (foundation invariant check sebelum tearDown).
  Future<void> runOnPlatform(
    WidgetTester tester,
    TargetPlatform platform,
    Future<void> Function() body,
  ) async {
    debugDefaultTargetPlatformOverride = platform;
    try {
      await body();
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  }

  Future<void> pumpPlayer(
    WidgetTester tester, {
    Size physicalSize = const Size(1280, 720),
    double devicePixelRatio = 1,
  }) async {
    // Rantai layar penuh jendela harus dapat berjalan sampai selesai: tanpa mock, Future dari setTitleBarStyle
    // Tidak akan selesai, _windowBusy macet, rotasi dan layar penuh menjadi tidak berfungsi.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('window_manager'),
          (MethodCall call) async => true,
        );
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(const MethodChannel('window_manager'), null);
    });
    // _restorePortraitBeforePop akan menunggu setEnabledSystemUIMode;
    // Di lingkungan pengujian, jika tidak ada yang merespons saluran ini, Future tidak akan pernah selesai, dan callback halaman fallback macet.
    // Harus menggunakan SystemChannels.platform (encode/decode JSON), channel dengan nama sama yang dibuat manual tidak kompatibel.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (
          MethodCall call,
        ) async {
          platformCalls.add(call);
          return null;
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
    });
    tester.view.physicalSize = physicalSize;
    tester.view.devicePixelRatio = devicePixelRatio;
    addTearDown(tester.view.reset);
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
          // Mirror ApexApp.builder: putar scope untuk membungkus navigator seluruhnya, rotateInsets
          // Konsisten dengan assembly produksi (hanya Android asli), test case di platform secara alami false.
          builder: (BuildContext context, Widget? child) => ScreenRotationScope(
            rotateInsets:
                !kIsWeb && defaultTargetPlatform == TargetPlatform.android,
            child: child ?? const SizedBox.shrink(),
          ),
          // Halaman pemutaran harus dipush dari halaman pembungkus: maybePop tidak berfungsi pada rute pertama,
          // langsung memainkan PlayerScreen dari home akan membuat tombol 'kembali' tidak responsif.
          home: Scaffold(
            body: Center(
              child: Builder(
                builder: (BuildContext context) => TextButton(
                  key: const Key('open-player'),
                  onPressed: () {
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (BuildContext context) => PlayerScreen(
                          drama: drama,
                          environment: PlayerEnvironment(
                            platformPlayerFactory: () {
                              final FakePlatformPlayer player =
                                  FakePlatformPlayer();
                              created.add(player);
                              return player;
                            },
                          ),
                        ),
                      ),
                    );
                  },
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('open-player')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();
  }

  /// Arahkan kursor ke atas untuk memunculkan kontrol lapisan (kontrol desktop muncul dengan pergerakan mouse).
  ///
  /// Harus menggunakan createGesture + addPointer: startGesture akan mengirim event down,
  /// Pada status ditekan, move tidak menghasilkan event hover, MouseRegion.onHover tidak terpicu.
  /// Hanya pompa satu frame untuk setState berfungsi lalu kembali: pumpAndSettle akan memajukan jam palsu.
  /// Timer otomatis tersembunyi setelah 3 detik di desktop, lapisan kontrol diambil kembali, jadi klik menjadi tidak berfungsi.
  Future<void> revealControls(WidgetTester tester) async {
    final Offset center = tester.getCenter(find.byType(PlayerScreen));
    final TestGesture gesture = mousePointer ??=
        await tester.createGesture(kind: PointerDeviceKind.mouse);
    if (!pointerAdded) {
      await gesture.addPointer(location: center);
      pointerAdded = true;
    }
    await gesture.moveTo(center + const Offset(2, 2));
    await tester.pump();
    addTearDown(gesture.removePointer);
  }

  /// Tombol rotasi ditempatkan berdasarkan ikon: Tooltip dari IconButton akan membuat RawTooltip independen
  /// Node, kotak yang dihasilkan oleh find.byTooltip bukan tombol itu sendiri, tap akan gagal.
  Finder rotateButtonFinder() => find.byIcon(Icons.screen_rotation_alt_rounded);

  /// string parameter arah yang dikirimkan setelah mark (DeviceOrientation index:
  /// Assert berdasarkan nama enum, seperti [DeviceOrientation.portraitUp]).
  List<String> orientationArgsSince(int mark) => platformCalls
      .skip(mark)
      .where((MethodCall c) => c.method == 'SystemChrome.setPreferredOrientations')
      .map((MethodCall c) => '${c.arguments}')
      .toList();

  /// Penutupan: majukan jam semu secara bertahap, biarkan timer otomatis menyembunyikan / prefetch di halaman pemutaran selesai berjalan.
  /// Hindari kegagalan invariant "Timer is still pending".
  Future<void> settle(WidgetTester tester) async {
    for (int i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 300));
    }
    await tester.pumpAndSettle();
  }

  testWidgets('Loop desktop: 0 → searah jarum jam → berlawanan jarum jam → pulih, transposisi MediaQuery', (
    WidgetTester tester,
  ) {
    return runOnPlatform(tester, TargetPlatform.windows, () async {
      await pumpPlayer(tester);
      await revealControls(tester);

      expect(find.byType(RotatedBox), findsNothing);

      await tester.tap(rotateButtonFinder());
      await tester.pumpAndSettle();
      expect(screenRotationTurns.value, 1);
      final RotatedBox cw = tester.widget(find.byType(RotatedBox));
      expect(cw.quarterTurns, 1);
      // Layar virtual mengambil nilai dengan transposisi: jendela 1280×720 di pohon rotasi adalah 720×1280.
      expect(
        tester
            .widgetList<MediaQuery>(find.byType(MediaQuery))
            .any((MediaQuery m) => m.data.size == const Size(720, 1280)),
        isTrue,
      );

      await revealControls(tester);
      await tester.tap(rotateButtonFinder());
      await tester.pumpAndSettle();
      expect(screenRotationTurns.value, 3);
      expect(
        tester.widget<RotatedBox>(find.byType(RotatedBox)).quarterTurns,
        3,
      );

      await revealControls(tester);
      await tester.tap(rotateButtonFinder());
      await tester.pumpAndSettle();
      expect(screenRotationTurns.value, 0);
      expect(find.byType(RotatedBox), findsNothing);
      await settle(tester);
    });
  });

  testWidgets('Mobile tidak memunculkan pintu masuk rotasi', (WidgetTester tester) {
    return runOnPlatform(tester, TargetPlatform.android, () async {
      await pumpPlayer(tester);
      expect(screenRotationTurns.value, 0);
      expect(rotateButtonFinder(), findsNothing);
      // Setelah stop tidak lagi mengatur stall / timer auto-hide, settle baru bisa membersihkan timer tersisa
      // Pastikan semua selesai (jika tidak, invariant akan melaporkan Timer masih pending). Pramuat akan
      // Buat pemutar kedua, gunakan last bukan single.
      await settle(tester);
      await created.last.pause();
      await tester.pump();
      await settle(tester);
    });
  });

  testWidgets('Pulih saat keluar halaman: setelah rotasi di-pop status global di-nol-kan', (WidgetTester tester) {
    return runOnPlatform(tester, TargetPlatform.windows, () async {
      await pumpPlayer(tester);
      await revealControls(tester);

      await tester.tap(rotateButtonFinder());
      await tester.pumpAndSettle();
      expect(screenRotationTurns.value, 1);

      await revealControls(tester);
      await tester.tap(find.byIcon(Icons.arrow_back_ios_new_rounded));
      await tester.pumpAndSettle();
      expect(screenRotationTurns.value, 0);
      expect(find.byType(RotatedBox), findsNothing);
      await settle(tester);
    });
  });

  /// Mode layar penuh palsu di Android (issue #160): saat ikon layar penuh ditekan, tidak lagi meminta orientasi layar lebar sistem,
  /// Putar seluruh pohon 90°; saat keluar dari layar penuh lagi, putar kembali ke posisi semula.
  testWidgets('Ponsel Android ketuk layar penuh: seluruh tree berputar masuk, ketuk lagi keluar layar penuh dan reset', (WidgetTester tester) {
    return runOnPlatform(tester, TargetPlatform.android, () async {
      await pumpPlayer(
        tester,
        physicalSize: const Size(390, 844),
        devicePixelRatio: 1,
      );
      created.last.emitVideoSize(1280, 720);
      await tester.pumpAndSettle();
      expect(screenRotationTurns.value, 0);

      final int enterMark = platformCalls.length;
      await tester.tap(find.byKey(const Key('portrait-fullscreen-hint')));
      await tester.pumpAndSettle();
      expect(screenRotationTurns.value, 1, reason: 'Seharusnya memilih rotasi seluruh tree alih-alih lanskap sistem');
      expect(find.byType(RotatedBox), findsWidgets);
      // Pintu gerbang inti: hanya mengirimkan portraitUp untuk masuk, tidak pernah mengirimkan landscape,
      // Kalau tidak, resize window akan freeze (#160) dan kembali melalui channel ini.
      expect(orientationArgsSince(enterMark), ['[DeviceOrientation.portraitUp]']);

      final int exitMark = platformCalls.length;
      await tester.tap(find.byIcon(Icons.fullscreen_exit_rounded).first);
      await tester.pumpAndSettle();
      expect(screenRotationTurns.value, 0, reason: 'Keluar layar penuh wajib me-reset rotasi');
      expect(find.byType(RotatedBox), findsNothing);
      expect(orientationArgsSince(exitMark), ['[DeviceOrientation.portraitUp]']);

      await created.last.pause();
      await tester.pump();
      await settle(tester);
    });
  });

  /// Saat mode layar penuh palsu di Android ditekan tombol kembali: pertama-tama putar ulang ke orientasi normal sebelum keluar dari halaman (transisi keluar tidak melewati frame rotasi).
  testWidgets('Kembali dari pseudo-fullscreen ponsel Android: rotasi di-reset baru keluar halaman', (WidgetTester tester) {
    return runOnPlatform(tester, TargetPlatform.android, () async {
      await pumpPlayer(
        tester,
        physicalSize: const Size(390, 844),
        devicePixelRatio: 1,
      );
      created.last.emitVideoSize(1280, 720);
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('portrait-fullscreen-hint')));
      await tester.pumpAndSettle();
      expect(screenRotationTurns.value, 1);

      // Lapisan kontrol mungkin sudah disembunyikan secara otomatis (tombol kembali tidak bisa diklik saat tersembunyi): sentuh layar untuk memunculkannya,
      // Hanya dorong secara singkat agar tidak terlipat kembali.
      await tester.tap(find.byType(PlayerScreen));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.byIcon(Icons.arrow_back_ios_new_rounded));
      // _restorePortraitBeforePop polling/delay relies on fake clock advancement:
      // pumpAndSettle akan berhenti lebih dulu jika tidak ada frame, paksa pump loop eksplisit.
      for (int i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 300));
      }
      await tester.pumpAndSettle();
      expect(screenRotationTurns.value, 0);
      expect(find.byType(PlayerScreen), findsNothing);
      expect(tester.takeException(), isNull);
      await settle(tester);
    });
  });

  /// Mode layar lebar fisik di Android diutamakan: saat jendela sudah dalam mode lebar, menekan ikon layar penuh hanya akan mengklaim status layar penuh,
  /// Jangan kirim kunci layar potret (akan memicu resize yang mengembalikan jendela ke mode potret, yaitu jalur freeze frame #160),
  /// Juga tidak memutar seluruh pohon; klik sekali lagi baru kirimkan portraitUp ke mode potret sesuai perilaku asli.
  testWidgets('Ponsel Android fisik sudah lanskap lebih dulu: ketuk layar penuh tidak mengirim kunci potret, tidak menyetel rotasi', (WidgetTester tester) {
    return runOnPlatform(tester, TargetPlatform.android, () async {
      await pumpPlayer(
        tester,
        physicalSize: const Size(390, 844),
        devicePixelRatio: 1,
      );
      created.last.emitVideoSize(1280, 720);
      await tester.pumpAndSettle();

      // Rotate landscape: ukuran window jadi landscape, pakai layout wide, fullscreen icon menunjuk ke exit state.
      tester.view.physicalSize = const Size(844, 390);
      await tester.pumpAndSettle();
      expect(screenRotationTurns.value, 0);

      final int enterMark = platformCalls.length;
      await tester.tap(find.byIcon(Icons.fullscreen_exit_rounded).first);
      await tester.pumpAndSettle();
      expect(screenRotationTurns.value, 0, reason: 'Fisik sudah lanskap, tidak bo lagi menyetel rotasi seluruh tree');
      expect(
        orientationArgsSince(enterMark),
        isEmpty,
        reason: 'Tidak boleh mengirim portraitUp memutar jendela kembali ke potret (resize beku)',
      );

      final int exitMark = platformCalls.length;
      await tester.tap(find.byIcon(Icons.fullscreen_exit_rounded).first);
      await tester.pumpAndSettle();
      expect(screenRotationTurns.value, 0);
      expect(
        orientationArgsSince(exitMark),
        ['[DeviceOrientation.portraitUp]'],
        reason: 'Barulah saat keluar layar penuh mengirim portraitUp kembali ke potret',
      );

      await created.last.pause();
      await tester.pump();
      await settle(tester);
    });
  });
}
