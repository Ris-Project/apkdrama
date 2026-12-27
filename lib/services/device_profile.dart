import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Deteksi lingkungan perangkat: saat ini hanya melayani nilai default "mode remote TV" (issue #88) —
/// Membedakan ponsel / tablet Android (layar sentuh) dengan TV / box Android (remote).
///
/// Penentuan memakai pernyataan resmi: Leanback adalah system feature perangkat bersertifikat Android TV, box bajakan
/// Walau belum lolos sertifikasi, TELEVISION yang dilaporkan `UiModeManager` umumnya cukup; keduanya di-OR.
/// Samsung DeX melaporkan DESKTOP bukan TELEVISION, ponsel disambung layar besar tidak salah deteksi.
const MethodChannel _deviceChannel = MethodChannel('apexduanju/device');

/// Daftar ABI yang didukung perangkat (yang pertama ABI pilihan); non-Android atau kanal tak tersedia mengembalikan kosong.
Future<List<String>> deviceSupportedAbis() async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
    return const <String>[];
  }
  try {
    final Object? abis = await _deviceChannel.invokeMethod<Object>(
      'supportedAbis',
    );
    if (abis is List) {
      return abis.whereType<String>().toList();
    }
    return const <String>[];
  } on MissingPluginException {
    return const <String>[];
  } on PlatformException {
    return const <String>[];
  }
}

/// Memilih architecture token paket pembaruan dari daftar ABI perangkat: 64-bit prioritas `arm64-v8a`,
/// Hanya saat 32-bit memilih `armeabi-v7a`; tidak ada keduanya (misal emulator x86, non-Android)
/// mengembalikan null, pemanggil mengikuti default historis (paket arm64).
String? preferredAndroidAbiToken(List<String> supportedAbis) {
  if (supportedAbis.contains('arm64-v8a')) {
    return 'arm64-v8a';
  }
  if (supportedAbis.contains('armeabi-v7a')) {
    return 'armeabi-v7a';
  }
  return null;
}

/// Kombinasi praktis: query ABI perangkat dan langsung berikan architecture token paket pembaruan.
Future<String?> deviceAndroidAbiToken() async =>
    preferredAndroidAbiToken(await deviceSupportedAbis());

/// Memanggil keyboard lunak sistem secara paksa (khusus TV, issue #135).
///
/// `TextInput.show` milik Flutter memakai pemanggilan implisit (SHOW_IMPLICIT), di Android TV
/// sering tertahan sistem tidak muncul; sisi native memakai `SHOW_FORCED` memaksa tampil pada view yang sedang fokus,
/// Ini pola panggilan yang lazim di aplikasi TV native. Kanal hilang (shell bukan Android) mengembalikan false.
Future<bool> showTvSystemKeyboard() async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
    return false;
  }
  try {
    final Object? shown = await _deviceChannel.invokeMethod<Object>(
      'showKeyboard',
    );
    return shown == true;
  } on MissingPluginException {
    return false; // Saat paket lama tidak memiliki metode ini, anggap tidak dipanggil.
  } on PlatformException {
    return false;
  }
}

/// Apakah perangkat saat ini ada di daftar kompatibilitas output video (issue #150).
///
/// HEVC hard-decode model dalam daftar mengalokasikan ke ImageReader Surface default Flutter
/// alokasi output buffer gagal (Amlogic melaporkan -1010) dan fallback soft-decode; sisi native mencocokkan menurut `Build.DEVICE` / `Build.MODEL`,
/// Daftar hanya memuat model yang punya catatan uji nyata kegagalan sejenis.
/// Non-Android atau kanal tidak tersedia mengembalikan false.
Future<bool> detectSurfaceCompatDevice() async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
    return false;
  }
  try {
    final Object? hit = await _deviceChannel.invokeMethod<Object>(
      'isSurfaceCompatDevice',
    );
    return hit == true;
  } on Object {
    return false; // jika channel tidak ada / tidak terbinda, dll, tidak dihitung untuk menghindari pembukaan palsu.
  }
}

/// Mengirim pilihan output video kompatibel ke sisi native (issue #150).
///
/// Sisi native menyetel `FlutterRenderer.debugForceSurfaceProducerGlTextures`:
/// SurfaceProducer yang dibuat selama flag terpasang lewat cabang SurfaceTexture,
/// Instance yang sudah dibuat tidak terpengaruh. Non-Android atau kanal tidak tersedia dilewati diam-diam.
Future<void> applySurfaceCompat(bool enabled) async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
    return;
  }
  try {
    await _deviceChannel.invokeMethod<Object>(
      'setForceSurfaceTexture',
      <String, Object>{'enabled': enabled},
    );
  } on Object {
    // Gagal hanya mempengaruhi mode output sesi ini, tidak perlu menghentikan operasi pengaturan / startup.
  }
}

/// Apakah saat ini Android TV / box. Desktop dan iOS tidak mendaftarkan kanal ini, selalu false.
Future<bool> detectTvEnvironment() async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
    return false;
  }
  try {
    final Object? isTv = await _deviceChannel.invokeMethod<Object>('isTv');
    return isTv == true;
  } on MissingPluginException {
    return false; // Channel tidak terdaftar (paket lama / casing non-TV) .
  } on PlatformException {
    return false; // Saat ada eksepsi di native side, tidak berjudi: perlakukan sebagai non-TV.
  }
}
