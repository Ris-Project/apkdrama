import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/device_profile.dart';

/// Preferensi pemutar global: kecepatan putar, auto maraton, kualitas default, pra-muat desktop.
///
/// Semuanya "kebiasaan pengguna" bukan "status satu episode": setelah diatur di drama mana pun,
/// Ganti drama, ganti episode, restart aplikasi semuanya memakai nilai yang sama. Pola mengacu appearance.dart /
/// konsisten dengan profile.dart — ValueNotifier global + dimuat saat start + menulis langsung memberi tahu.
final ValueNotifier<double> playbackRateNotifier = ValueNotifier<double>(1.0);

/// Auto maraton: setelah satu episode selesai apakah otomatis ganti episode berikutnya.
final ValueNotifier<bool> autoPlayNotifier = ValueNotifier<bool>(true);

/// Label kualitas default (misal `1080p`); string kosong berarti "otomatis" (pilih tingkat tertinggi yang tersedia).
final ValueNotifier<String> preferredDefinitionNotifier =
    ValueNotifier<String>('');

/* Perilaku klik sekali di mode potret (issue #161)
 * - alwaysVisible: selalu tampil — control bar tidak sembunyi otomatis; klik sekali memutar/jeda, klik dua kali juga begitu.
 * - toggleWithoutPause: klik sekali muncul tanpa jeda — klik hanya menampilkan/menyembunyikan control bar, klik dua kali mengganti putar.
 * ★default★ Sama dengan semantik gestur mode lanskap.
 * - pauseWithControls: klik sekali jeda dan muncul — klik langsung jeda dan memunculkan control bar, klik dua kali tidak berganti.
 * Hanya preferensi lokal, tidak masuk sinkronisasi WebDAV.
 */
enum PortraitControlsMode {
  alwaysVisible,
  toggleWithoutPause,
  pauseWithControls,
}

extension PortraitControlsModeLabel on PortraitControlsMode {
  String get label => switch (this) {
    PortraitControlsMode.alwaysVisible => 'Selalu tampil',
    PortraitControlsMode.toggleWithoutPause => 'Muncul saat ketuk, tanpa jeda',
    PortraitControlsMode.pauseWithControls => 'Jeda dan muncul saat ketuk',
  };
}

/// Urutan tampil tiga tingkat di halaman setelan konsisten dengan urutan yang diberikan pengguna.
const List<PortraitControlsMode> kPortraitControlsModeOptions =
    <PortraitControlsMode>[
      PortraitControlsMode.alwaysVisible,
      PortraitControlsMode.toggleWithoutPause,
      PortraitControlsMode.pauseWithControls,
    ];

const PortraitControlsMode kDefaultPortraitControlsMode =
    PortraitControlsMode.toggleWithoutPause;

final ValueNotifier<PortraitControlsMode> portraitControlsModeNotifier =
    ValueNotifier<PortraitControlsMode>(kDefaultPortraitControlsMode);

PortraitControlsMode portraitControlsModeFromName(String? name) {
  for (final PortraitControlsMode mode in PortraitControlsMode.values) {
    if (mode.name == name) return mode;
  }
  return kDefaultPortraitControlsMode;
}

/// Output video kompatibel (issue #150): setelah aktif output video pemutar lewat SurfaceTexture
/// cabang, menghindari sebagian box gagal alokasi buffer HEVC hard-decode ke ImageReader Surface
/// dan masalah fallback soft-decode. Default mati; perangkat dalam daftar auto-enable saat start pertama (lihat
/// [autoEnableSurfaceTextureCompatIfNeeded]), pilihan manual pengguna selalu diutamakan.
final ValueNotifier<bool> surfaceTextureCompatNotifier =
    ValueNotifier<bool>(false);

/// Apakah pengguna sudah pernah punya pilihan tegas (pernah mengubah toggle manual): menentukan deteksi boleh auto-enable atau tidak.
bool _surfaceTextureCompatConfigured = false;

const String _kRateKey = 'playback.rate.v1';
const String _kAutoPlayKey = 'playback.autoPlay.v1';
const String _kDefinitionKey = 'playback.definition.v1';
const String _windowsPreloadKey = 'playback.windowsPreload.v1';
const String _kSurfaceCompatKey = 'playback.surfaceTextureCompat.v1';
const String _kPortraitControlsKey = 'playback.portraitControls.v1';
bool windowsPreloadEnabled = true;

/// Pra-muat episode berikutnya di desktop: hanya jalur pemutar desktop, halaman setelan menampilkan menurut platform.
/// Non-Windows (macOS) tidak membaca nilai ini, mempertahankan perilaku asli halaman putar.
Future<void> saveWindowsPreload(bool enabled) async {
  windowsPreloadEnabled = enabled;
  try {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_windowsPreloadKey, enabled);
  } catch (_) {
    // When disk write fails, still use current selection.
  }
}

/// Kecepatan default lokal; 1.0 berarti kecepatan asli.
const double kDefaultPlaybackRate = 1.0;

