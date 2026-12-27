import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Kanal pembaruan dalam aplikasi: stabil / pra-rilis.
///
/// Kanal stabil hanya menerima versi resmi yang sudah dipromosikan; kanal pra-rilis tambahan menerima GitHub prerelease
/// Release (nomor versi juga vx.y.z, tanpa akhiran). Default pre-release; sudah pernah dipilih eksplisit
/// Pengguna kanal stabil punya nilai tersimpan, tidak terpengaruh perubahan default.
enum UpdateChannel {
  stable('stable', 'Stabil', 'Lebih stabil'),
  prerelease('prerelease', 'Pra-rilis', 'Pembaruan cepat, mungkin kurang stabil');

  const UpdateChannel(this.storageValue, this.label, this.description);

  /// Nilai yang tersimpan di SharedPreferences.
  final String storageValue;

  /// Nama tampilan antarmuka.
  final String label;

  /// Kalimat singkat, ditampilkan di bawah pilihan kanal.
  final String description;

  static UpdateChannel parse(String? raw) {
    for (final UpdateChannel channel in UpdateChannel.values) {
      if (channel.storageValue == raw) {
        return channel;
      }
    }
    return UpdateChannel.prerelease;
  }
}

/// Kanal pembaruan saat ini (load/save dalam file + notifier top-level, konsisten dengan app_state lain).
final ValueNotifier<UpdateChannel> updateChannelNotifier =
    ValueNotifier<UpdateChannel>(UpdateChannel.prerelease);

/// Apakah pengguna pernah memilih kanal secara eksplisit: hanya bila nilai tersimpan adalah [UpdateChannel.storageValue] yang legal
/// baru true. Dipisah dari "nilai kanal saat ini" karena tanpa nilai tersimpan, nilai saat ini fallback ke
/// Pra-rilis default — keduanya kanal sama, semantik berbeda (belum pernah menyatakan preferensi vs eksplisit memilih).
/// Panduan kanal saat pertama dibuka bergantung padanya menilai "yang sudah pernah menyatakan tidak pernah dimunculkan lagi".
final ValueNotifier<bool> updateChannelChosenNotifier = ValueNotifier<bool>(
  false,
);

const String _kChannelKey = 'update.channel.v1';

/// Versi tersimpan untuk "Nanti saja" pada panduan kanal: dalam versi ini tidak dimunculkan lagi, versi berikutnya baru muncul.
const String _kGuidePostponedVersionKey = 'update.channel.guidePostponed.v1';

String? _guidePostponedVersion;

/// Nomor versi yang pernah ditunda lewat "Nanti saja"; null bila belum pernah menunda.
String? get guidePostponedVersion => _guidePostponedVersion;

/// Saat start memulihkan preferensi kanal pembaruan (dipanggil sebelum runApp).
Future<void> loadUpdateChannel() async {
  try {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    final String? raw = prefs.getString(_kChannelKey);
    updateChannelNotifier.value = UpdateChannel.parse(raw);
    updateChannelChosenNotifier.value = UpdateChannel.values.any(
      (UpdateChannel channel) => channel.storageValue == raw,
    );
    _guidePostponedVersion = prefs.getString(_kGuidePostponedVersionKey);
  } catch (_) {
    // Jika preferensi tidak dapat dibaca, tidak masalah: gunakan saluran pra-rilis default.
  }
}

Future<void> saveUpdateChannel(UpdateChannel channel) async {
  updateChannelNotifier.value = channel;
  updateChannelChosenNotifier.value = true;
  try {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kChannelKey, channel.storageValue);
  } catch (_) {
    // Disk write failure doesn't affect current session state.
  }
}

/// Merekam versi yang ditunda lewat "Nanti saja" (termasuk nomor versinya sendiri). Perbandingan nomor versi eksak sama:
/// Versi sama tidak dimunculkan lagi, dimunculkan lagi setelah naik ke versi berikutnya mana pun.
Future<void> saveGuidePostponedVersion(String version) async {
  _guidePostponedVersion = version;
  try {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kGuidePostponedVersionKey, version);
  } catch (_) {
    // Disk write failure doesn't affect current session state.
  }
}

/// Apakah panduan kanal seharusnya muncul: belum pernah memilih kanal eksplisit, dan belum pernah menunda di versi ini.
bool shouldShowUpdateChannelGuide({
  required bool channelChosen,
  required String? postponedVersion,
  required String currentVersion,
}) {
  return !channelChosen &&
      currentVersion.isNotEmpty &&
      postponedVersion != currentVersion;
}
