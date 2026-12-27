import 'dart:async';
import 'dart:io' show Platform;
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart';
import 'package:window_manager/window_manager.dart';

import 'app.dart';
import 'app_state/appearance.dart';
import 'app_state/boss_key_prefs.dart';
import 'app_state/cast_prefs.dart';
import 'app_state/category_prefs.dart';
import 'app_state/danmaku_prefs.dart';
import 'app_state/download_prefs.dart';
import 'app_state/feed_prefs.dart';
import 'app_state/playback_prefs.dart';
import 'app_state/privacy_prefs.dart';
import 'app_state/profile.dart';
import 'app_state/search_history.dart';
import 'app_state/tv_prefs.dart';
import 'app_state/update_channel_prefs.dart';
import 'dev/perf_probe.dart';
import 'providers/data_providers.dart';
import 'services/device_profile.dart';
import 'services/diagnostic_log.dart';
import 'services/runtime_config.dart';
import 'services/telemetry_service.dart';

/// Toggle sumber data saat compile: saat `--dart-define=USE_MOCK=true` langsung memakai data Mock saat start
/// Platform yang sudah terhubung SDK tetap bisa berganti manual di halaman debug SDK.
const bool _useMock = bool.fromEnvironment('USE_MOCK');

/// Bridge native SDK untuk Linux: implementasi linux plugin openhongguo ikut ter-compile lewat dependensi pub,
/// Saat build, core Go di-compile menjadi libopenhongguo.so, keempat platform punya bridge tersedia.
/// Hanya bila trimmed build eksplisit mengirim `--dart-define=LINUX_SDK_BRIDGE=false` baru menurut
/// Penanganan tanpa bridge (Linux fallback data demo); platform lain tidak terpengaruh.
const bool _linuxSdkBridge = bool.fromEnvironment(
  'LINUX_SDK_BRIDGE',
  defaultValue: true,
);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final DiagnosticLog diagnostics = DiagnosticLog.instance;
  final onFlutterError = FlutterError.onError;
  FlutterError.onError = (FlutterErrorDetails details) {
    diagnostics.recordAppError(AppDiagnosticError.framework, details.stack);
    onFlutterError?.call(details);
  };
  final dispatcher = PlatformDispatcher.instance;
  final onPlatformError = dispatcher.onError;
  dispatcher.onError = (Object error, StackTrace stack) {
    diagnostics.recordAppError(AppDiagnosticError.unhandled, stack);
    return onPlatformError?.call(error, stack) ?? false;
  };
  diagnostics.record('app_start');
  // window_manager (fullscreen page window) harus diinit sebelum runApp.
  // Plugin ini hanya memiliki implementasi desktop: pada Android, memanggil channel-nya akan melempar MissingPluginException
  // dan terjadi sebelum runApp → layar hitam (insiden v1.1.0), harus di-gating per platform.
  if (Platform.isWindows || Platform.isMacOS || Platform.isLinux) {
    await windowManager.ensureInitialized();
  }
  try {
    MediaKit.ensureInitialized();
  } catch (error) {
    // Pada tahap desktop shell Windows, media_kit_libs_windows_video belum diperkenalkan, libmpv-2.dll
    // Hilang, ensureInitialized akan melempar exception. Izinkan downgrade agar UI shell tetap bisa start; putar
    // Setelah kernel dependency lengkap, ini akan kembali normal tanpa perlu diubah. Android/iOS tidak terpengaruh.
    diagnostics.record('media_kit_init_failed');
    debugPrint('MediaKit.ensureInitialized skipped: $error');
  }
  // Probe performa: hanya mengambil alih saat startup jika --dart-define=PERF_PROBE=true, build normal tidak terkena dampak.
  if (kPerfProbeEnabled) {
    runApp(const PerfProbeHost());
    return;
  }
  await loadAppearance();
  await loadProfile();
  await loadPlaybackPrefs();
  await loadBossKeyPrefs();
  // Output kompatibilitas video (issue #150): perangkat tertentu diaktifkan otomatis saat startup pertama, jika sudah dipilih maka manual
  // untuk akurasi, sebelum membuat player apapun, kirim pilihan native ke setting. Non-list device kirim
  // false (default asli adalah false, tidak ada perubahan perilaku).
  await autoEnableSurfaceTextureCompatIfNeeded();
  await applySurfaceCompat(surfaceTextureCompatNotifier.value);
  await loadDanmakuPrefs();
  await loadFeedPrefs();
  await loadSearchHistory();
  await loadPrivacyPrefs();
  await loadCastPrefs();
  await loadCategoryPrefs();
  await loadDownloadPrefs();
  await loadTvPrefs();
  await loadUpdateChannel();
  // Terapkan konfigurasi runtime dari disk terlebih dahulu (cepat), untuk memastikan SDK klien
  // Alamat layanan penandatanganan; refresh jaringan dipindahkan setelah runApp, tidak memblokir startup.
  // Linux mulai versi ini memiliki native bridge (lihat [_linuxSdkBridge]), hanya build yang dipotong yang akan fallback ke demo data.
  final bool sdkAvailable = !Platform.isLinux || _linuxSdkBridge;
  if (sdkAvailable) {
    await RuntimeConfig.applyCached();
    unawaited(RuntimeConfig.load());
  }
  TelemetryService.instance.trackAppLaunch();
  runApp(
    ProviderScope(
      overrides: [
        if (_useMock || !sdkAvailable)
          dataModeProvider.overrideWith(
            () => DataModeNotifier(
              initialMode: DataMode.mock,
              sdkAvailable: sdkAvailable,
            ),
          ),
      ],
      child: const ApexApp(),
    ),
  );
  // Deteksi lingkungan TV di Android: hanya untuk TV / box TV jika pengguna belum pernah mengatur, baru otomatis
  // Mode"remote TV". Asynchronous dan setelah runApp, tidak memblokir startup (issue #88).
  unawaited(_autoDetectTvControl());
}

Future<void> _autoDetectTvControl() async {
  if (!await detectTvEnvironment()) {
    return;
  }
  await autoEnableTvControlOnTv();
}
