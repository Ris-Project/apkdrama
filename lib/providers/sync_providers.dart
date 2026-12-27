import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/local/watch_store.dart';
import '../services/net_diagnostics.dart';
import '../services/watch_sync_service.dart';
import '../services/webdav_client.dart';
import '../services/webdav_sync_settings.dart';
import 'watch_providers.dart';

/// Status antarmuka sinkronisasi: konfigurasi + sedang sinkron atau tidak + teks hasil terakhir.
@immutable
class WebDavSyncState {
  const WebDavSyncState({
    required this.settings,
    this.phase = SyncPhase.idle,
    this.message = '',
    this.messageIsError = false,
    this.lastPulledRecords = 0,
  });

  final WebDavSyncSettings settings;
  final SyncPhase phase;

  /// Hasil sinkronisasi / pesan error terakhir (string kosong = belum disinkronkan).
  final String message;
  final bool messageIsError;
  final int lastPulledRecords;

  bool get isConfigured => settings.isConfigured;

  bool get syncing => phase == SyncPhase.syncing;

  WebDavSyncState copyWith({
    WebDavSyncSettings? settings,
    SyncPhase? phase,
    String? message,
    bool? messageIsError,
    int? lastPulledRecords,
  }) {
    return WebDavSyncState(
      settings: settings ?? this.settings,
      phase: phase ?? this.phase,
      message: message ?? this.message,
      messageIsError: messageIsError ?? this.messageIsError,
      lastPulledRecords: lastPulledRecords ?? this.lastPulledRecords,
    );
  }
}

enum SyncPhase { idle, syncing }

/// Controller sinkronisasi cloud WebDAV: memegang konfigurasi, mendengarkan perubahan lokal dan menjadwalkan sinkronisasi otomatis.
///
/// - Manual: hanya [syncNow];
/// - Harian: start / kembali ke foreground / cek tiap 10 menit, dipicu bila sejak sinkronisasi sukses terakhir sudah 24 jam;
/// - Perubahan: setelah koleksi / riwayat lokal berubah, debounce 15s memicu, dua sinkronisasi otomatis berjarak minimal
///   [WebDavSyncSettings.onChangeMinGap] (selama memutar tiap 5 detik ada penulisan progres,
///   tanpa rate limiting jatah permintaan WebDAV habis).
class WebDavSyncController extends AsyncNotifier<WebDavSyncState> {
  static bool get isSupported => defaultTargetPlatform != TargetPlatform.linux;
  static const String unavailableMessage = 'Segera hadir';

  WatchStore? _store;
  WebDavSyncSettings? _settings;
  StreamSubscription<void>? _storeSubscription;
  AppLifecycleListener? _lifecycle;
  Timer? _changeDebounce;
  Timer? _minGapTimer;
  bool _running = false;
  bool _pending = false;
  bool _disposed = false;

  /// Waktu gagal sinkronisasi terakhir (dalam memori): tidak otomatis coba lagi dalam 15 menit setelah gagal,
  /// Hindari permintaan WebDAV berulang saat akun salah dimasukkan.
  DateTime _lastFailureAt = DateTime.fromMillisecondsSinceEpoch(0);

  static const Duration _changeDebounceDuration = Duration(seconds: 15);
  static const Duration _autoRetryCooldown = Duration(minutes: 15);

  @override
  Future<WebDavSyncState> build() async {
    if (!isSupported) {
      return const WebDavSyncState(
        settings: WebDavSyncSettings(
          config: WebDavConfig(serverUrl: '', username: '', password: ''),
        ),
      );
    }
    final WatchStore store = await ref.watch(watchStoreProvider.future);
    final WebDavSyncSettings settings = await WebDavSyncSettings.load();
    _store = store;
    _settings = settings;
    _storeSubscription = store.changes.listen(_onStoreChanged);
    _lifecycle = AppLifecycleListener(onResume: _onAppResumed);
    ref.onDispose(() {
      _disposed = true;
      _storeSubscription?.cancel();
      _lifecycle?.dispose();
      _changeDebounce?.cancel();
      _minGapTimer?.cancel();
    });
    return WebDavSyncState(settings: settings);
  }

