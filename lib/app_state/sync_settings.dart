import 'package:shared_preferences/shared_preferences.dart';

import 'playback_prefs.dart';
import 'profile.dart';

/// "Setelan aplikasi" yang bisa disinkronkan antar perangkat: kecepatan putar + nickname.
///
/// Berbeda dengan riwayat tontonan, item setelannya sedikit dan saling independen, cloud tidak menggabung per field, melainkan per blok menurut
/// [SyncableSettings.updatedAt] "yang baru menang" — semantiknya sederhana, tidak akan muncul keadaan setengah baru setengah lama
/// kombinasi, juga menghemat satu timestamp per field.
class SyncableSettings {
  const SyncableSettings({
    required this.playbackRate,
    required this.nickname,
    required this.updatedAt,
  });

  final double playbackRate;
  final String nickname;

  /// Waktu pengaturan terakhir diubah di mesin ini (dalam milisecond unix), untuk membandingkan versi lama dan baru.
  final int updatedAt;

  Map<String, Object?> toJson() => <String, Object?>{
    'playbackRate': playbackRate,
    'nickname': nickname,
  };

  /// Parse field settings dari cloud; bila field hilang kembali ke nilai lokal yang ada, agar setelan tidak terhapus.
  static SyncableSettings? fromJson(Object? raw, int updatedAt) {
    if (raw is! Map) {
      return null;
    }
    final double? rate = (raw['playbackRate'] as num?)?.toDouble();
    final String nickname = (raw['nickname'] as String?)?.trim() ?? '';
    if (rate == null && nickname.isEmpty) {
      return null;
    }
    return SyncableSettings(
      playbackRate: rate ?? playbackRateNotifier.value,
      nickname: nickname.isEmpty ? profileNotifier.value.nickname : nickname,
      updatedAt: updatedAt,
    );
  }
}

const String _kSettingsUpdatedAtKey = 'settings.updatedAt.v1';

Future<int> readSettingsUpdatedAt() async {
  try {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    return prefs.getInt(_kSettingsUpdatedAtKey) ?? 0;
  } catch (_) {
    return 0;
  }
}

/// Dipanggil setelah setelan lokal berubah: mendorong waktu versi ke saat ini.
Future<void> touchSettingsUpdatedAt() async {
  await setSettingsUpdatedAt(DateTime.now().millisecondsSinceEpoch);
}

Future<void> setSettingsUpdatedAt(int value) async {
  try {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_kSettingsUpdatedAtKey, value);
  } catch (_) {
    // Disk write failure only affects new/old judgment in this sync, doesn't affect local usage.
  }
}

/// Setelan yang bisa disinkronkan pada mesin saat ini.
Future<SyncableSettings> readSyncableSettings() async {
  return SyncableSettings(
    playbackRate: playbackRateNotifier.value,
    nickname: profileNotifier.value.nickname,
    updatedAt: await readSettingsUpdatedAt(),
  );
}

/// Mengingat kecepatan baru pilihan pengguna (lokal + timestamp sinkronisasi).
Future<void> rememberPlaybackRate(double rate) async {
  await savePlaybackRate(rate);
  await touchSettingsUpdatedAt();
}

/// Mengingat nickname yang diubah pengguna (lokal + timestamp sinkronisasi).
Future<void> rememberNickname(String nickname) async {
  await saveNickname(nickname);
  await touchSettingsUpdatedAt();
}

/// Menerapkan setelan cloud: tulis memori/penyimpanan lokal dulu, lalu timestamp ditulis balik menjadi milik cloud,
/// Kalau tidak timestamp lokal disegarkan menjadi "sekarang", sinkronisasi berikutnya akan mengunggah terbalik menimpa cloud.
Future<void> applySyncedSettings(SyncableSettings settings) async {
  await savePlaybackRate(settings.playbackRate);
  await saveNickname(settings.nickname);
  await setSettingsUpdatedAt(settings.updatedAt);
}
