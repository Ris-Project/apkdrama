import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show SingleActivator;
import 'package:shared_preferences/shared_preferences.dart';

/// Preferensi boss key (issue #159): hanya efektif di halaman putar desktop.
///
/// Kombinasi bisa dikustom di setelan (default Ctrl+Alt+B, tidak di-hardcode): di dalam halaman putar oleh
/// CallbackShortcuts merespons; Windows / macOS juga mengirim kombinasi ke native untuk didaftarkan di level sistem
/// Global hot key, setelah jendela tersembunyi bisa ditekan sekali lagi untuk memulihkan.
/// Pola konsisten dengan playback_prefs.dart — ValueNotifier global + dimuat saat start +
/// Menulis langsung memberi tahu.
final ValueNotifier<bool> bossKeyEnabledNotifier = ValueNotifier<bool>(true);

/// Auto pause saat tersembunyi: default aktif; dimatikan berarti selama tersembunyi suara terus (saat pulih status pemutar tidak disentuh).
final ValueNotifier<bool> bossAutoStopNotifier = ValueNotifier<bool>(true);

/// Kombinasi boss key saat ini (default Ctrl+Alt+B, bisa diubah di setelan).
final ValueNotifier<BossKeyCombo> bossKeyComboNotifier =
    ValueNotifier<BossKeyCombo>(BossKeyCombo.defaultCombo);

const String _kBossKeyEnabledKey = 'bossKey.enabled.v1';
const String _kBossAutoStopKey = 'bossKey.autoStop.v1';
const String _kBossKeyComboKey = 'bossKey.combo.v1';

/// Rentang tombol yang didukung boss key: huruf, angka, F1-F12.
///
/// Global hot key native harus memetakan tombol logis ke VK Win32 / virtual key code macOS, ketiga jenis masing-masing punya
/// tabel pemetaan rapat; tombol di luar rentang (tombol arah, tanda baca, Esc...) hanya bisa lewat shortcut dalam aplikasi,
/// Halaman setelan langsung menolak, menghindari kombinasi "dipilih tapi setelah tersembunyi tak bisa ditekan kembali".
bool isSupportedBossKey(LogicalKeyboardKey key) {
  final int id = key.keyId;
  if (id >= 0x61 && id <= 0x7A) return true; // a–z
  if (id >= 0x30 && id <= 0x39) return true; // 0–9
  if (id >= 0x100000801 && id <= 0x10000080C) return true; // F1–F12
  return false;
}

/// Nama tampilan tombol logis dalam rentang dukungan (huruf kapital / angka / F1-F12);
/// Di luar rentang mengembalikan null.
String? bossKeyLabel(LogicalKeyboardKey key) {
  final int id = key.keyId;
  if (id >= 0x61 && id <= 0x7A) {
    return String.fromCharCode(id - 0x20); // a → A
  }
  if (id >= 0x30 && id <= 0x39) return String.fromCharCode(id);
  if (id >= 0x100000801 && id <= 0x10000080C) {
    return 'F${id - 0x100000800}';
  }
  return null;
}

/// Satu kombinasi boss key: satu tombol utama + status tombol modifier.
///
/// di-encode ke SharedPreferences sebagai `keyId|c|a|s|m` (masing-masing 0/1); saat pendaftaran native
/// Mengirim keyId dan tombol modifier ke bawah, Win/macOS masing-masing memetakan ke VK / virtual key code.
@immutable
class BossKeyCombo {
  const BossKeyCombo({
    required this.key,
    this.control = false,
    this.alt = false,
    this.shift = false,
    this.meta = false,
  });

  /// Secara default, kombinasi Ctrl+Alt+B (kesepakatan asli di issue #159, hanya sebagai nilai default).
  static const BossKeyCombo defaultCombo = BossKeyCombo(
    key: LogicalKeyboardKey.keyB,
    control: true,
    alt: true,
  );

