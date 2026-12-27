import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Toggle danmaku: diingat global, dialihkan lewat tombol "Dan" di control bar halaman putar.
///
/// Seperti kecepatan putar, masuk kategori kebiasaan pengguna, berganti drama atau restart tetap dipakai; pola mengacu playback_prefs.
final ValueNotifier<bool> danmakuEnabledNotifier = ValueNotifier<bool>(true);

/// Teks terjemahan Indonesia di bawah layar (mode subtitle): global, ikut
/// pola danmaku prefs. Default aktif karena seluruh aplikasi berbahasa
/// Indonesia — teks terjemahan berjalan langsung tampil tanpa disetel.
final ValueNotifier<bool> indonesianSubtitleNotifier = ValueNotifier<bool>(true);

/// Sulih suara Indonesia (TTS): membacakan terjemahan saat video mencapai
/// waktunya. Default mati supaya buka pertama tidak langsung bersuara;
/// pengguna menyalakan lewat setelan danmaku di pemutar.
final ValueNotifier<bool> indonesianTtsNotifier = ValueNotifier<bool>(false);

/// Posisi kemunculan danmaku.
enum DanmakuArea { scroll, top, bottom }

/// Parameter render danmaku: ukuran font, kecepatan scroll (waktu melintasi layar) dan posisi kemunculan.
///
/// Sama-sama preferensi global, berganti drama, ganti episode, restart tetap dipakai; halaman putar dan panel setelan memakai satu file yang sama.
@immutable
class DanmakuSettings {
  const DanmakuSettings({
    this.fontSize = kDefaultDanmakuFontSize,
    this.travel = const Duration(milliseconds: kDefaultDanmakuTravelMs),
    this.area = DanmakuArea.scroll,
  });

  /// Ukuran font, dalam satuan piksel logis.
  final double fontSize;

  /// Waktu yang dibutuhkan untuk satu barisan danmaku bergerak dari tepi kanan ke luar tepi kiri; semakin singkat semakin cepat.
  final Duration travel;

  /// Posisi tampilan: scroll / atas / bawah.
  ///
  /// Bagian atas dan bawah adalah danmaku tetap (berpusat secara horizontal, menghilang setelah [travel]).
  final DanmakuArea area;

  DanmakuSettings copyWith({
    double? fontSize,
    Duration? travel,
    DanmakuArea? area,
  }) {
    return DanmakuSettings(
      fontSize: fontSize ?? this.fontSize,
      travel: travel ?? this.travel,
      area: area ?? this.area,
    );
  }

  @override
  bool operator ==(Object other) {
    return other is DanmakuSettings &&
        other.fontSize == fontSize &&
        other.travel == travel &&
        other.area == area;
  }

  @override
  int get hashCode => Object.hash(fontSize, travel, area);
}

/// Ukuran font default dan durasi scroll; konsisten dengan kesan danmaku sebelum perubahan.
const double kDefaultDanmakuFontSize = 15;
const int kDefaultDanmakuTravelMs = 8000;

/// Rentang legal ukuran font: mencegah data kotor membuat danmaku digambar tak terlihat.
const double kMinDanmakuFontSize = 10;
const double kMaxDanmakuFontSize = 40;
const int kMinDanmakuTravelMs = 2000;
const int kMaxDanmakuTravelMs = 20000;

/// Status global setelan danmaku (nilai default = kesan versi lama).
final ValueNotifier<DanmakuSettings> danmakuSettingsNotifier =
    ValueNotifier<DanmakuSettings>(const DanmakuSettings());

const String _kEnabledKey = 'danmaku.enabled.v1';
const String _kFontSizeKey = 'danmaku.fontSize.v1';
const String _kTravelMsKey = 'danmaku.travelMs.v1';
const String _kAreaKey = 'danmaku.area.v1';
const String _kSubtitleIndoKey = 'player.subtitleIndo.v1';
const String _kTtsIndoKey = 'player.ttsIndo.v1';

/// Saat start memulihkan toggle dan setelan (dipanggil sebelum runApp). Saat SharedPreferences tidak tersedia memakai nilai default.
Future<void> loadDanmakuPrefs() async {
  try {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    danmakuEnabledNotifier.value = prefs.getBool(_kEnabledKey) ?? true;
    danmakuSettingsNotifier.value = _readSettings(prefs);
    indonesianSubtitleNotifier.value = prefs.getBool(_kSubtitleIndoKey) ?? true;
    indonesianTtsNotifier.value = prefs.getBool(_kTtsIndoKey) ?? false;
  } catch (_) {
    danmakuEnabledNotifier.value = true;
    danmakuSettingsNotifier.value = const DanmakuSettings();
    indonesianSubtitleNotifier.value = true;
    indonesianTtsNotifier.value = false;
  }
}

DanmakuSettings _readSettings(SharedPreferences prefs) {
  final double? font = prefs.getDouble(_kFontSizeKey);
  final int? travelMs = prefs.getInt(_kTravelMsKey);
  final int? areaIndex = prefs.getInt(_kAreaKey);
  return DanmakuSettings(
    fontSize:
        font != null &&
            font >= kMinDanmakuFontSize &&
            font <= kMaxDanmakuFontSize
        ? font
        : kDefaultDanmakuFontSize,
    travel: Duration(
      milliseconds:
          travelMs != null &&
              travelMs >= kMinDanmakuTravelMs &&
              travelMs <= kMaxDanmakuTravelMs
          ? travelMs
          : kDefaultDanmakuTravelMs,
    ),
    area:
        areaIndex != null &&
            areaIndex >= 0 &&
            areaIndex < DanmakuArea.values.length
        ? DanmakuArea.values[areaIndex]
        : DanmakuArea.scroll,
  );
}

/// Mengingat status toggle; kegagalan penyimpanan hanya memengaruhi pemulihan saat start berikutnya.
Future<void> saveDanmakuEnabled(bool enabled) async {
  danmakuEnabledNotifier.value = enabled;
  try {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kEnabledKey, enabled);
  } catch (_) {
    // Disk write failure doesn't affect current playback.
  }
}

/// Menerapkan dan mengingat setelan danmaku: langsung memberi tahu halaman putar repaint, baru disimpan ke disk.
Future<void> saveDanmakuSettings(DanmakuSettings settings) async {
  danmakuSettingsNotifier.value = settings;
  try {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(_kFontSizeKey, settings.fontSize);
    await prefs.setInt(_kTravelMsKey, settings.travel.inMilliseconds);
    await prefs.setInt(_kAreaKey, settings.area.index);
  } catch (_) {
    // Disk write failure doesn't affect current playback.
  }
}

/// Mengingat toggle subtitle Indonesia; langsung memberi tahu (nilai sudah diperbarui dulu), gagal hanya memengaruhi start berikutnya.
Future<void> saveIndonesianSubtitle(bool enabled) async {
  indonesianSubtitleNotifier.value = enabled;
  try {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kSubtitleIndoKey, enabled);
  } catch (_) {
    // Disk write failure doesn't affect current playback.
  }
}

/// Mengingat toggle sulih suara (TTS); saat mengaktifkan/menonaktifkan pemutar akan stop() suara saat ini.
Future<void> saveIndonesianTts(bool enabled) async {
  indonesianTtsNotifier.value = enabled;
  try {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kTtsIndoKey, enabled);
  } catch (_) {
    // Disk write failure doesn't affect current playback.
  }
}
