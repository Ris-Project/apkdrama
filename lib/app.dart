import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import 'app_state/appearance.dart';
import 'app_state/route_observer.dart';
import 'player/screen_rotation.dart';
import 'screens/app_shell.dart';
import 'services/gallery_export.dart';
import 'theme/app_theme.dart';
import 'widgets/focus_ring_overlay.dart';

class ApexApp extends StatelessWidget {
  const ApexApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: appearanceMode,
      builder: (BuildContext context, ThemeMode mode, _) => MaterialApp(
        title: 'ApexDrama',
        debugShowCheckedModeBanner: false,
        theme: AppTheme.light,
        darkTheme: AppTheme.dark,
        themeMode: mode,
        // SnackBar "tersimpan ke galeri HP" dari lapisan layanan unduhan
        // tanpa BuildContext: satu messenger global untuk seluruh app.
        scaffoldMessengerKey: galleryMessengerKey,
        // Desktop tidak default izin drag list (list horizontal di Windows jadi tidak
        // Tidak bisa scroll, misal bar pemilihan musim di halaman detail); lepas drag mouse, mobile tidak terasa.
        scrollBehavior: const MaterialScrollBehavior().copyWith(
          dragDevices: <PointerDeviceKind>{
            PointerDeviceKind.touch,
            PointerDeviceKind.mouse,
            PointerDeviceKind.stylus,
            PointerDeviceKind.trackpad,
          },
        ),
        navigatorObservers: <NavigatorObserver>[routeObserver],
        // Gambar indikator fokus secara konsisten: UI ini dirancang untuk layar sentuh, highlight fokus dari InkWell akan
        // cover gambar tidak transparan menutupi, remote control tidak bisa melihat episode yang sedang diputar.
        // Rotasi layar diluar paling luar (termasuk Navigator): lapisan pop-up dari root navigator harus ikut diputar.
        builder: (BuildContext context, Widget? child) => ScreenRotationScope(
          // Hanya Android yang membutuhkan rotasi safe area untuk mode pseudo-landscape; desktop/iOS tetap aslinya (issue #160).
          rotateInsets:
              !kIsWeb && defaultTargetPlatform == TargetPlatform.android,
          child: FocusRingOverlay(child: child ?? const SizedBox.shrink()),
        ),
        home: const AppShell(),
      ),
    );
  }
}