  /// Dipanggil sekali oleh AppShell saat provider siap setelah memulai; putuskan secara sinkron
  /// Apakah perlu melakukan sinkronisasi tambahan segera (mode harian kedaluwarsa / mode diubah saat startup).
  void checkAutoSync() {
    _maybeAutoSync();
  }

  /// simpan konfigurasi server / akun (tidak mengubah cara trigger). [autoSync] false saat
  /// Jangan langsung memicu sinkronisasi otomatis (pemanggil akan melakukan sinkronisasi manual berikutnya).
  Future<void> updateConfig(
    WebDavConfig config, {
    bool autoSync = true,
  }) async {
    final WebDavSyncSettings base = _settings ?? await WebDavSyncSettings.load();
    _settings = base.copyWith(config: config);
    await _settings!.save();
    _lastFailureAt = DateTime.fromMillisecondsSinceEpoch(0);
    _emit(settings: _settings, message: '', messageIsError: false);
    if (autoSync && _settings!.mode != SyncMode.manual) {
      _maybeAutoSync();
    }
  }

  /// Mengganti metode sinkronisasi.
  Future<void> updateMode(SyncMode mode) async {
    final WebDavSyncSettings base = _settings ?? await WebDavSyncSettings.load();
    _settings = base.copyWith(mode: mode);
    await _settings!.save();
    _lastFailureAt = DateTime.fromMillisecondsSinceEpoch(0);
    _emit(settings: _settings);
    if (mode != SyncMode.manual) {
      _maybeAutoSync();
    }
  }

  /// Mengganti strategi sinkronisasi (gabungkan / timpa cloud dengan data lokal).
  Future<void> updateStrategy(SyncStrategy strategy) async {
    final WebDavSyncSettings base = _settings ?? await WebDavSyncSettings.load();
    _settings = base.copyWith(strategy: strategy);
    await _settings!.save();
    _emit(settings: _settings);
  }

  /// Sinkronisasi segera sekali. Kembalikan teks hasil yang bisa langsung ditampilkan.
  Future<String> syncNow({bool manual = true}) async {
    if (!isSupported) {
      return unavailableMessage;
    }
    if (_running) {
      return 'Menyinkronkan, tunggu sebentar…';
    }
    final WebDavSyncSettings? settings = _settings;
    final WatchStore? store = _store;
    if (settings == null || store == null) {
      return 'Sinkronisasi belum siap, coba lagi nanti';
    }
    if (!settings.config.isConfigured) {
      const String message = 'Isi dulu alamat server, akun, dan sandi aplikasi di Pengaturan';
      _emit(message: message, messageIsError: true);
      return message;
    }

    _running = true;
    _emit(phase: SyncPhase.syncing, message: 'Menyinkronkan…', messageIsError: false);
    try {
      final WatchSyncService service = WatchSyncService(
        config: settings.config,
        strategy: settings.strategy,
      );
      final WatchSyncResult result = await service.sync(store);
      _settings = (_settings ?? settings).copyWith(
        lastSyncAt: DateTime.now(),
        lastSyncOk: true,
      );
      await _settings!.save();
      // Data cloud mungkin mengubah daftar lokal, refresh dua provider.
      ref.invalidate(historyProvider);
      ref.invalidate(favoritesProvider);
      final String message = _resultMessage(result);
      _emit(
        settings: _settings,
        phase: SyncPhase.idle,
        message: message,
        messageIsError: false,
        lastPulledRecords: result.pulledRecords,
      );
      return message;
    } on WebDavException catch (error) {
      return _fail(settings, error.message, error);
    } on WatchSyncFormatException catch (error) {
      return _fail(settings, error.message, error);
    } catch (error) {
      return _fail(settings, 'Sinkronisasi gagal: $error', error);
    } finally {
      _running = false;
      if (_pending && !_disposed) {
        _pending = false;
        _scheduleChangeSync();
      }
    }
  }

  /// Uji koneksi (tidak membaca/tulis file sinkron); lempar [WebDavException] jika gagal.
  Future<void> testConnection(WebDavConfig config) async {
    if (!isSupported) {
      throw const WebDavException(unavailableMessage);
    }
    await WatchSyncService(config: config).testConnection();
  }