  final LogicalKeyboardKey key;
  final bool control;
  final bool alt;
  final bool shift;
  final bool meta;

  SingleActivator get activator => SingleActivator(
    key,
    control: control,
    alt: alt,
    shift: shift,
    meta: meta,
  );

  /// Teks tampil yang digunakan bersama oleh halaman pengaturan dan tombol bilah kontrol, misalnya `Ctrl+Alt+B`.
  String get label {
    final List<String> parts = <String>[
      if (control) 'Ctrl',
      if (alt) 'Alt',
      if (shift) 'Shift',
      if (meta) 'Win/⌘',
      bossKeyLabel(key) ?? key.keyLabel,
    ];
    return parts.join('+');
  }

  /// Parameter yang dikirim ke native untuk pendaftaran hotkey global.
  Map<String, Object> get channelArguments => <String, Object>{
    'keyId': key.keyId,
    'control': control,
    'alt': alt,
    'shift': shift,
    'meta': meta,
  };

  String encode() =>
      '${key.keyId}|${control ? 1 : 0}|${alt ? 1 : 0}|'
      '${shift ? 1 : 0}|${meta ? 1 : 0}';

  static BossKeyCombo? tryParse(String? raw) {
    if (raw == null) return null;
    final List<String> parts = raw.split('|');
    if (parts.length != 5) return null;
    final int? keyId = int.tryParse(parts[0]);
    if (keyId == null) return null;
    final LogicalKeyboardKey key = LogicalKeyboardKey(keyId);
    if (!isSupportedBossKey(key)) return null;
    bool flag(int i) => parts[i] == '1';
    return BossKeyCombo(
      key: key,
      control: flag(1),
      alt: flag(2),
      shift: flag(3),
      meta: flag(4),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is BossKeyCombo &&
      other.key == key &&
      other.control == control &&
      other.alt == alt &&
      other.shift == shift &&
      other.meta == meta;

  @override
  int get hashCode => Object.hash(key, control, alt, shift, meta);
}

/// Saat start memulihkan preferensi boss key (dipanggil sebelum runApp).
///
/// Saat SharedPreferences tidak tersedia (widget test / plugin belum terdaftar) degradasi ke nilai default.
Future<void> loadBossKeyPrefs() async {
  try {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    bossKeyEnabledNotifier.value = prefs.getBool(_kBossKeyEnabledKey) ?? true;
    bossAutoStopNotifier.value = prefs.getBool(_kBossAutoStopKey) ?? true;
    bossKeyComboNotifier.value =
        BossKeyCombo.tryParse(prefs.getString(_kBossKeyComboKey)) ??
        BossKeyCombo.defaultCombo;
  } catch (_) {
    bossKeyEnabledNotifier.value = true;
    bossAutoStopNotifier.value = true;
    bossKeyComboNotifier.value = BossKeyCombo.defaultCombo;
  }
}

/// Mengingat toggle utama boss key (halaman putar membaca saat masuk berikutnya; halaman setelan tidak berada di route pemutaran).
Future<void> saveBossKeyEnabled(bool enabled) async {
  bossKeyEnabledNotifier.value = enabled;
  try {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kBossKeyEnabledKey, enabled);
  } catch (_) {
    // When disk write fails, still use current selection.
  }
}

/// Mengingat toggle "auto pause saat tersembunyi".
Future<void> saveBossAutoStop(bool enabled) async {
  bossAutoStopNotifier.value = enabled;
  try {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kBossAutoStopKey, enabled);
  } catch (_) {
    // When disk write fails, still use current selection.
  }
}

/// Mengingat kombinasi boss key (efektif mulai masuk halaman putar berikutnya).
Future<void> saveBossKeyCombo(BossKeyCombo combo) async {
  bossKeyComboNotifier.value = combo;
  try {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kBossKeyComboKey, combo.encode());
  } catch (_) {
    // When disk write fails, still use current selection.
  }
}