/// Tingkat kecepatan opsional: panel kecepatan halaman putar dan "kecepatan default" halaman setelan dipakai bersama, menghindari menyimpang di dua tempat.
const List<double> kPlaybackRateOptions = <double>[
  0.5,
  0.75,
  1.0,
  1.25,
  1.5,
  2.0,
  2.5,
  3.0,
  4.0,
  5.0,
  6.0,
];

/// Tingkat kualitas default opsional; string kosong berarti "otomatis".
const List<String> kPlaybackDefinitionOptions = <String>[
  '',
  '1080p',
  '720p',
  '540p',
];

/// Teks tampilan tingkat di halaman setelan.
String playbackDefinitionLabel(String definition) {
  return definition.isEmpty ? 'Otomatis' : definition;
}

/// Saat start memulihkan preferensi pemutar terakhir (dipanggil sebelum runApp).
///
/// Saat SharedPreferences tidak tersedia (widget test / plugin belum terdaftar) degradasi ke nilai default,
/// perilaku interface konsisten.
Future<void> loadPlaybackPrefs() async {
  try {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    final double? rate = prefs.getDouble(_kRateKey);
    windowsPreloadEnabled = prefs.getBool(_windowsPreloadKey) ?? true;
    autoPlayNotifier.value = prefs.getBool(_kAutoPlayKey) ?? true;
    preferredDefinitionNotifier.value =
        prefs.getString(_kDefinitionKey) ?? '';
    portraitControlsModeNotifier.value = portraitControlsModeFromName(
      prefs.getString(_kPortraitControlsKey),
    );
    final Object? surfaceCompat = prefs.get(_kSurfaceCompatKey);
    if (surfaceCompat is bool) {
      _surfaceTextureCompatConfigured = true;
      surfaceTextureCompatNotifier.value = surfaceCompat;
    } else {
      // Belum tersimpan (atau nilai corrupt): tidak dianggap sudah dipilih pengguna, izinkan auto-detection.
      _surfaceTextureCompatConfigured = false;
      surfaceTextureCompatNotifier.value = false;
    }
    if (rate != null && rate > 0) {
      playbackRateNotifier.value = rate;
    }
  } catch (_) {
    playbackRateNotifier.value = kDefaultPlaybackRate;
    autoPlayNotifier.value = true;
    preferredDefinitionNotifier.value = '';
    portraitControlsModeNotifier.value = kDefaultPortraitControlsMode;
    _surfaceTextureCompatConfigured = false;
    surfaceTextureCompatNotifier.value = false;
  }
}

/// Mengingat kecepatan baru pilihan pengguna: memperbarui status global dan menyimpan, gagal hanya memengaruhi pemulihan start berikutnya.
Future<void> savePlaybackRate(double rate) async {
  if (rate <= 0) {
    return;
  }
  playbackRateNotifier.value = rate;
  try {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(_kRateKey, rate);
  } catch (_) {
    // Disk write failure doesn't affect current playback.
  }
}

/// Mengingat toggle auto maraton.
Future<void> saveAutoPlay(bool enabled) async {
  autoPlayNotifier.value = enabled;
  try {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kAutoPlayKey, enabled);
  } catch (_) {
    // Disk write failure doesn't affect current playback.
  }
}

/// Mengingat perilaku klik sekali potret; kegagalan penyimpanan tetap mengikuti pilihan kali ini.
Future<void> savePortraitControlsMode(PortraitControlsMode mode) async {
  portraitControlsModeNotifier.value = mode;
  try {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kPortraitControlsKey, mode.name);
  } catch (_) {
    // Disk write failure doesn't affect current playback.
  }
}

/// Mengingat kualitas default; string kosong berarti otomatis.
Future<void> savePreferredDefinition(String definition) async {
  preferredDefinitionNotifier.value = definition;
  try {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kDefinitionKey, definition);
  } catch (_) {
    // Disk write failure doesn't affect current playback.
  }
}

/// Mengingat pilihan output video kompatibel (issue #150): pernah memilih manual langsung jadi acuan,
/// Saat penyimpanan gagal nilai memori tetap efektif, hanya fallback ke default saat start berikutnya.
Future<void> saveSurfaceTextureCompat(bool enabled) async {
  surfaceTextureCompatNotifier.value = enabled;
  _surfaceTextureCompatConfigured = true;
  try {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kSurfaceCompatKey, enabled);
  } catch (_) {
    // Disk write failure doesn't affect current playback.
  }
}

/// Perangkat dalam daftar auto-enable output video kompatibel pertama kali (issue #150).
///
/// Hanya bila pengguna belum pernah memilih manual dan deteksi native mengenai model dalam daftar baru auto-enable,
/// Preseden sama dengan auto-enable "mode remote TV": pilihan manual selalu diprioritaskan,
/// Perangkat normal tidak menulis preferensi apa pun. Fungsi deteksi bisa di-inject untuk unit test.
Future<void> autoEnableSurfaceTextureCompatIfNeeded({
  Future<bool> Function()? knownDeviceDetector,
}) async {
  if (_surfaceTextureCompatConfigured) {
    return;
  }
  final Future<bool> Function() detect =
      knownDeviceDetector ?? detectSurfaceCompatDevice;
  if (await detect()) {
    await saveSurfaceTextureCompat(true);
  }
}
