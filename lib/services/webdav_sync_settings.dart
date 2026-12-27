import 'package:shared_preferences/shared_preferences.dart';

import 'webdav_client.dart';

/// Cara pemicuan sinkronisasi.
enum SyncMode {
  manual('Sinkron manual', 'Sinkron hanya saat kamu menekan ikon cloud atau"Sinkron Sekarang"'),
  daily('Sinkron otomatis harian', 'Dicek saat aplikasi dibuka, sinkron otomatis sekali jika sudah 24 jam sejak sinkron terakhir'),
  onChange('Sinkron otomatis setelah ada perubahan', 'Sinkron otomatis setelah favorit, batal favorit, progres tontonan, atau hapus catatan');

  const SyncMode(this.label, this.description);

  final String label;
  final String description;

  static SyncMode fromStorage(String? value) {
    return switch (value) {
      'daily' => SyncMode.daily,
      'onChange' => SyncMode.onChange,
      _ => SyncMode.manual,
    };
  }

  String get storageValue => name;
}

/// Strategi sinkronisasi: menentukan cara menangani konflik data lokal dan cloud.
enum SyncStrategy {
  merge('Sinkron gabung', 'Bandingkan satu per satu, drama yang sama menyimpan catatan terbaru, tanda hapus diteruskan dua arah(disarankan)'),
  localOverwrite('Timpa cloud dengan data lokal', 'Ganti file cloud dengan favorit & riwayat tontonan lokal, catatan yang hanya ada di cloud akan hilang');

  const SyncStrategy(this.label, this.description);

  final String label;
  final String description;

  static SyncStrategy fromStorage(String? value) {
    return value == 'localOverwrite'
        ? SyncStrategy.localOverwrite
        : SyncStrategy.merge;
  }

  String get storageValue => name;
}

/// Setelan sinkronisasi WebDAV (dipersistensi di mesin ini).
///
/// Akun sandi hanya disimpan di SharedPreferences mesin ini, tidak diunggah ke pihak ketiga mana pun; WebDAV
/// Server hanya menerima satu file data `watch-sync.json`.
class WebDavSyncSettings {
  const WebDavSyncSettings({
    required this.config,
    this.mode = SyncMode.manual,
    this.strategy = SyncStrategy.merge,
    this.lastSyncAt,
    this.lastSyncOk,
  });

  static const String serverKey = 'webdav.server.v1';
  static const String usernameKey = 'webdav.username.v1';
  static const String passwordKey = 'webdav.password.v1';
  static const String remoteDirKey = 'webdav.remoteDir.v1';
  static const String modeKey = 'webdav.mode.v1';
  static const String strategyKey = 'webdav.strategy.v1';
  static const String lastSyncAtKey = 'webdav.lastSyncAt.v1';
  static const String lastSyncOkKey = 'webdav.lastSyncOk.v1';

  final WebDavConfig config;
  final SyncMode mode;
  final SyncStrategy strategy;

  /// Waktu sinkronisasi berhasil terakhir; tidak dihitung jika gagal.
  final DateTime? lastSyncAt;

  /// Sinkronisasi terakhir berhasil (null = belum pernah disinkronkan).
  final bool? lastSyncOk;

  bool get isConfigured => config.isConfigured;

  /// Interval sinkronisasi otomatis setiap hari.
  static const Duration dailyInterval = Duration(hours: 24);

  /// Interval minimum antara dua sinkronisasi otomatis dalam mode sinkronisasi instan, untuk menghindari penulisan progres pemutaran
  /// (Setiap 5 detik saat pemutaran berlangsung) isi kuota permintaan WebDAV hingga penuh.
  static const Duration onChangeMinGap = Duration(minutes: 2);

  /// Saat membuka aplikasi / kembali ke latar depan, ubah ambang sinkronisasi untuk mode modifikasi.
  static const Duration onChangeResumeGap = Duration(minutes: 10);

  bool get isDailyDue {
    final DateTime? last = lastSyncAt;
    return last == null ||
        DateTime.now().difference(last) >= dailyInterval;
  }

  WebDavSyncSettings copyWith({
    WebDavConfig? config,
    SyncMode? mode,
    SyncStrategy? strategy,
    DateTime? lastSyncAt,
    bool? lastSyncOk,
    bool clearLastSyncAt = false,
  }) {
    return WebDavSyncSettings(
      config: config ?? this.config,
      mode: mode ?? this.mode,
      strategy: strategy ?? this.strategy,
      lastSyncAt: clearLastSyncAt ? null : (lastSyncAt ?? this.lastSyncAt),
      lastSyncOk: lastSyncOk ?? this.lastSyncOk,
    );
  }

  static Future<WebDavSyncSettings> load() async {
    const WebDavSyncSettings fallback = WebDavSyncSettings(
      config: WebDavConfig(
        serverUrl: WebDavConfig.defaultServerUrl,
        username: '',
        password: '',
      ),
    );
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      final int lastSyncMillis = prefs.getInt(lastSyncAtKey) ?? 0;
      final String storedDir =
          prefs.getString(remoteDirKey) ?? WebDavConfig.defaultRemoteDir;
      return WebDavSyncSettings(
        config: WebDavConfig(
          serverUrl:
              prefs.getString(serverKey) ?? WebDavConfig.defaultServerUrl,
          username: normalizeWebDavCredential(
            prefs.getString(usernameKey) ?? '',
          ).trim(),
          password: normalizeWebDavCredential(
            prefs.getString(passwordKey) ?? '',
          ),
          // Direktori default versi lama secara otomig dipindahkan ke nama baru; direktori yang telah disesuaikan oleh pengguna tidak diubah.
          remoteDir: storedDir == WebDavConfig.legacyDefaultRemoteDir
              ? WebDavConfig.defaultRemoteDir
              : storedDir,
        ),
        mode: SyncMode.fromStorage(prefs.getString(modeKey)),
        strategy: SyncStrategy.fromStorage(prefs.getString(strategyKey)),
        lastSyncAt: lastSyncMillis > 0
            ? DateTime.fromMillisecondsSinceEpoch(lastSyncMillis)
            : null,
        lastSyncOk: prefs.getBool(lastSyncOkKey),
      );
    } catch (_) {
      // Plugin tidak terdaftar (tes Dart murni): kembalikan nilai default di memori, perilaku konsisten dengan antarmuka.
      return fallback;
    }
  }

  Future<void> save() async {
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      await prefs.setString(serverKey, config.serverUrl);
      await prefs.setString(usernameKey, config.username);
      await prefs.setString(passwordKey, config.password);
      await prefs.setString(remoteDirKey, config.remoteDir);
      await prefs.setString(modeKey, mode.storageValue);
      await prefs.setString(strategyKey, strategy.storageValue);
      final DateTime? last = lastSyncAt;
      if (last == null) {
        await prefs.remove(lastSyncAtKey);
      } else {
        await prefs.setInt(lastSyncAtKey, last.millisecondsSinceEpoch);
      }
      final bool? ok = lastSyncOk;
      if (ok == null) {
        await prefs.remove(lastSyncOkKey);
      } else {
        await prefs.setBool(lastSyncOkKey, ok);
      }
    } catch (_) {
      // Gagal menyimpan ke disk tidak menghambat penggunaan saat ini (status memori sudah diperbarui).
    }
  }
}