  String _fail(WebDavSyncSettings settings, String message, [Object? error]) {
    if (error != null) {
      // Gagal memiliki periode pendingin diam, jejak di sini untuk melihat pola kegagalan nantinya.
      recordNetError(op: NetOp.sync, error: error);
    }
    _lastFailureAt = DateTime.now();
    _settings = (_settings ?? settings).copyWith(lastSyncOk: false);
    unawaited(_settings!.save());
    _emit(
      settings: _settings,
      phase: SyncPhase.idle,
      message: message,
      messageIsError: true,
    );
    return message;
  }

  String _resultMessage(WatchSyncResult result) {
    final String base =
        'Sinkronisasi selesai · ${result.favoriteCount} favorit · ${result.historyCount} riwayat tontonan';
    if (result.pulledRecords > 0) {
      return '$base · menarik ${result.pulledRecords} data';
    }
    return base;
  }

  // ---------------------------------------------------------------------------
  // Penjadwalan sinkronisasi otomatis
  // ---------------------------------------------------------------------------

  void _onStoreChanged(void _) {
    final WebDavSyncSettings? settings = _settings;
    if (settings == null ||
        settings.mode != SyncMode.onChange ||
        !settings.config.isConfigured) {
      return;
    }
    _scheduleChangeSync();
  }

  void _scheduleChangeSync() {
    _changeDebounce?.cancel();
    _changeDebounce = Timer(_changeDebounceDuration, () {
      if (!_disposed) {
        _triggerChangeSync();
      }
    });
  }

  void _triggerChangeSync() {
    final WebDavSyncSettings? settings = _settings;
    if (settings == null ||
        settings.mode == SyncMode.manual ||
        !settings.config.isConfigured) {
      return;
    }
    if (_running) {
      _pending = true;
      return;
    }
    // Setelah upaya gagal terakhir, masuk periode pending untuk menghindari permintaan berulang.
    if (DateTime.now().difference(_lastFailureAt) < _autoRetryCooldown) {
      return;
    }
    final DateTime? last = settings.lastSyncAt;
    if (last != null) {
      final Duration elapsed = DateTime.now().difference(last);
      if (elapsed < WebDavSyncSettings.onChangeMinGap) {
        _minGapTimer?.cancel();
        _minGapTimer = Timer(
          WebDavSyncSettings.onChangeMinGap - elapsed + const Duration(seconds: 1),
          () {
            if (!_disposed) {
              _triggerChangeSync();
            }
          },
        );
        return;
      }
    }
    unawaited(syncNow(manual: false));
  }

  void _onAppResumed() {
    _maybeAutoSync();
  }

  /// Tentukan apakah harus sinkronisasi otomatis berdasarkan mode saat ini (kembali segera jika kondisi tidak terpenuhi).
  void _maybeAutoSync() {
    final WebDavSyncSettings? settings = _settings;
    if (settings == null ||
        settings.mode == SyncMode.manual ||
        !settings.config.isConfigured) {
      return;
    }
    if (_running) {
      _pending = true;
      return;
    }
    final DateTime? last = settings.lastSyncAt;
    final Duration? gap = switch (settings.mode) {
      SyncMode.manual => null,
      SyncMode.daily => WebDavSyncSettings.dailyInterval,
      SyncMode.onChange => WebDavSyncSettings.onChangeResumeGap,
    };
    if (gap == null) {
      return;
    }
    if (last != null && DateTime.now().difference(last) < gap) {
      return;
    }
    _triggerChangeSync();
  }

  void _emit({
    WebDavSyncSettings? settings,
    SyncPhase? phase,
    String? message,
    bool? messageIsError,
    int? lastPulledRecords,
  }) {
    if (_disposed) {
      return;
    }
    final WebDavSyncState? current = state.value;
    // provider saat build pertama belum selesai tidak menulis state, hindari penulisan status ilegal; 
    // Pada saat ini UI belum dirender, dan tidak ada state antara yang perlu ditampilkan.
    if (current == null) {
      return;
    }
    state = AsyncData(
      current.copyWith(
        settings: settings,
        phase: phase,
        message: message,
        messageIsError: messageIsError,
        lastPulledRecords: lastPulledRecords,
      ),
    );
  }
}

final AsyncNotifierProvider<WebDavSyncController, WebDavSyncState>
webDavSyncProvider =
    AsyncNotifierProvider<WebDavSyncController, WebDavSyncState>(
      WebDavSyncController.new,
    );
