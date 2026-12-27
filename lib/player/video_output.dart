import 'package:flutter/foundation.dart';
import 'package:media_kit_video/media_kit_video.dart';

/// User-Agent untuk permintaan stream pemutaran (UA client resmi, model perangkat dan yang didaftarkan default SDK
/// konsisten dengan perangkat anonim Xiaomi 14). Uji nyata W2 Windows: UA default mpv (libmpv) menarik
/// CDN video akan menolak/memutus (putar sekitar 3 detik langsung berhenti, koneksi ditutup; domain CDN sendiri
/// 60ms koneksi langsung terjangkau), verifikasi desktop juga memakai UA resmi
/// "menghindari penolakan CDN". Android memakai nilai sama, konsisten dengan kaliber perangkat terdaftar.
const String kCdnUserAgent =
    'com.phoenix.newsclient/7.9.3 (Linux; Android 14; 23127PN0CC; '
    'Build/UKQ1.230917.001;)';

/// Mode output render video.
///
/// Latar: di emulator Android `vo=gpu` default mpv tidak bisa membuat konteks OpenGL
/// (log `vo/gpu/opengl: Could not create a GL context`),
/// tampak sebagai dekode berjalan normal (position/size ada nilainya) tapi gambar hitam total.
/// Ganti ke `vo=mediacodec_embed` agar MediaCodec langsung output ke Surface dan tampil normal.
///
/// Pelajaran desktop (teruji W2): di Windows menyetel eksplisit `vo=gpu` membuat mpv membuat **jendela
/// **jendela output native**, menghindari pipeline render tekstur media_kit — video tidak muncul di dalam aplikasi
/// di dalam komponen Video, melainkan diputar dalam popup. Desktop wajib tidak menyetel vo ([texture]),
/// membuat `vo=libmpv` default media_kit (render API → tekstur → widget Flutter).
enum VideoOutputMode {
  /// MediaCodec langsung ke Surface (bisa di emulator, juga efektif di perangkat nyata).
  embed,

  /// mpv GPU output (OpenGL), fallback path for Android physical devices; not available on emulators,
  /// **Dilarang di desktop** (akan membuka jendela native terpisah, lihat dokumen enum).
  gpu,

  /// mpv render API texture output (media_kit default `vo=libmpv`), frames rendered into
  /// Di dalam Flutter Video widget. Path benar untuk desktop seperti Windows; vo/hwdec
  /// Tidak mengatur secara eksplisit, biarkan platform media_kit menggunakan default (desktop `hwdec=auto`).
  texture,
}

/// Mode output render default platform saat ini.
///
/// - Android: [VideoOutputMode.embed] (mediacodec_embed adalah emulator
///   workaround, sama efektifnya di perangkat nyata, lihat penjelasan latar enum);
/// - Non-Android (desktop Windows dll): [VideoOutputMode.texture] — desktop
///   `vo=gpu` membuat mpv memunculkan jendela native terpisah (teruji W2), `mediacodec_embed`
///   khusus Android, keduanya dilarang menjadi default desktop.
///
/// Di lingkungan widget test `defaultTargetPlatform` default android, perilaku konsisten dengan online.
VideoOutputMode defaultVideoOutputMode() {
  return defaultTargetPlatform == TargetPlatform.android
      ? VideoOutputMode.embed
      : VideoOutputMode.texture;
}

/// Membangun konfigurasi VideoController.
///
/// Poin penting nilai ode]:
/// - `embed` wajib dipasangkan `hwdec: mediacodec`, kalau tidak MediaCodec tidak mengambil alih dekode;
/// - Menyetel `hwdec` eksplisit akan melewati logika "emulator dipaksa soft render" internal media_kit
///   (`hwdec ?? await getDefaultHwdec()` adalah lazy evaluation);
/// - vo/hwdec `texture` keduanya tidak disetel eksplisit — default sisi native media_kit
///   `vo=libmpv` (render API) + desktop `hwdec=auto`, frame lewat pipeline tekstur masuk
///   Video widget。
VideoControllerConfiguration videoOutputConfiguration(VideoOutputMode mode) {
  switch (mode) {
    case VideoOutputMode.embed:
      return const VideoControllerConfiguration(
        vo: 'mediacodec_embed',
        hwdec: 'mediacodec',
      );
    case VideoOutputMode.gpu:
      return const VideoControllerConfiguration(
        vo: 'gpu',
        hwdec: 'auto-safe',
      );
    case VideoOutputMode.texture:
      // Windows uses forked D3D11 rendering backend (libmpv 0.42, issue #132):
      // Saat mempercepat keras, sisi native membangun D3D11 render API untuk merender tekstur bersama secara langsung; inisialisasi
      // Saat gagal (misal: tidak ada adaptor yang tersedia), plugin secara otomatis kembali ke rendering S/W, tidak layar hitam.
      // hwdec not explicitly set here, keep mpv default auto——hard decode not available
      // (Untuk encoding tidak didukung) mpv fallback ke soft decode, output tetap di texture pipeline.
      // Linux tetap ditutup: Linux fix (#1466) masih menggunakan software rendering path.
      // Darwin (iOS / macOS) tidak bisa menggunakan path software: native side akan fallback ke TextureSW,
      // Gunakan API render software mpv, setiap frame dikonversi ke bgr0 lalu disalin oleh CPU ke CVPixelBuffer,
      // Saat memutar 1080p CPU melonjak dan badan panas berlebihan (issue #125). Darwin menggunakan TextureHW default.
      return VideoControllerConfiguration(
        enableHardwareAcceleration:
            defaultTargetPlatform == TargetPlatform.iOS ||
            defaultTargetPlatform == TargetPlatform.macOS ||
            defaultTargetPlatform == TargetPlatform.windows,
      );
  }
}
