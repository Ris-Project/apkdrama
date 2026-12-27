import 'dart:async';
import 'dart:io' show File, Platform;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:window_manager/window_manager.dart';

import '../app_state/boss_key_prefs.dart';
import '../app_state/cast_prefs.dart';
import '../app_state/danmaku_prefs.dart';
import '../app_state/playback_prefs.dart';
import '../app_state/sync_settings.dart';
import '../data/local/watch_store.dart';
import '../data/remote/openhongguo_service.dart';
import '../data/repository/repositories.dart';
import '../models/danmaku_cue.dart';
import '../models/drama.dart';
import '../models/playback.dart';
import '../models/series_detail.dart';
import '../player/episode_head_cache.dart';
import '../player/playback_health.dart';
import '../player/playback_recovery.dart';
import '../player/player_environment.dart';
import '../player/screen_rotation.dart';
import '../player/sleep_timer.dart';
import '../player/video_output.dart';
import '../download/download_paths.dart';

import '../providers/download_providers.dart';
import '../services/download/download_store.dart';
import '../services/download/watermark_burn.dart';
import '../services/dlna/cast_controller.dart';
import '../services/dlna/cast_queue.dart';
import '../services/dlna/cast_media.dart';
import '../services/dlna/dlna_device.dart';
import '../services/tts/indonesian_tts.dart';
import '../utils/zh_ui.dart';
import '../utils/copy_title.dart';
import '../services/drama_share.dart';
import '../services/translate/translate_service.dart';
import '../providers/data_providers.dart';
import '../providers/watch_providers.dart';
import '../theme/app_colors.dart';
import '../widgets/cast_control_sheet.dart';
import '../widgets/cast_device_sheet.dart';
import '../widgets/auto_translate_text.dart';
import '../widgets/danmaku_layer.dart';
import '../widgets/danmaku_settings.dart';
import '../widgets/player_actions_sheet.dart';
import '../widgets/player_sheet_header.dart';
import '../widgets/player_sleep_timer.dart';
import '../widgets/poster_artwork.dart';

part 'player_cast_part.dart';

/// Membuka halaman putar.
///
/// Mengembalikan true berarti halaman putar keluar karena "timer": pemanggil tidak boleh lanjut memulihkan pemutarannya sendiri
///(misal pemutar yang ter-embed dalam feed "Nonton Drama"). Pengguna kembali manual, atau drama belum tayang dan tidak dibuka
/// mengembalikan false.
Future<bool> openPlayer(
  BuildContext context,
  Drama drama, {
  int episodeNumber = 1,
  bool assumePlayable = false,
  PlayerEnvironment environment = PlayerEnvironment.live,
  String? localEpisodeId,
}) async {
  // Episode yang sedang dijadwalkan / belum tayang tidak memiliki episode, API episode akan mengembalikan hasil kosong, SDK akan menganggapnya
  // Kesalahan"perangkat anonim terbatas" (diuji, musim baru drama multi-musim menampilkan"Total 0 episode"). Diblokir di sini.
  // Jika episode pertama sudah diputar secara real, dapat menggunakan assumePlayable untuk melewati fallback ini.
  // Pemutaran offline dengan localEpisodeId tidak memeriksa API episode, lewati fallback.
  if (!assumePlayable &&
      localEpisodeId == null &&
      drama.episodes <= 0) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(const SnackBar(content: Text('Drama ini belum tayang, segera hadir')));
    return false;
  }
  final bool? closedBySleepTimer = await Navigator.of(context).push<bool>(
    PageRouteBuilder<bool>(
      transitionDuration: const Duration(milliseconds: 220),
      reverseTransitionDuration: const Duration(milliseconds: 180),
      pageBuilder:
          (
            BuildContext context,
            Animation<double> animation,
            Animation<double> secondaryAnimation,
          ) {
            return PlayerScreen(
              drama: drama,
              episodeNumber: episodeNumber,
              environment: environment,
              localEpisodeId: localEpisodeId,
            );
          },
      transitionsBuilder:
          (
            BuildContext context,
            Animation<double> animation,
            Animation<double> secondaryAnimation,
            Widget child,
          ) {
            return FadeTransition(opacity: animation, child: child);
          },
    ),
  );
  return closedBySleepTimer ?? false;
}

/// Halaman putar imersif: setelah resolve alamat pemutaran nyata (termasuk kunci enkripsi) diputar dengan media_kit.
///
/// Mode output render dipilih menurut platform ([defaultVideoOutputMode]): Android memakai
/// [VideoOutputMode.embed] (MediaCodec langsung ke Surface, vo=gpu milik mpv di
/// Di emulator Android tidak bisa membuat konteks GL); platform desktop seperti Windows memakai
/// [VideoOutputMode.texture] (render API render tekstur, vo=gpu akan memunculkan
/// jendela native).
///
/// Shortcut keyboard desktop (CallbackShortcuts dipasang dalam cakupan halaman ini, hilang saat route dimusnahkan):
/// ↑/PgUp episode sebelumnya, ↓/PgDn episode berikutnya, spasi putar/jeda, ← mundur cepat,
/// → klik maju cepat / tekan lama kecepatan sementara (lepas memulihkan, lihat [_handleArrowRight]),
/// M toggle mute, F toggle layar penuh (di Windows jendela penuh), Esc keluar dari layar penuh,
/// Kombinasi boss key (default Ctrl+Alt+B, bisa diubah di setelan; issue #159:
/// menyembunyikan/memulihkan jendela dan auto pause/lanjut menurut preferensi).
///
/// Mendukung pergantian multi-tingkat kualitas (dispose membangun ulang seluruh rantai, menghindari layar hitam karena reuse Surface)
/// Bersama pengaturan kecepatan (tetap setelah ganti episode / ganti kualitas).
class PlayerScreen extends ConsumerStatefulWidget {
  const PlayerScreen({
    super.key,
    required this.drama,
    this.episodeNumber = 1,
    this.environment = PlayerEnvironment.live,
    this.localEpisodeId,
  });

  final Drama drama;
  final int episodeNumber;

  /// Titik masuk untuk pemutaran offline saat halaman unduhan dimuat dinginkan: tentukan episodeId untuk episode ini, daftar episode tidak bisa diambil
  /// cari file lokal berdasar itu dan putar langsung (fitur online seperti episode berikutnya tetap tidak tersedia, ini degradasi yang diharapkan).
  final String? localEpisodeId;

  /// Ketergantungan pemutar: clock dan pemutar factory. Widget test tidak memiliki library media_kit asli,
  /// Gunakan ini untuk memasukkan pemutar palsu dan jam palsu.
  final PlayerEnvironment environment;

  @override
  ConsumerState<PlayerScreen> createState() => _PlayerScreenState();
}

/// Satu slot "status terlihat + auto-hide saat idle timeout".
///
/// Control layer dan badge unlock memakai satu set start-stop timer, pemeriksaan syarat dan pintu masuk show/hide yang sama, menghindari memelihara dua set
/// Logika timer hampir identik; pembacaan-penulisan status konkret dan syarat bisa-disembunyikan di-inject pemanggil.
class _AutoHideSlot {
  _AutoHideSlot({
    required this.readVisible,
    required this.writeVisible,
    required this.canHide,
    required this.delay,
  });

  final bool Function() readVisible;
  final void Function(bool visible) writeVisible;
  final bool Function() canHide;
  final Duration Function() delay;
  Timer? _timer;

  void cancel() {
    _timer?.cancel();
    _timer = null;
  }

  void schedule() {
    cancel();
    if (!canHide()) return;
    _timer = Timer(delay(), () {
      _timer = null;
      if (canHide()) {
        writeVisible(false);
      }
    });
  }

  void show({bool autoHide = true}) {
    if (!readVisible()) {
      writeVisible(true);
    }
    if (autoHide) {
      schedule();
    } else {
      cancel();
    }
  }

  void hideNow() {
    cancel();
    if (readVisible()) {
      writeVisible(false);
    }
  }
}

class _PlayerScreenState extends ConsumerState<PlayerScreen>
    with SingleTickerProviderStateMixin {
  // media_kit bergantung pada library asli; lingkuan Dart murni (seperti widget test) akan melempar kesalahan saat inisialisasi,
  // Jadi saat build gagal, fallback ke "hanya UI" bukan crash.
  Player? _player;
  VideoController? _controller;

  /// Probe diagnostik untuk pemutar utama saat ini (null jika diagnostik tidak diaktifkan).
  PlayerProbe? _probe;

  /// Probe diagnostik pemutar pra-pemuatan untuk episode berikutnya di sisi desktop, dilepaskan bersama pemutar pra-pemuatan.
  PlayerProbe? _preloadProbe;

  StreamSubscription<bool>? _completedSub;
  StreamSubscription<Duration>? _positionSub;
  StreamSubscription<bool>? _playingSub;

  /// Listener error sekali saat membuka stream dengan aliran pra-ambil yang digunakan: buang cache dan coba lagi jika alamat kedaluwarsa.
  StreamSubscription<String>? _cachedOpenErrorSub;

  // Hasil parsing episode saat ini (termasuk semua kualitas) dan stream yang sedang diputar.
  PlaybackBundle? _bundle;
  StreamInfo? _currentStream;

  /// Deteksi stagnasi dan keputusan pemulihan: objek Dart murni, direset setiap kali ganti episode/ganti kualitas.
  final PlaybackHealth _health = PlaybackHealth();
  final PlaybackRecovery _recovery = PlaybackRecovery();

  /// Timer untuk deteksi stagnasi; rantai pemulihan juga akan membuka stream, melewati deteksi selama eksekusi untuk menghindari deteksi palsu.
  Timer? _stallTimer;
  bool _recoveryBusy = false;

  /// ID episode yang diuraikan saat startup ini (ID yang digunakan oleh permintaan sisi App; episodeId di bundle
  /// Diisi oleh server, mungkin kosong). Digunakan saat parsing cache dibatalkan.
  String _resolvedEpisodeId = '';

  /// cache parsing episode berdekatan: hanya cache hasil parsing, tidak membuat Player kedua.
  ///
  /// `vo=mediacodec_embed` Android di perangkat asli tidak stabil untuk dua output video, 
  /// Dua pemutar video akan merebut layar utama, ditandai dengan 'ada suara, tidak ada gambar' (masalah v1.5.0 di produksi).
  /// Parsing quota is the expensive step; caching the bundle is enough to avoid re-parsing when changing episodes.
  PlaybackBundle? _prefetchedBundle;
  int? _prefetchedEpisode;
  bool _prefetching = false;
  bool _prefetchQueued = false;
  EpisodeHeadCache? _nextHead;
  EpisodeHeadCache? _activeHead;
  bool _headPrefetchAttempted = false;

  /// Pemutaran beruntun di desktop: pramuat episode berikutnya di pemutar (dibisukan, dijeda di bingkai pertama).
  ///
  /// Hanya diaktifkan saat mesin ini adalah desktop dan tidak ada pemutar palsu yang disuntik (tes / embedding):
  /// `mediacodec_embed` Android tidak bisa dua Surface, texture desktop
  /// Pipeline bisa, saat mengganti episode, langsung ganti tekstur, tidak perlu membuka ulang pemutar saat ini.
  Player? _preloadPlayer;
  VideoController? _preloadController;
  int? _preloadEpisode;
  PlaybackBundle? _preloadBundle;
  StreamInfo? _preloadStream;
  bool _preloading = false;
  int _preloadGeneration = 0;

  /// Nomor episode yang gagal pra-muat: setelah gagal, tidak akan diulang lagi dalam episode saat ini.
  int? _preloadFailedEpisode;

  /// Setelah peningkatan jalur tekstur terjadi frame hitam: jangan mencoba pra-muat tekstur lagi di halaman ini (#149 fallback),
  /// Setelah itu, pergantian episode selalu kembali ke cache pembuka + embed buka ulang stream.
  bool _texturePreloadDisabled = false;

  /// Fallback rebuild hitam sedang berlangsung (single): menolak perubahan resolusi untuk menghindari dua jalur rebuild berjalan bersamaan.
  bool _textureBlackRebuilding = false;

  /// Jendela akhir episode digunakan bersama oleh Windows dan Android, platform desktop lainnya mempertahankan jendela 8 detik.
  Duration get _preloadLead =>
      _isWindowsPlatform || defaultTargetPlatform == TargetPlatform.android
          ? _nextEpisodeLead
          : const Duration(seconds: 8);
  static const Duration _preloadMinRemaining = Duration(seconds: 1);

  /// Fallback transisi pemutaran berantai: Saat parsing macet / bytevc2 mencoba ulang, tidak boleh terus "frame beku + tanpa kontrol".
  static const Duration _autoAdvanceTimeoutLimit = Duration(seconds: 10);
  Timer? _autoAdvanceTimeout;

  /// Interval throttle penyimpanan kemajuan pemutaran (milidetik): maksimal satu kali penulisan setiap 5 detik saat pemutaran.
  static const int _progressWriteIntervalMs = 5000;
  int _lastProgressWriteAt = 0;
  late final HistoryNotifier _history;
  late final AppLifecycleListener _lifecycle;
  bool _lookingForNextSeason = false;

  /// Kualitas terakhir yang dipilih pengguna; usahakan pertahankan level yang sama saat ganti episode.
  /// Nilai awal diambil dari halaman Pengaturan 'Kualitas default', kosong berarti otomatis (pilih ketersediaan tertinggi).
  String _preferredDefinition = preferredDefinitionNotifier.value;

  /// Kecepatan putar pengguna: nilai global (pilihan terakhir), dipertahankan saat ganti episode / ganda kualitas, tidak kembali ke 1.0.
  double _rate = playbackRateNotifier.value;

  /// Pergantian resolusi sedang berlangsung (mencegah re-entrance).
  bool _switchingQuality = false;

  /// Mode output rendering saat ini. Bawaan Android adalah mediacodec_embed; ketika decoder tidak dapat dijalankan,
  /// Fallback ke texture (soft decode + texture rendering), lihat [_rebuildWithSoftwareDecode].
  VideoOutputMode _outputMode = defaultVideoOutputMode();

  /// Sesi DLNA screen casting; null berarti tidak ada casting.
  CastController? _cast;
  bool _castLocalWasPlaying = false;

  void _rebuildForCast() {
    if (mounted) {
      setState(() {});
    }
  }

  /// Fallback decoding in progress (prevent re-entry: fallback only runs once for this page).
  bool _decodeFallbackInFlight = false;

  late int _episode;
  int _episodeCount = 0;
  List<EpisodeInfo> _episodes = const <EpisodeInfo>[];

  /// Panel pemilihan episode: pembukaan dan penutupan saling eksklusif: tahan dari klik hingga panel tertutup, klik berulang di antaranya langsung diabaikan.
  ///
  /// Membuka panel harus mengambil daftar musim dulu (saat masuk ke halaman pemutar dari beranda, detail belum di-cache, harus menunggu satu permintaan),
  /// Di jendela asinkron ini tidak ada umpan balik dari halaman, pengguna akan mengklik berulang; tanpa kunci ini, setiap klik akan dijalankan di
  /// Setelah permintaan kembali, masing-masing membuka popup, lalu saling menumpuk.
  bool _episodesSheetOpen = false;

  /// Drama yang sedang diputar untuk musim ini; seluruhnya diganti saat beralih musim (progress/koleksi dicatat berdasarkan seriesId).
  late Drama _activeDrama = widget.drama;

  /// seriesId untuk musim ini: digunakan untuk mengambil episode dan memutar, bukan widget.drama.id yang tetap.
  late String _seriesId = widget.drama.id;

  /// Putar otomatis berkelanjutan: berbagi preferensi global dengan halaman pengaturan, perubahan di satu tempat akan disimpan dan disinkronkan.
  bool _autoPlay = autoPlayNotifier.value;

  /// Mengganti otomatis pemutaran berikutnya: Status halaman ini + preferensi global diubah bersama, halaman setelan dan startup berikutnya akan mengikuti perubahan ini.
  void _setAutoPlay(bool value) {
    setState(() => _autoPlay = value);
    if (!value) _cancelNextHead();
    unawaited(saveAutoPlay(value));
  }

  /// Mencegah re-entransi saat pemutaran otomatis selesai dan beralih ke episode berikutnya (completed bisa dipicu lagi selama animasi).
  bool _autoAdvancing = false;

  /// Transisi pemutaran berantai: Bernilai true antara selesai memutar episode ini dan mulai benar-benar memutar episode berikutnya.
  ///
  /// Di akhir film, mpv akan mengirim playing(false) terlebih dahulu, logika lama menganggap ini jeda pengguna dan memaksa menampilkan
  /// Lapisan kontrol, jadi setiap transisi otomatis pemutaran berurutan akan menampilkan bilah judul dan progress bar. Gunakan ini untuk menekan
  /// Kesalahan deteksi ini, dan biarkan lingkaran pemuatan serta indikasi jeda bersama-sama mundur; berakhir saat episode berikutnya dimulai.
  bool _autoAdvanceTransition = false;

  /// Frame terakhir di akhir film: saat penayangan beruntun otomatis di desktop, ditutupi di atas layar, menutupi mpv yang membuka ulang
  /// menyebabkan layar hitam sesaat; jika gagal mengambil cuplikan, kembali ke frame hitam asli, tidak mempengaruhi pemutaran.
  ui.Image? _lastFrame;
  ui.Image? _freezeFrame;
  bool _capturingFrame = false;
  bool _loading = true;
  bool _controlsVisible = true;

  /// Tombol 'Putar/Jeda' di bilah kontrol.
  ///
  /// Dalam skenario remote, saat kontrol muncul, letakkan fokus di atasnya: pertama, ada outline fokus yang terlihat,
  /// Kedua, tombol arah bisa bergerak di dalam bilah kontrol, OK langsung klik, tidak perlu menebak lagi posisi saat ini.
  final FocusNode _playButtonFocus =
      FocusNode(debugLabel: 'player.playPause');
  bool _muted = false;
  bool _isFullscreen = false;
  static const MethodChannel _miniPlayerChannel =
      MethodChannel('apexduanju/mini_player');

  /// Kanal tombol boss key (issue #159): Windows / macOS mendaftarkan hotkey global dan menyembunyikan
  /// "window yang saat ini terlihat" (dalam mode jendela kecil adalah HWND/NSWindow kecil, bukan jendela utama);
  /// Tidak ada implementasi hotkey global di Linux, menggunakan shortcut dalam aplikasi + window_manager sebagai fallback.
  static const MethodChannel _bossKeyChannel =
      MethodChannel('apexduanju/boss_key');
  bool _bossHidden = false;

  /// Saat disembunyikan, pemutusan aktif oleh tombol boss key (lokal atau screen casting): saat dipulihkan, lanjutkan pemutusan hanya dalam kasus ini,
  /// Pengguna yang sudah berhenti tidak boleh diputar oleh boss key.
  bool _bossPausedByMe = false;
  bool _bossBusy = false;

  /// Pendaftaran hotkey global asli berhasil (Windows/macOS): sembunyikan/tampilkan melalui asli native channel.
  /// Tahu di mana jendela kecil berada; jika gagal atau platform belum terdaftar sepenuhnya, akan kembali ke window_manager.
  bool _bossNative = false;
  bool _miniPlayer = false;
  double? _miniSeekPreview;
  bool _windowBusy = false;

  /// Jendela kecil saat dalam mode layar penuh (hanya macOS yang memiliki jalur ini): layar penuh asli macOS adalah Space terpisah,
  /// Jendela utama dengan mode layar penuh tidak bisa memindahkan tampilan secara langsung, di native enter akan keluar dari layar penuh dulu baru pindah. Dart
  /// [_isFullscreen] tetap tidak berubah (sejalan dengan perilaku Windows"jendela utama tetap layar penuh"),
  /// Setelah keluar dari jendela kecil, gunakan tanda ini untuk dipulihkan ke layar penuh melalui window_manager.
  bool _miniWasFullscreen = false;

  /// macOS window always-on-top: native title bar pin (lihat macos/Runner/MainFlutterWindow.swift
  /// dari WindowPinManager), status dimiliki oleh native, konsisten dengan pin caption di Windows.
  /// Saat window tertutup, AppKit akan throttle rendering menyebabkan gambar statis dan suara berhenti, pinned untuk terus memutar.
  static const MethodChannel _windowPinChannel =
      MethodChannel('apexduanju/window_pin');
  double _volume = 1.0;
  Offset? _pointerStart;
  String? _error;

  /// Serial yang sudah berhasil dibuka (seriesId / nomor episode) , digunakan untuk membedakan 'episode saat ini dipulihkan sendiri'
  /// Sama dengan "gagal ganti episode, episode lama masih diputar di background".
  String? _openedSeriesId;
  int? _openedEpisode;

  /// Posisi pemutaran saat masuk ke status error; hanya episode saat ini yang melanjutkan pemutaran dan [_error] akan dihapus otomatis saat maju.
  Duration? _errorPosition;

  /// Danmaku episode saat ini dan tombolnya. Danmaku adalah tambahan opsional: jika gagal diambil, anggap saja tidak ada, tidak mempengaruhi pemutaran.
  List<DanmakuCue> _danmakuCues = const <DanmakuCue>[];
  String _danmakuEpisodeId = '';
  bool _danmakuOn = danmakuEnabledNotifier.value;

  /// Terjemahan Indonesia (satu per cue) untuk subtitle & sulih suara TTS.
  /// Isi terisi setelah layanan terjemahan selesai; kosong saat menunggu.
  List<DanmakuCue> _langCues = const <DanmakuCue>[];

  /// Baris subtitle Indonesia yang sedang tampil; null = sembunyi.
  final ValueNotifier<String?> _subtitleText = ValueNotifier<String?>(null);

  /// Indeks cue terakhir yang dibacakan TTS (-1 belum ada).
  int _spokenCueIndex = -1;

  /// true saat TTS sedang membacakan satu baris.
  bool _ttsSpeaking = false;

  /// true saat volume video sedang diturunkan untuk memberi ruang TTS.
  bool _ttsDucked = false;

  /// Posisi pemutaran yang digunakan oleh lapisan danmaku (diperbarui bersama position dengan streaming, interpolasi dilakukan di dalam lapisan).
  final ValueNotifier<Duration> _danmakuClock =
      ValueNotifier<Duration>(Duration.zero);

  /// Subtitle Indonesia menempel sampai cue berikutnya muncul, maksimal
  /// selama ini sejak cue muncul (ms). Tujuannya menutupi subtitle China
  /// yang menempel di video: tanpa jeda, teks China kelihatan di bawah.
  static const int kSubtitleHoldMs = 8000;

  /// Cue lebih tua dari ini dianggap basi (akibat seek ke depan) dan tidak
  /// dibacakan TTS, supaya seek tidak memicu rentetan suara tertinggal.
  static const int kTtsFreshWindowMs = 1500;

  /// Status pemutaran yang digunakan oleh lapisan danmaku: saat dijeda, danmaku berhenti bergerak untuk menghindari melampaui bilah kemajuan.
  final ValueNotifier<bool> _danmakuPlaying = ValueNotifier<bool>(false);

  /// Ukuran tampilan video saat ini: membatasi komentar berjalan di dalam gambar, ponsel mode potret tidak jatuh ke pinggir hitam/status bar.
  int _videoWidth = 0;
  int _videoHeight = 0;
  StreamSubscription<VideoParams>? _videoParamsSub;

  /// Urutan pemulaiian: setiap [_boot] bertambah, dibandingkan setelah asinkron selesai. Saat retry klik beruntun / ganti episode
  /// Bisa ada beberapa kali start bersamaan; hanya hasil start terakhir yang boleh menimpa status UI, kalau tidak start yang gagal lebih dulu
  /// Klien lama akan menimbulkan tampilan error (ada suara, tidak ada gambar, dan menampilkan pesan kesalahan) saat sudah dimulai.
  int _bootToken = 0;

  /// Tekan lama pada gambar (mobile) / tekan lama tombol → (desktop): sementara kecepatan berubah ke [_activeHoldRate]
  /// Kecepatan putar; lepaskan untuk kembali ke kecepatan asli pengguna. Tekan di desktop → maju 5 detik seperti biasa.
  /// Fast-forward/rewind ditangani oleh geser kiri/kanan dan tombol keyboard ←/→, tekan lama tidak lagi melakukan langkah 10 detik.
  bool _holdSpeedActive = false;
  static const double _holdRate = 2.0;
  static const double _holdRateHigh = 3.0;

  /// Kecepatan tekan lama harus lebih cepat dari kecepatan saat ini, jika tidak, tekan lama di 2.5x/3x akan memperlambat.
  /// 3x+ mengambil tingkat berikutnya dari tabel bersama; ke tingkat atas (6x) tetap kecepatan asli——tetap memakan
  /// Tekan lama, desktop melepaskan tangan tidak bisa menambahkan sekali ketukan untuk maju cepat.
  double get _activeHoldRate {
    if (_rate < _holdRate) {
      return _holdRate;
    }
    if (_rate < _holdRateHigh) {
      return _holdRateHigh;
    }
    for (final double rate in kPlaybackRateOptions) {
      if (rate > _rate) {
        return rate;
      }
    }
    return _rate;
  }

  /// Langkah cepat maju/mundur tunggal desktop ←/→.
  static const Duration _keyboardSeekStep = Duration(seconds: 5);

  /// Desktop tekan lama → tombol: tahan lebih dari durasi tertentu untuk masuk ke kecepatan putar sementara; lepaskan jika kurang dari durasi tersebut
  /// Dianggap sebagai 'ketukan', maju cepat 5 detik seperti biasa ([_keyboardSeekStep]).
  static const Duration _keyboardHoldThreshold = Duration(milliseconds: 450);

  /// Timer untuk deteksi tekan lama pada tombol. ← Tombol tidak berubah di mobile.
  Timer? _arrowRightHoldTimer;

  /// Penentuan seragam untuk tombol desktop → ditekan/dilepas: tekan = cepat maju, tekan lama = kecepatan putar sementara.
  /// Hanya di sini yang menangani →, CallbackShortcuts tidak lagi menangani → (lihat [_shortcutBindings]),
  /// Jika tidak, auto-repeat saat menahan akan membuat fast-forward menjadi berantakan.
  bool _handleArrowRight(KeyEvent event) {
    if (event.logicalKey != LogicalKeyboardKey.arrowRight) {
      return false;
    }
    // Popup (pilih episode/kualitas/kecepatan putar) adalah rute independen, saat dibuka → tidak dikelola oleh halaman ini,
    // Tetap konsisten dengan semantik jeda di CallbackShortcuts.
    final ModalRoute<Object?>? route = _route;
    if (route == null || !route.isCurrent) {
      // Tekan lama terganggu oleh popup: timer dibatalkan, kecepatan putar direset,KeyUp juga tidak boleh mengompensasi pemutaran cepat.
      _arrowRightHoldTimer?.cancel();
      _arrowRightHoldTimer = null;
      if (_holdSpeedActive) {
        _stopHoldSpeed();
      }
      return false;
    }
    if (event is KeyRepeatEvent) {
      return true; // Sistem otomatis mengulangi saat ditekan lama, diabaikan.
    }
    if (event is KeyDownEvent) {
      if (_arrowRightHoldTimer != null) {
        return true; // Sudah ada satu penekanan yang belum selesai, diabaikan.
      }
      _arrowRightHoldTimer = Timer(_keyboardHoldThreshold, () {
        _arrowRightHoldTimer = null;
        _startHoldSpeed();
      });
      return true;
    }
    if (event is KeyUpEvent) {
      _arrowRightHoldTimer?.cancel();
      _arrowRightHoldTimer = null;
      if (_holdSpeedActive) {
        _stopHoldSpeed();
      } else {
        // Durasi tekan belum melewati ambang: artinya klik, bukan tekan lama.
        _seekBy(_keyboardSeekStep);
      }
      return true;
    }
    return false;
  }

  /// Geser kiri-kanan atur progress: saat men-drag terus memperbarui posisi target (lebar layar penuh = durasi episode penuh) , 
  /// Lepas seek untuk submit.
  bool _scrubbing = false;
  Duration _scrubTarget = Duration.zero;

  /// Geser atas/bawah untuk ganti episode: pergerakan ikut jari dan pengendali animasi.
  /// [_swipeDirection] 1 = episode berikutnya (masuk dari bawah), -1 = episode sebelumnya (masuk dari atas).
  double _swipeDy = 0;
  int _swipeDirection = 0;
  int _swipeToken = 0;
  late final AnimationController _swipeController;
  Animation<double>? _swipeAnimation;

  /// Fallback hardware untuk spasi putar/jeda: setelah klik kontrol, fokus akan jatuh ke tombol,
  /// CallbackShortcuts tidak berfungsi (spasi jadi 'tekan tombol yang difokuskan') ; 
  /// HardwareKeyboard processor diutamakan dari chain fokus, jamin spasi berfungsi di bawah fokus apa pun
  /// Semua mengganti pemutar. Hanya mengambil alih saat rute halaman pemutar berada di puncak stack.
  ModalRoute<Object?>? _route;
  bool _handleKeyEvent(KeyEvent event) {
    // Desktop: tombol → ditangani secara eksklusif oleh tekan lama (tekan cepat untuk maju cepat / tekan lama untuk kecepatan putar sementara).
    // Gunakan deteksi desktop sejati: TV juga Android, saat layar lebar _isMobilePlatform adalah
    // false, jika diatur sebagai 'desktop' (bukan mobile), tombol → dari remote TV akan disalahartikan sebagai maju cepat.
    if (_isDesktopPlatform && _handleArrowRight(event)) {
      return true;
    }
    // Tombol lain hanya merespons tekan;KeyUp tidak diproses - kalau tidak, tekan sekali ganti, lepas lagi ganti lagi,
    // Manifests as 'briefly changes state then changes back'.
    if (event is! KeyDownEvent) {
      return false;
    }
    final bool isSpace = event.logicalKey == LogicalKeyboardKey.space;
    final bool isConfirm =
        event.logicalKey == LogicalKeyboardKey.select ||
        event.logicalKey == LogicalKeyboardKey.enter;
    if (!isSpace && !isConfirm) {
      return false;
    }
    final ModalRoute<Object?>? route = _route;
    if (route == null || !route.isCurrent) {
      return false;
    }
    // Saat kontrol terlihat, tombol 'OK' diberikan ke kontrol yang difokuskan (default di tombol putar/jeda),
    // Jangan ambil alih di sini, jika tidak status akan berubah lagi setiap kali tombol diklik.
    //
    // Pengecualian spasi: ini adalah shortcut keyboard, harus dikonsumsi di sini. Tata letak compact di ponsel
    // Tanpa tombol putar/jeda di bagian bawah, fokus tidak bisa kembali ke kontrol—setelah jeda, kontrol muncul kembali,
    // Tidak ada tempat untuk fokus, menekan spasi kedua tidak bereaksi (pada keyboard eksternal terlihat seperti sekali tekan tidak bisa memutar).
    //
    // Tapi fokus benar-benar di tombol putar/jeda, spasi harus dilepaskan ke tombol: HardwareKeyboard
    // Processor dan ActivateIntent dari chain focus masing-masing akan memotong sekali (di desktop keduanya terpicu),
    // Manifests as 'press space to play once then stop, press again to play once then stop'. Button gets focus when clicked,
    // Jadi path ini sangat umum.
    if (isSpace && _playButtonFocus.hasFocus) {
      return false;
    }
    if (!isSpace && _controlsVisible && !_controlsLocked) {
      return false;
    }
    // Harus dikonsumsi di sini (return true): HardwareKeyboard handler berjalan sebelum fokus chain,
    // Setelah mengembalikan true, tombol yang difokuskan tidak akan menerima 'konfirmasi' ini. Sebelumnya secara bersamaan
    // Ada satu di CallbackShortcuts, artinya satu tombol menekan dua kali status pemutaran — lalu
    // Sepertinya 'tekan OK untuk jeda, tekan lagi tidak kembali'.
    _togglePlay();
    return true;
  }

  /// Scroll mouse untuk mengganti episode: jumlah scroll yang terakumulasi melebihi ambang batas untuk memicu, dengan cooldown untuk mencegah pergantian berlebihan saat scroll satu grid.
  double _wheelAccum = 0;
  DateTime _lastWheelAt = DateTime.fromMillisecondsSinceEpoch(0);
  void _handleWheelSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent || (_isWindowsPlatform && _controlsLocked)) {
      return;
    }
    final DateTime now = DateTime.now();
    _wheelAccum += event.scrollDelta.dy;
    if (_wheelAccum.abs() < 90 ||
        now.difference(_lastWheelAt) < const Duration(milliseconds: 350)) {
      return;
    }
    final int direction = _wheelAccum > 0 ? 1 : -1;
    _wheelAccum = 0;
    _lastWheelAt = now;
    if (direction > 0) {
      _playNext();
    } else {
      _playPrevious();
    }
  }

  /// Penundaan otomatis penyembunyian lapisan kontrol: 3 detik untuk desktop; 2 detik untuk mobile.
  static const Duration _controlsAutoHideDelay = Duration(seconds: 3);
  static const Duration _mobileControlsAutoHideDelay = Duration(seconds: 2);

  /// Jeda auto-hide badge unlock: desktop dan mobile diseragamkan 5 detik.
  static const Duration _unlockAutoHideDelay = Duration(seconds: 5);

  /// Pointer yang saat ini ditekan: saat menahan tombol atau menggeser slider, lapisan kontrol/ikon kunci tidak disembunyikan secara otomatis.
  final Set<int> _activePointers = <int>{};

  Duration get _controlsAutoHideDuration => _isMobilePlatform
      ? _mobileControlsAutoHideDelay
      : _controlsAutoHideDelay;

  late final _AutoHideSlot _controlsHide = _AutoHideSlot(
    readVisible: () => _controlsVisible,
    writeVisible: _setControlsVisible,
    canHide: () => _canAutoHideControls,
    delay: () => _controlsAutoHideDuration,
  );

  void _setControlsVisible(bool visible) {
    if (!mounted || _controlsVisible == visible) {
      return;
    }
    setState(() => _controlsVisible = visible);
  }

  /// Apakah syarat untuk otomatis menyembunyikan lapisan kontrol terpenuhi.
  ///
  /// Hanya periksa status, tidak peduli apakah timer sudah dijalankan.
  bool get _canAutoHideControls =>
      _controlsVisible &&
      !_portraitAlwaysVisible &&
      _playing &&
      !_scrubbing &&
      _miniSeekPreview == null &&
      _activePointers.isEmpty &&
      _playerRouteCurrent &&
      !_controlsLocked;

  void _cancelControlsHide() => _controlsHide.cancel();

  /// Atur lapisan kontrol untuk menyembunyikan secara otomatis.
  ///
  /// Mobile dan desktop disatukan: setelah 2 detik pemutaran (desktop 3 detik) disembunyikan;
  /// Status jeda, tekan/tahan, atau dialog terbuka tidak disembunyikan, lihat [_canAutoHideControls].
  void _scheduleControlsHide() => _controlsHide.schedule();

  void _showControls({bool autoHide = true}) =>
      _controlsHide.show(autoHide: autoHide);

  void _hideControlsNow() => _controlsHide.hideNow();

  /// Timer "penambahan" untuk jeda di akhir film: media_kit selesai mengirim playing(false), pada saat ini belum bisa
  /// Menentukan apakah selesai diputar atau dijeda oleh pengguna. Tekan dulu 350ms, saat completed tiba dibatalkan; jika benar-benar tidak selesai diputar
  /// (misalnya, setelah drag ke akhir episode dan manual pause) lalu menampilkan lapisan kontrol.
  Timer? _pendingControlsReveal;
  bool _playing = false;

  /// Saat manual beralih episode (swipe atas / tombol episode berikutnya / panel pemilihan episode / roda / tombol pintas), apakah harus mempertahankan
  /// Lapisan kontrol disusun.
  ///
  /// Saat pergantian episode, pemutar akan mengirim playing(false) dulu, menangani jeda pengguna akan memunculkan lapisan kontrol.
  /// Lapisan kontrol seharusnya sudah terlipat sebelum pergantian episode (lihat [_playNext]), jadi jangan tampilkan saat jeda;
  /// Terlihat sebelum pergantian episode (pengguna sedang berinteraksi) maka ditampilkan normal. Hanya saat proses streaming ([_loading])
  /// Masa berlaku: gagal memulai atau setelah memulai kembali ke 'jeda selalu tampil'.
  bool _switchKeepsControlsHidden = false;

  bool get _pauseByEpisodeSwitch =>
      _switchKeepsControlsHidden && _loading;

  /// Kunci lapisan kontrol (mencegah sentuhan yang tidak sengaja): setelah dikunci, semua gestur gambar dan lapisan kontrol dinonaktifkan,
  /// Jendela Windows dan mode lanskap di seluler menyediakan akses.
  bool _controlsLocked = false;
  bool _unlockVisible = false;
  bool _playerRouteCurrent = true;

  late final _AutoHideSlot _unlockHide = _AutoHideSlot(
    readVisible: () => _unlockVisible,
    writeVisible: _setUnlockVisible,
    canHide: () => _canAutoHideUnlockBadge,
    delay: () => _unlockAutoHideDelay,
  );

  void _setUnlockVisible(bool visible) {
    if (!mounted || _unlockVisible == visible) {
      return;
    }
    setState(() => _unlockVisible = visible);
  }

  bool get _desktopFullscreen =>
      _isWindowFullscreenPlatform && _isFullscreen && !_miniPlayer;

  /// Apakah syarat untuk otomatis menyembunyikan ikon terkunci terpenuhi.
  ///
  /// Menggunakan model "aktif + timeout" yang sama dengan lapisan kontrol: dalam keadaan terkunci, aktivitas apa pun menampilkan dan
  /// Reset timer; hanya menyembunyikan dengan timeout [_unlockAutoHideDelay] saat diputar, dijeda dengan kontrol bar
  /// Selalu tampil; pointer diam di ikon tidak membekukan timer, lapisan terbuka/pointer ditekan tidak disembunyikan.
  bool get _canAutoHideUnlockBadge =>
      _controlsLocked &&
      _unlockVisible &&
      _playing &&
      _activePointers.isEmpty &&
      _playerRouteCurrent;

  void _cancelUnlockHide() => _unlockHide.cancel();
  void _scheduleUnlockHide() => _unlockHide.schedule();

  /// Saat pengguna aktif tampilkan/pertahankan ikon terbuka dan reset timer tersembunyi.
  void _showUnlockBadge({bool autoHide = true}) {
    if (!_controlsLocked) return;
    _unlockHide.show(autoHide: autoHide);
  }

  void _hideUnlockBadgeNow() => _unlockHide.hideNow();

  /// Penutupan otomatis: saat hitung mundur selesai atau episode selesai, hentikan pemutaran dan keluar, lihat [_closeForSleepTimer].
  late final SleepTimer _sleepTimer = SleepTimer(
    now: widget.environment.now,
    onElapsed: _closeForSleepTimer,
  );

  /// Keluar dari halaman untuk penutupan otomatis hanya dijalankan sekali (event flow completed dan callback waktu habis mungkin tiba secara berurutan).
  bool _sleepTimerClosing = false;

  /// Apakah tata letak layar penuh mode lanskap saat ini (berlaku jika permintaan layar penuh atau rotasi fisik).
  bool get _isWideLayout =>
      _isFullscreen ||
      MediaQuery.orientationOf(context) == Orientation.landscape;

  /// Status layar penuh yang menjadi dasar ikon/teks tombol layar penuh.
  ///
  /// Tidak bisa langsung menggunakan [_isWideLayout]: jendela Windows itu sendiri adalah jendela lebar, selalu true,
  /// Jadi ikon masuk/keluar layar penuh tidak berubah (masalah yang sesungguhnya dihadapi pengguna desktop). Mode layar penuh Windows adalah
  /// Full-screen level window, hanya mengenali [_isFullscreen]; full-screen di platform lain diwujudkan dengan paksa mode lanskap,
  /// Setelah rotasi fisik juga tetap dalam keadaan layar penuh, gunakan [_isWideLayout].
  bool get _fullscreenIndicator =>
      _isWindowFullscreenPlatform ? _isFullscreen : _isWideLayout;

  /// Apakah menggunakan tata letak pemutaran potret di perangkat seluler.
  ///
  /// Gunakan [defaultTargetPlatform] bukan [Platform.isWindows]: desktop saat runtime masih
  /// Gunakan layout asli, sehingga widget test bisa langsung menutupi cabang mobile. desktop macOS/Linux tidak termasuk
  /// Cakupan rilis, ditangani seperti desktop.
  /// Tablet (shortestSide ≥ 600) tidak dianggap ponsel: konsisten dengan versi desktop Windows
  /// Tata letak—bar kontrol penuh di bawah, panel episode berikutnya; tidak ada kolom kapsul kanan dan geser vertikal.
  bool get _isMobilePlatform =>
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS) &&
      MediaQuery.sizeOf(context).shortestSide < 600;

  /// Mode layar penuh di Android menggunakan 'layar lebar palsu' (issue #160): kunci orientasi layar tegak, seluruh pohon aplikasi
  /// Rotasi 90°, jendela tidak ter-resize—saat meminta mode lanskap ke sistem, mesin harus memutar permukaan
  /// resize fence for several seconds (reports 7–8 second lag on certain models). iOS and large-screen Android
  /// (tablet/TV, memang sudah memakai layout lebar) mempertahankan jalur lanskap sistem semula.
  bool get _useRotatedFullscreen =>
      !kIsWeb &&
      defaultTargetPlatform == TargetPlatform.android &&
      _isMobilePlatform;

  /// Desktop yang sebenarnya.
  ///
  /// Tidak bisa menggunakan `!_isMobilePlatform` sebagai "Desktop": TV juga Android, tetapi sisi terpendek layar
  /// ≥600, falls into "Seperti desktop" branch—thus second preloaded player (texture soft-decode)
  /// Screenshot akhir episode dan logika desktop lainnya dijalankan di TV. Yang pertama langsung menyebabkan dua pemutar
  /// Suara keluar bersamaan, CPU digandakan; yang kedua ini pasti gagal di bawah mediacodec_embed, dan akan mencoba ulang setiap frame.
  bool get _isDesktopPlatform =>
      defaultTargetPlatform == TargetPlatform.macOS ||
      defaultTargetPlatform == TargetPlatform.windows ||
      defaultTargetPlatform == TargetPlatform.linux;

  /// Saat dalam mode layar penuh di mobile, tombol kembali perlu mengembalikan mode potret dulu sebelum keluar dari halaman.
  ///
  /// Jangan dicegat sistem akan langsung pop: halaman detail dirender satu frame dengan layout lebar lanskap terlebih dahulu, kemudian sistem memutar
  /// Animasi + mode potret menyusun ulang penuh di transisi halaman, hasilnya adalah 'kembali macet, kedip sekali tampilan tablet'.
  bool get _backNeedsPortraitExit =>
      _isMobilePlatform && !_isWindowFullscreenPlatform && !_miniPlayer && _isFullscreen;

  /// Kembalikan orientasi dan status bar ke mode potret sebelum kembali, dan tunggu sistem benar-benar kembali ke mode potret.
  ///
  /// Putar arah MediaQuery (maks 1.2 detik), biarkan dua frame lagi setelah rotasi selesai agar halaman detail
  /// Selesaikan tata letak potret terlebih dahulu, saat di-pop, ia akan menerima transisi dalam mode potret, tanpa lagi memiliki frame lanskap.
  Future<void> _restorePortraitBeforePop() async {
    // Palsu lanskap (issue #160) pertama-tama reset rotasi pohon: jika tidak direset, MediaQuery menjadi
    // Ukuran virtual yang ditransposisi, polling tidak akan pernah menunggu 'mode potret', sia-sia menghabiskan 1.2 detik,
    // Dan transisi keluar akan membawa seluruh pohon berotasi.
    _resetScreenRotationIfAny();
    if (_isFullscreen) {
      _isFullscreen = false;
      if (mounted) {
        setState(() {});
      }
    }
    SystemChrome.setPreferredOrientations(<DeviceOrientation>[
      DeviceOrientation.portraitUp,
    ]);
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    final Stopwatch elapsed = Stopwatch()..start();
    while (elapsed.elapsed < const Duration(milliseconds: 1200)) {
      if (!mounted) {
        return;
      }
      if (MediaQuery.orientationOf(context) == Orientation.portrait) {
        break;
      }
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    await Future<void>.delayed(const Duration(milliseconds: 120));
  }

  /// apakah mengaktifkan implementasi pramuat dua jalur untuk pemutaran berkelanjutan tanpa jeda.
  ///
  /// Hanya desktop dan tidak memainkan pemutar palsu: tes widget tidak memiliki decoder asli, pemutar palsu yang disuntikkan
  /// Juga tidak boleh benar-benar membuka satu jalur lagi. Android telah menutup pintu ini (alasan lihat
  /// [seamlessPreloadEnabledForPlatform]), untuk penayangan beruntun menggunakan jalur utama embed + pemanasan awal pembukaan.
  bool get _seamlessPreloadEnabled =>
      seamlessPreloadEnabledForPlatform(defaultTargetPlatform) &&
      !_texturePreloadDisabled &&
      widget.environment.platformPlayerFactory == null &&
      _prefetchEnabled;

  bool get _prefetchEnabled =>
      _kEnablePrefetch && (!_isWindowsPlatform || windowsPreloadEnabled);

  void _toggleWindowsPreload() {
    setState(() {
      unawaited(saveWindowsPreload(!windowsPreloadEnabled));
      _disposePreload();
      _clearPrefetch();
      _preloadFailedEpisode = null;
    });
    if (windowsPreloadEnabled && !_loading) {
      unawaited(_prefetchNext());
    }
  }

  /// Jendela Windows dan perangkat seluler (termasuk mode potret, issue #161) dapat mengunci lapisan kontrol.
  bool get _lockAvailable => _isWindowsPlatform || _isMobilePlatform;

  /// Mode kontrol bar selalu tampil (pengaturan putar): hanya efektif untuk ponsel mode potret, tidak berlaku untuk mode lanskap/full-screen/pintu kecil.
  bool get _portraitAlwaysVisible =>
      _isMobilePlatform &&
      !_isWideLayout &&
      !_miniPlayer &&
      portraitControlsModeNotifier.value ==
          PortraitControlsMode.alwaysVisible;

  /// Gestur lama: mode potret klik sekali untuk jeda dan tampilkan bilah kontrol (pengguna dapat mengubah pilihan di pengaturan putar).
  bool get _portraitPauseOnSingleTap =>
      portraitControlsModeNotifier.value ==
      PortraitControlsMode.pauseWithControls;

  void _onMouseHover(PointerEvent event) {
    if (_controlsLocked) {
      _showUnlockBadge();
      return;
    }
    _showControls();
  }

  /// Penambahan untuk jeda di akhir film: tekan sebentar, tunggu completed untuk memastikan apakah akan masuk ke penayangan beruntun otomatis.
  ///
  /// Jika dalam 350ms tidak masuk transisi pemutaran beruntun (user men-scroll ke akhir episode kemudian jeda), berarti jeda ini tidak
  /// Saat pergantian episode, lapisan kontrol harus muncul normal, jika tidak pengguna tidak bisa melanjutkan.
  void _scheduleControlsReveal() {
    _pendingControlsReveal?.cancel();
    _pendingControlsReveal = Timer(const Duration(milliseconds: 350), () {
      _pendingControlsReveal = null;
      if (!mounted || _playing || _autoAdvanceTransition) {
        return;
      }
      _showControls(autoHide: false);
    });
  }

  /// Klik sekali pada gambar: beralih status pemutaran.
  ///
  /// Desktop mempertahankan semantik mouse (klik langsung ganti putar/jeda, tanpa delay klik ganda);
  /// Touch/touchscreen tap source routing through [_handleScreenTapUp].
  void _onDesktopTap() {
    _togglePlay();
  }

  /// Touch/touchscreen (including inverted stylus) is direct input, not desktop mouse semantics.
  bool _isDirectPointerKind(PointerDeviceKind kind) =>
      kind == PointerDeviceKind.touch ||
      kind == PointerDeviceKind.stylus ||
      kind == PointerDeviceKind.invertedStylus;

  /// Sentuhan Windows akan mensintesis event mouse secara bersamaan: catat posisi input langsung terakhir,
  /// Dalam jendela [_directInputDedupeWindow] yang sangat singkat, klik mouse di posisi yang sama dianggap sebagai satu batch
  /// Sintesis peristiwa dan diabaikan. Jendela tidak boleh melebihi jendela penentukan klik ganda: Windows akan memindahkan koordinat mouse ke
  /// Touch position, too wide a time window will mistakenly swallow subsequent real mouse clicks at same position. One real touch
  /// Hanya abaikan satu kali klik mouse sintetis.
  static const Duration _directInputDedupeWindow = Duration(milliseconds: 50);
  static const double _directInputDedupeDistance = 24;
  Timer? _directInputDedupeTimer;
  Offset? _lastDirectInputPos;

  void _recordDirectInput(Offset globalPosition) {
    _lastDirectInputPos = globalPosition;
    _directInputDedupeTimer?.cancel();
    _directInputDedupeTimer = Timer(_directInputDedupeWindow, () {
      _directInputDedupeTimer = null;
      _lastDirectInputPos = null;
    });
  }

  bool _isRecentDirectInput(Offset globalPosition) {
    final Offset? pos = _lastDirectInputPos;
    if (pos == null) {
      return false;
    }
    return (globalPosition - pos).distance <= _directInputDedupeDistance;
  }

  void _consumeDirectInputDedupe() {
    _directInputDedupeTimer?.cancel();
    _directInputDedupeTimer = null;
    _lastDirectInputPos = null;
  }

  /// Jendela untuk mendeteksi double klik. Lebar sedikit lebih dari 300ms default Flutter: untuk kecepatan tangan yang lebih lambat atau perangkat input yang lebih lambat.
  /// Ada delay: 300ms akan mengubah klik dua kali menjadi dua kali klik sekali — di mode lanskap ini muncul sebagai kontrol bar
  /// "play-pause" (tidak terlihat pergantian), mode potret menampilkan "play-pause".
  static const Duration _doubleTapWindow = Duration(milliseconds: 320);
  Timer? _pendingTapTimer;
  DateTime? _lastTapAt;
  Offset? _lastTapPos;

  void _cancelPendingTouchTap() {
    _pendingTapTimer?.cancel();
    _pendingTapTimer = null;
    _lastTapAt = null;
    _lastTapPos = null;
  }

  /// Urutan klik yang konsisten untuk gambar: arahkan berdasarkan sumber PointerEvent.
  ///
  /// - Mouse: Segera beralih putar/jeda (semantik desktop); klik mouse nyata akan membatalkan yang belum
  ///   Klik tunggu sentuhan, hindari delay klik sentuhan menimpa hasil operasi mouse;
  /// - Sentuh/stilus: tunda [_doubleTapWindow] untuk menentukan klik tungga/dobel. Desktop sentuh,
  ///   Tablet Android dan mode landscape ponsel: reuse "klik untuk tampilkan/sembunyikan kontrol, klik ganda untuk putar/jeda";
  ///   Ponsel mode portrait: 3 tingkat pengaturan layar (lihat [_onScreenSingleTap]);
  /// - Windows: penggabungan sentuh mouse di Windows didedup ber lokasi & jendela waktu, sentuhan asli diutamakan;
  /// - Kunci di `onTapUp` langsung tampilkan ikon unlock, tidak masuk method ini.
  void _handleScreenTapUp(TapUpDetails details) {
    final DateTime now = DateTime.now();
    final bool directInput = _isDirectPointerKind(details.kind);
    if (!directInput && _isRecentDirectInput(details.globalPosition)) {
      // Windows touch composite mouse clicks: pass to real touch event handler to avoid same
      // Single trigger oleh touch dan synthetic mouse masing-masing sekali.
      _consumeDirectInputDedupe();
      return;
    }
    if (!directInput) {
      _cancelPendingTouchTap();
      _onDesktopTap();
      return;
    }
    _recordDirectInput(details.globalPosition);
    // Di mode potret (bukan arsip lama) memiliki semantik yang sama dengan mode lanskap (klik untuk tampilkan/sembunyikan, klik ganda untuk beralih pemutaran), jadi digabungkan ke dalam satu flag.
    final bool touchControlsMode =
        !_isMobilePlatform || _isWideLayout || !_portraitPauseOnSingleTap;
    final bool isDouble =
        _pendingTapTimer != null &&
        _lastTapAt != null &&
        now.difference(_lastTapAt!) < _doubleTapWindow &&
        _lastTapPos != null &&
        (details.localPosition - _lastTapPos!).distance < 96;
    _pendingTapTimer?.cancel();
    if (isDouble) {
      _pendingTapTimer = null;
      _lastTapAt = null;
      _lastTapPos = null;
      _onScreenDoubleTap(touchControlsMode: touchControlsMode);
      return;
    }
    _lastTapAt = now;
    _lastTapPos = details.localPosition;
    _pendingTapTimer = Timer(_doubleTapWindow, () {
      _pendingTapTimer = null;
      _lastTapAt = null;
      _lastTapPos = null;
      _onScreenSingleTap(touchControlsMode: touchControlsMode);
    });
  }

  /// Touch/touchscreen single-click semantics:
  /// - Desktop sentuh, tablet Android dan ponsel mode landscape (konvensi video panjang): hanya tampilkan/sembunyikan
  ///   Kontrol bar; status jeda selalu tampil, tidak merespons penutupan;
  /// - Ponsel mode portrait (3 tingkat pengaturan, issue #161): selalu tampil—klik toggle putar/jeda,
  ///   Kontrol layer tetap tampil (tidak menggunakan fallback klik ganda, kontrol layer tampil saat klik jeda paling langsung);
  ///   Klik tampil tanpa jeda—toggle tampil/sembunyi, tidak berhenti memutar (sama dengan landscape ke cabang bawah);
  ///   Klik jeda dan tampil (versi lama)—tampilkan kontrol bar dan toggle status putar.
  void _onScreenSingleTap({required bool touchControlsMode}) {
    if (!mounted || _controlsLocked) {
      return;
    }
    if (_portraitAlwaysVisible) {
      _showControls(autoHide: false);
      _togglePlay();
      return;
    }
    if (touchControlsMode) {
      if (!_playing) {
        _showControls(autoHide: false);
        return;
      }
      if (_controlsVisible) {
        _hideControlsNow();
      } else {
        _showControls();
      }
      return;
    }
    _showControls(autoHide: false);
    _togglePlay();
  }

  /// Touch/touchscreen double-click semantics: desktop touch screen, mobile landscape/portrait non-old episode toggle play/pause;
  /// Dua kali klik tidak ada aksi di mode potret lama (satu kali klik sudah menangani pemutaran).
  void _onScreenDoubleTap({required bool touchControlsMode}) {
    if (!mounted || _controlsLocked) {
      return;
    }
    if (touchControlsMode) {
      _togglePlay();
    }
  }

  /// Menggunci/membuka kunci lapisan kontrol. Saat terkunci, lapisan kontrol segera disembunyikan, timer disembunyikan dihentikan, dan tombol buka kunci ditampilkan.
  /// Badge disembunyikan otomatis setelah 'Aktivitas + 5 detik timeout'; badge diciutkan saat dibuka kunci.
  void _toggleLock() {
    final bool locking = !_controlsLocked;
    setState(() {
      _controlsLocked = locking;
    });
    if (locking) {
      _activePointers.clear();
      _hideControlsNow();
      _showUnlockBadge();
    } else {
      _activePointers.clear();
      _hideUnlockBadgeNow();
      // Setelah dibuka kunci, tampilkan kontrol bar sekali lagi sebagai umpan balik; saat diputar, disembunyikan secara otomasi berdasarkan batas waktu platform saat ini,
      // Tetap terlihat saat di-pause.
      _showControls();
    }
  }

  /// Apakah episode ini sudah diputar hingga akhir.
  ///
  /// media_kit saat selesai memutar**pertama**kali mengirim playing(false),**kemudian**completed(true)
  /// (Lihat test/support/fake_platform_player.dart), jadi tidak bisa hanya melihat
  /// [PlayerState.completed]; jika posisi sudah di akhir episode, perlakukan seperti selesai diputar.
  bool get _atEpisodeEnd {
    final Player? player = _player;
    if (player == null) {
      return false;
    }
    if (player.state.completed) {
      return true;
    }
    final Duration total = player.state.duration;
    return total > Duration.zero &&
        player.state.position >= total - const Duration(milliseconds: 700);
  }

  /// Apakah ada episode berikutnya yang dapat diputar secara berurutan.
  bool get _hasNextEpisode =>
      _episodeCount == 0 || _episode < _episodeCount;

  /// Apakah akhir film benar-benar akan menayangkan episode berikutnya secara otomatis.
  ///
  /// Tiga kasus ini: putar otomatis dimatikan, dipilih secara otomatis 'setelah episode ini selesai', dan ini adalah episode terakhir,
  /// Saat jeda, lapisan kontrol tetap harus muncul normal (pengguna membutuhkan operasi), hanya pemutaran otomatis berurutan yang perlu ditahan.
  bool get _autoAdvanceExpected =>
      _autoPlay && !_sleepTimer.stopsAtEpisodeEnd && _hasNextEpisode;

  /// Ambil satu frame sebelum akhir film, untuk transisi penayangan beruntun untuk menutupi frame hitam; jika gagal ambil tangkapan, tetap seperti semula.
  void _maybeCaptureLastFrame(Duration position) {
    // Overlay hanya di-render di desktop; Android (termasuk TV) pasti gagal screenshot di mediacodec_embed,
    // Sebelumnya menggunakan !_isMobilePlatform, TV karena layar besar diklasifikasikan sebagai desktop, sehingga setiap frame akhir episode
    // Semua mencoba mengambil cuplikan layar dan gagal.
    if (!mounted || !_isDesktopPlatform) {
      return;
    }
    if (_lastFrame != null ||
        _capturingFrame ||
        !_autoAdvanceExpected ||
        _player == null) {
      return;
    }
    final Duration total = _player!.state.duration;
    if (total <= Duration.zero) {
      return;
    }
    // Potong sekitar 1.2 detik lebih awal: terlambat akan memotong frame yang sudah dikosongkan oleh mpv.
    if (position < total - const Duration(milliseconds: 1200)) {
      return;
    }
    unawaited(_captureLastFrame(_player!));
  }

  Future<void> _captureLastFrame(Player player) async {
    final int episode = _episode;
    _capturingFrame = true;
    try {
      final Uint8List? bytes = await player.screenshot(format: 'image/jpeg');
      if (bytes == null || bytes.isEmpty) {
        return;
      }
      final ui.Codec codec = await ui.instantiateImageCodec(bytes);
      final ui.FrameInfo frame = await codec.getNextFrame();
      codec.dispose();
      if (!mounted || player != _player || episode != _episode) {
        frame.image.dispose();
        return;
      }
      _lastFrame?.dispose();
      _lastFrame = frame.image;
    } catch (error) {
      // mediacodec_embed Android atau beberapa stream tidak mendukung screenshot: kembali ke frame hitam tanpa pemberitahuan.
      debugPrint('[player] tangkapan layar akhir episode gagal: $error');
    } finally {
      _capturingFrame = false;
    }
  }

  /// Setelah stream baru siap, tahan frame terakhir 200ms lagi: tunggu frame tekstur benar-benar muncul pertama kali, hindari layar hitam berkedip lagi.
  void _scheduleFreezeFrameRelease() {
    if (_freezeFrame == null) {
      return;
    }
    Future<void>.delayed(const Duration(milliseconds: 200), () {
      if (!mounted || _freezeFrame == null) {
        return;
      }
      setState(() {
        _freezeFrame?.dispose();
        _freezeFrame = null;
      });
    });
  }

  /// Callback status pemutaran: memelihara [_playing] dan menggerakkan kontrol lapisan untuk menyembunyikan secara otomatis.
  void _onPlayingChanged(bool playing) {
    final bool wasPlaying = _playing;
    _playing = playing;
    if (playing) {
      _switchKeepsControlsHidden = false;
      _pendingControlsReveal?.cancel();
      _pendingControlsReveal = null;
      // Streaming belum selesai (_loading) tetap di status transisi: tunggu [_boot] benar-benar siap baru diselesaikan,
      // Kalau tidak, lingkaran loading akan muncul sebentar saat video mulai diputar.
      if (!_loading) {
        _autoAdvanceTransition = false;
        _autoAdvanceTimeout?.cancel();
        _autoAdvanceTimeout = null;
      }
      _scheduleControlsHide();
      // Setelah pemutaran dipulihkan dari keadaan terkunci, ikon kunci kembali dan timer sembunyi otomatis untuk timeout juga dipulihkan.
      _scheduleUnlockHide();
    } else {
      // Tetap terlihat saat di-pause untuk memudahkan aksi panel; tetapi auto-play setelah akhir episode bukan pause pengguna, lapisan kontrol
      // Harus tetap terlipat, kalau tidak setiap ganti episode akan munculkan bilah judul dan progress bar.
      _cancelControlsHide();
      // Badge kunci saat di-pause juga tetap terlihat, tidak disembunyikan dengan timer mundur.
      _cancelUnlockHide();
      final bool suppress = shouldSuppressPauseControls(
        autoPlay: _autoPlay,
        sleepTimerStopsAtEpisodeEnd: _sleepTimer.stopsAtEpisodeEnd,
        lastEpisode: _episodeCount > 0 && _episode >= _episodeCount,
        episodeEnded: _atEpisodeEnd,
      );
      if (suppress) {
        _scheduleControlsReveal();
      } else if (_pauseByEpisodeSwitch) {
        // Paus akibat pergantian episode manual: tetap ditutup, timer disembunyikan kembali saat episode baru dimulai.
        _pendingControlsReveal?.cancel();
        _pendingControlsReveal = null;
      } else {
        _pendingControlsReveal?.cancel();
        _pendingControlsReveal = null;
        _showControls(autoHide: false);
      }
    }
    // Putar/Jeda harus dibangun ulang: transparan simbol jeda tengah membaca [_playing],
    // Dua cabang di atas mungkin tidak memicu setState——tidak ada rebuild akan muncul "setelah pemutaran dipulihkan
    // Ikon masih terpasang, harus menungung proses rebuild saat lapisan kontrol menyembunyikan secara otomatis', saat jeda juga bisa
    // Tidak menampilkan ikon. Frekuensi pergantian status rendah (bukan setiap frame), biaya rebuild dapat diabaikan.
    if (mounted && wasPlaying != playing) {
      setState(() {});
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _route = ModalRoute.of(context);
    final current = _route?.isCurrent ?? true;
    if (_playerRouteCurrent != current) {
      _playerRouteCurrent = current;
      if (!current) {
        _activePointers.clear();
        _cancelControlsHide();
        _cancelUnlockHide();
      } else if (_controlsLocked) {
        _showUnlockBadge();
      } else if (_desktopFullscreen) {
        _showControls();
      } else {
        _scheduleControlsHide();
      }
    }
  }

  @override
  void initState() {
    super.initState();
    _history = ref.read(historyProvider.notifier);
    // Sulih suara: ikuti perubahan pref (matikan/nyalakan sisi pemutar) dan
    // hangatkan mesin TTS lebih awal supaya ujaran pertama tidak terlewat.
    indonesianTtsNotifier.addListener(_onIndonesianTtsPrefChanged);
    if (indonesianTtsNotifier.value) {
      unawaited(IndonesianTts.instance.warmup());
    }
    _lifecycle = AppLifecycleListener(
      // Layar mati / diminimalkan: kegagalan penyimpanan hanya dicatat di log, tidak boleh membatasi lifecycle callback aplikasi.
      onHide: () {
        _cancelNextHead();
        _persistProgressSafe();
      },
      // Permintaan penutupan jendela harus menunggu penulisan selesai, tetapi kegagalan penulisan tidak boleh membatalkan keluar.
      onExitRequested: () async {
        try {
          await _persistProgress(force: true);
        } catch (error) {
          debugPrint('[player] gagal menyimpan progres sebelum keluar: $error');
        }
        return ui.AppExitResponse.exit;
      },
    );
    HardwareKeyboard.instance.addHandler(_handleKeyEvent);
    _initBossKey();
    _swipeController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 240),
    )..addListener(_onSwipeTick);
    _episode = widget.episodeNumber;
    _episodeCount = _activeDrama.episodes;
    try {
      _buildPlayer();
      _boot();
    } catch (error) {
      _loading = false;
      _error = 'Pemutar gagal diinisialisasi';
      _errorPosition = _player?.state.position;
    }
  }

  /// Buat Player / VideoController dan pasang event listener.
  ///
  /// Masuk pertama kali dan 'ganti kualitas hancur dan buat ulang' digunakan bersama: di bawah mediacodec_embed yang lama
  /// Buka stream baru langsung di Player, Surface reuse dapat menyebabkan inisialisasi MediaCodec
  /// Layar hitam saat gagal, sehingga alur lengkap dispose → rebuild → open kembali dijalankan.
  void _buildPlayer() {
    // Sebelum membangun ulang, lepaskan dulu yang sebelumnya: sebelumnya langsung menimpa _player / _controller / _probe,
    // Instance mpv lama tidak ada yang recycle, setelah beberapa ganti episode jadi lag dan memory naik.
    final Player? previous = _player;
    final PlayerProbe? previousProbe = _probe;
    final PlayerBundle bundle = widget.environment.createPlayer(
      videoOutputConfiguration(_outputMode),
      entry: PlayerEntry.playerScreen,
      role: PlayerRole.main,
      outputMode: _outputMode,
    );
    final Player player = bundle.player;
    _player = player;
    _controller = bundle.controller;
    _probe = bundle.probe;
    _openedSeriesId = null;
    _openedEpisode = null;
    _listenCompleted(player);
    _observeProgress(player);
    _listenPlayerLog(player);
    if (previous != null && !identical(previous, player)) {
      unawaited(previous.stop().catchError((Object _) {}).whenComplete(() {
        unawaited(previous.dispose().catchError((Object _) {}));
      }));
      previousProbe?.release();
    }

    // Periksa setiap detik 'sedang diputar tetapi tidak ada kemajuan': jaringan terputus tidak melempar error,
    // Hanya bisa ditemukan dengan menemukan stagnasi posisi. Rantai pemulihan juga akan membuka stream, lewati saat _recoveryBusy.
    _stallTimer?.cancel();
    _stallTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      final Player? player = _player;
      if (player == null ||
          !mounted ||
          _loading ||
          _error != null ||
          _cast != null ||
          _recoveryBusy) {
        return;
      }
      final bool active = (player.state.playing || player.state.buffering) &&
          !player.state.completed;
      if (!_health.stalled(
        position: player.state.position,
        playing: active,
        foreground:
            WidgetsBinding.instance.lifecycleState == ui.AppLifecycleState.resumed,
        now: widget.environment.now(),
      )) {
        return;
      }
      _health.reset();
      final PlaybackBundle? bundle = _bundle;
      final StreamInfo? stream = _currentStream;
      if (bundle == null || stream == null) return;
      _recoveryBusy = true;
      unawaited(
        _runRecovery(
          bundle: bundle,
          stream: stream,
          resumeFrom: player.state.position,
          playWhenReady: true,
        ).whenComplete(() {
          _recoveryBusy = false;
        }),
      );
    });
  }

  /// Diagnostik trek audio/dekoder: kesalahan mpv hanya ada di log, saat gagal diam terlihat sebagai 'ada gambar tapi tidak ada suara'.
  void _listenPlayerLog(Player player) {
    player.stream.log.listen((PlayerLog event) {
      if (event.level.contains('error')) {
        debugPrint('[player-audio][${event.level}] ${event.text}');
        _maybeFallbackDecode(event.text);
      }
    });
  }

  /// mediacodec_embed fallback ke soft decode saat hard decode gagal diaktifkan.
  ///
  /// Fenomena: MediaCodec gagal diinisialisasi di emulator (dan perangkat nyata rendah tanpa HEVC hard decode),
  /// mpv melaporkan `hevc_mediacodec: MediaCodec 0x0 failed to start`, ditandai dengan audio
  /// Sama dengan subtitle normal, layar hitam total. Ganti ke mode texture (pipeline rendering media_kit soft)
  /// Buka ulang stream untuk menampilkan gambar.
  void _maybeFallbackDecode(String text) {
    if (_outputMode != VideoOutputMode.embed) {
      return; // Sudah pipeline dekode lunak, tidak perlu fallback lagi
    }
    if (_decodeFallbackInFlight || !mounted) {
      return;
    }
    if (!text.contains('mediacodec') || !text.contains('failed to start')) {
      return;
    }
    _decodeFallbackInFlight = true;
    _probe?.note('player_decode_fallback', <String, Object>{
      'to_mode': VideoOutputMode.texture,
    });
    unawaited(_rebuildWithSoftwareDecode());
  }

  /// Bangun ulang pemutar dalam mode texture, lanjutkan aliran yang sama dari posisi saat ini.
  Future<void> _rebuildWithSoftwareDecode() async {
    final Player? player = _player;
    final StreamInfo? stream = _currentStream;
    if (player == null || stream == null) {
      _decodeFallbackInFlight = false;
      return;
    }
    final Duration resume = player.state.position;
    final bool wasPlaying = player.state.playing;
    debugPrint('[player] mediacodec gagal dimulai, kembali ke dekode perangkat lunak');
    try {
      await _completedSub?.cancel();
      _completedSub = null;
      _releaseProbe();
      try {
        await player.dispose();
      } catch (_) {
        // Gagal menghancurkan Player lama tidak menghambat pembangunan ulang.
      }
      _player = null;
      _controller = null;
      _outputMode = VideoOutputMode.texture;
      if (mounted) {
        setState(() {});
      }
      _buildPlayer();
      _decodeFallbackInFlight = false;
      await _boot(
        stream: stream,
        resumeFrom: resume,
        playWhenReady: wasPlaying,
      );
    } catch (_) {
      _decodeFallbackInFlight = false;
      // Probe lama telah dilepas sebelum pembangunan ulang; jika gagal terjadi di _buildPlayer(), probe baru belum terpasang,
      // Saat ini langsung ke layanan diagnostik, jika tidak kegagalan ini akan sepenuhnya hilang di laporan.
      final PlayerProbe? probe = _probe;
      if (probe != null) {
        probe.note('player_open_failure', <String, Object>{
          'failure': PlayerOpenFailure.exception,
        });
      } else {
        widget.environment.diagnosticSink?.record(
          'player_open_failure',
          <String, Object>{'failure': PlayerOpenFailure.exception},
        );
      }
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'Pemutar gagal diinisialisasi';
          _errorPosition = _player?.state.position;
        });
      }
    }
  }

  /// Lepaskan probe diagnostik pemutar utama: dipanggil saat membangun ulang / ganti file / keluar dari halaman, sebelum pemutar dihancurkan,
  /// Keep log timeline at actual release point.
  void _releaseProbe() {
    _probe?.release();
    _probe = null;
  }

  @override
  void dispose() {
    _stallTimer?.cancel();
    // Reset fallback mode rotasi: keluar normal sudah di PopScope, ini fallback untuk tombol sistem /
    // Path pop lainnya (dispose pasti setelah halaman dihapus).
    _resetScreenRotationIfAny();
    // Harus melepaskan lifecycle listener dulu: setelah _player.dispose() jika masih ada
    // saat callback onHide masuk, _persistProgress membaca player yang sudah dihancurkan akan melempar. 
    _lifecycle.dispose();
    _cancelUnlockHide();
    _pendingTapTimer?.cancel();
    _directInputDedupeTimer?.cancel();
    // Pin di macOS harus direset saat keluar dari halaman, jika tidak jendela akan tetap mengapak setelah keluar dari halaman pemutaran.
    _resetWindowPin();
    // boss key: Unregister global hotkey; if window is hidden, bring it back first (see _releaseBossKey).
    _releaseBossKey();
    if (_miniPlayer) {
      unawaited(_miniPlayerChannel.invokeMethod<void>('exit').catchError(
        (Object error) => debugPrint('mini player restore error: $error'),
      ));
    }
    // Saat keluar dari mode layar penuh, pulihkan bentuk/window sistem terlebih dahulu - harus diletakkan di paling depan dan dilindungi secara terpisah,
    // Jika penulisan progres berikutnya/penghancuran pemutar gagal, tidak boleh dilewati saat pemulihan (kalau tidak, setelah keluar dari halaman pemutar,
    // Jendela layar penuh yang tersisa di desktop, mode lanskap yang tersisa di mobile).
    if (_isFullscreen) {
      _isFullscreen = false;
      if (_isWindowFullscreenPlatform) {
        // Saat keluar dari mode layar penuh jendela, pulihkan jendela dan bilah judul; dispose tidak bisa di-await, fire-and-forget.
        unawaited(_restoreWindowsWindow());
      } else {
        SystemChrome.setPreferredOrientations(<DeviceOrientation>[
          DeviceOrientation.portraitUp,
        ]);
        SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      }
    } else if (_isWindowFullscreenPlatform) {
      // Jika belum pergi fullscreen, coba sekali: halaman sebelumnya/keluar abnormal mungkin meninggalkan state yang tidak bisa di-resize.
      unawaited(_ensureWindowInteractive());
    }
    // Simpan progress terakhir sebelum keluar (fire-and-forget, tidak blokir destrusi).
    _persistProgressSafe();
    // Keluar dari halaman langsung (tanpa melalui 'Akhirkan screen casting'): simpan progress terakhir dari sisi screen casting,
    // Kalau tidak, riwayat akan berhenti di posisi pelaporan siklus terakhir.
    final CastController? cast = _cast;
    if (cast != null) {
      _recordCastProgress(CastProgress(
        episode: cast.episode,
        position: cast.position,
        duration: cast.duration,
        completed: false,
      ));
      cast.dispose();
      _cast = null;
    }
    HardwareKeyboard.instance.removeHandler(_handleKeyEvent);
    _arrowRightHoldTimer?.cancel();
    _activePointers.clear();
    _cancelControlsHide();
    _pendingControlsReveal?.cancel();
    _autoAdvanceTimeout?.cancel();
    _lastFrame?.dispose();
    _freezeFrame?.dispose();
    _sleepTimer.dispose();
    _swipeController.dispose();
    _clearPrefetch();
    unawaited(_activeHead?.close());
    _disposePreload();
    _completedSub?.cancel();
    _positionSub?.cancel();
    _playingSub?.cancel();
    _cachedOpenErrorSub?.cancel();
    _videoParamsSub?.cancel();
    indonesianTtsNotifier.removeListener(_onIndonesianTtsPrefChanged);
    unawaited(IndonesianTts.instance.stop());
    _subtitleText.dispose();
    _danmakuPlaying.dispose();
    _danmakuClock.dispose();
    _cancelFocusRetry();
    _pageFocus.dispose();
    _playButtonFocus.dispose();
    // Probe dilepaskan sebelum pemutar: garis waktu log berhenti pada rilis sesungguhnya dari aliran ini.
    _probe?.release();
    _probe = null;
    // Kirim perintah stop secara sync terlebih dahulu (mute segera), lalu dispose; media_kits dispose adalah
    // Lepas native resource secara asinkron, dispose langsung bisa menyisakan audio thread yang masih berbunyi.
    try {
      _player?.stop();
    } catch (_) {}
    _player?.dispose();
    super.dispose();
  }

  /// Pasang pendengar 'episode selesai'; digunakan ulang saat pergantian episode/meningkatkan pemutar pramuat.
  void _listenCompleted(Player player) {
    _completedSub?.cancel();
    _completedSub = player.stream.completed.listen((bool done) {
      // Saat streaming / berpindah episode tidak merespons duplikat, hindari completed yang beruntun melompati dua episode.
      if (done && mounted && !_loading && !_switchingQuality) {
        _onStreamCompleted();
      }
    });
  }

  /// listen ke position stream untuk throttling penulisan (setiap 5 detik), dan tangkap node jeda.
  ///
  /// Saat mengganti resolusi dan membangun ulang Player, [_buildPlayer] akan mengganti kembali, langganan lama dibatalkan terlebih dahulu.
  void _observeProgress(Player player) {
    _positionSub?.cancel();
    _playingSub?.cancel();
    _danmakuClock.value = player.state.position;
    _positionSub = player.stream.position.listen((Duration position) {
      _danmakuClock.value = position;
      _updateLanguageOverlays(position);
      _maybeClearRecoveredError(player, position);
      _persistProgress();
      _maybeCaptureLastFrame(position);
      _maybePreloadNext(position);
      _maybePrefetchAndroidHead(player, position);
    });
    // Layer danmaku sinkron dengan status pemutaran: jeda = membeku, dilanjutkan = lanjut dengan progress aktual.
    _danmakuPlaying.value = player.state.playing;
    _playingSub = player.stream.playing.listen((bool playing) {
      _danmakuPlaying.value = playing;
      // Pause (termasuk auto-pause setelah selesai) langsung menyimpan progress saat ini ke disk.
      if (!playing) {
        _persistProgress(force: true);
      }
      _onPlayingChanged(playing);
    });
    // Ukuran video: lapisan danmaku (komentar berjalan) menyesuaian area gambar (ponsel potret ada sisi hitam atas/bawah untuk menahan danmaku).
    _videoParamsSub?.cancel();
    _videoSizeFromParams(player.state.videoParams, notify: false);
    _videoParamsSub = player.stream.videoParams.listen(_videoSizeFromParams);
  }

  /// Saat episode sedang diputar dan progress maju, ini menunjukkan bahwa streaming dasar telah pulih sendiri dari jaringan,
  /// Hapus masker kesalahan yang tersisa, dan reset deteksi stagnasi serta kuota pemulihan.
  void _maybeClearRecoveredError(Player player, Duration position) {
    if (_error == null || _loading || !mounted) {
      return;
    }
    if (_openedSeriesId != _seriesId || _openedEpisode != _episode) {
      return;
    }
    if (!player.state.playing || player.state.completed) {
      return;
    }
    if (position <= Duration.zero || position == _errorPosition) {
      return;
    }
    _errorPosition = null;
    _health.reset();
    _recovery.reset();
    setState(() {
      _error = null;
    });
  }

  /// Prioritaskan lebar-tinggi display, lalu konversi menurut sudut rotasi menjadi orientasi tampilan gambar sebenarnya.
  void _videoSizeFromParams(VideoParams params, {bool notify = true}) {
    int width = params.dw ?? 0;
    int height = params.dh ?? 0;
    if (width <= 0 || height <= 0) {
      width = params.w ?? 0;
      height = params.h ?? 0;
    }
    if ((params.rotate ?? 0) % 180 != 0) {
      final int swap = width;
      width = height;
      height = swap;
    }
    // Sauk perpindahan media, media_kit akan mengirim ukuran kosong terlebih dahulu untuk menghindari penggunaan orientasi episode sebelumnya.
    if (!mounted || (width == _videoWidth && height == _videoHeight)) {
      return;
    }
    if (_miniPlayer && width > 0 && height > 0) {
      // Sinkronkan rasio terlebih dahulu baru beralih arah, saat beralih arah native menggunakan rasio baru untuk membatasi jendela.
      unawaited(_syncMiniPlayerAspectRatio(width / height));
      if (_videoWidth <= 0 ||
          _videoHeight <= 0 ||
          (height > width) != (_videoHeight > _videoWidth)) {
        unawaited(
          _miniPlayerChannel
              .invokeMethod<void>('setOrientation', height > width)
              .catchError((Object error) {
                debugPrint('mini player resize error: $error');
              }),
        );
      }
    }
    if (notify) {
      setState(() {
        _videoWidth = width;
        _videoHeight = height;
      });
    } else {
      _videoWidth = width;
      _videoHeight = height;
    }
  }

  /// Titik kritis (matikan layar / keluar / hancurkan) yang memaksa penyimpanan: abaikan pengecualian dan hanya catat log.
  ///
  /// [_persistProgress] adalah async, langsung `try { ... } catch` tidak akan menangkap apa pun
  /// Hal ini - error ditempatkan di Future yang dikembalikan. Titik panggilan ini juga berada di posisi yang tidak boleh gagal
  /// (Destroy, lifecycle callbacks, exit requests) — jadi semua ditangani di sini.
  void _persistProgressSafe() {
    unawaited(
      _persistProgress(force: true).catchError((Object error) {
        debugPrint('[player] gagal menyimpan progres: $error');
      }),
    );
  }

  /// Tulis kemajuan menonton: seriesId / nomor episode / judul episode / detik yang sudah diputar / total detik.
  ///
  /// [force] saat true, melewati throttle (jeda / ganti episode / ganti kualitas / keluar dll operasi kunci
  /// Node); tidak menulis jika durasi valid belum di-parse dan belum dimulai, untuk menghindari menimpa kemajuan yang ada.
  /// Saat streaming ([_loading]) dan halaman error ([_error]), jangan menulis apa pun: position /
  /// duration tidak dapat dipercaya, menuliskannya malah akan mengatur ulang progres yang ada menjadi 0.
  Future<void> _persistProgress({bool force = false}) async {
    final Player? player = _player;
    if (player == null || _loading || _error != null) {
      return;
    }
    final int now = DateTime.now().millisecondsSinceEpoch;
    if (!force && now - _lastProgressWriteAt < _progressWriteIntervalMs) {
      return;
    }
    final int positionSeconds = player.state.position.inSeconds;
    final int durationSeconds = player.state.duration.inSeconds;
    if (_cast != null) {
      // Selama sesi screen casting berlangsung (termasuk sudah selesai / error), progress diambil dari sisi TV;
      // Pemutar lokal berhenti pada saat sebelum casting, menulis posisinya ke riwayat akan menimpa catatan.
      return;
    }
    if (positionSeconds <= 0 && (!force || durationSeconds <= 0)) {
      return;
    }
    _lastProgressWriteAt = positionSeconds > 0 ? now : 0;
    await _history.upsertWatchProgress(
      snapshotFromDrama(
        _activeDrama,
        episodeNumber: _episode,
        episodeTitle: _titleForEpisode(_episode),
        progressSeconds: positionSeconds,
        durationSeconds: durationSeconds,
      ),
    );
  }

  /// Durasi stream baru: jika sudah ada, gunakan langsung; jika tidak, tunggu pemutar melaporkan durasi non-nol pertama.
  /// Jika tidak bisa didapatkan (timeout/error), kembalikan nol, pemanggilanganggap 'durasi tidak diketahui'.
  Future<Duration> _durationWhenLoaded(Player player) async {
    if (player.state.duration > Duration.zero) {
      return player.state.duration;
    }
    try {
      return await player.stream.duration
          .firstWhere((Duration value) => value > Duration.zero)
          .timeout(const Duration(seconds: 6));
    } catch (_) {
      return Duration.zero;
    }
  }

  /// Mengambil daftar episode → resolve → set kunci → open jalur penuh.
  ///
  /// [stream] menentukan level kualitas yang akan diputar (saat mengganti kualitas);
  /// [resumeFrom] posisi lompatan setelah dibuka (saat mengganti kualitas, posisi asli dipertahankan);
  /// [playWhenReady] saat false, setelah dibuka tetap dijeda;
  /// [isQualitySwitch] menandai startup ini berasal dari pergantian kualitas, saat gagal menggunakan fallback khusus.
  Future<void> _boot({
    StreamInfo? stream,
    Duration resumeFrom = Duration.zero,
    bool playWhenReady = true,
    bool isQualitySwitch = false,
    bool androidAutoAdvance = false,
    PlaybackBundle? directRetryBundle,
    String? forcedUrl,
  }) async {
    final Player? player = _player;
    if (player == null) {
      return;
    }
    if (_cast != null) {
      unawaited(_stopCast(resumeLocal: false));
    }
    // Sauk episode / kualitas, frame akhir episode sebelumnya dan penanda gagal pra-muatan tidak lagi valid.
    _lastFrame?.dispose();
    _lastFrame = null;
    _preloadFailedEpisode = null;
    final int token = ++_bootToken;
    final EpisodeHeadCache? warmedHead = androidAutoAdvance ? _nextHead : null;
    if (warmedHead != null) _nextHead = null;
    _cancelNextHead();
    _headPrefetchAttempted = false;
    final EpisodeHeadCache? previousHead = _activeHead;
    // Sebelum mendapatkan episode yang akan diputar saat ini adalah null: selama ini jika fallback ganti episode gagal, jangan invalidasi cache episode sebelumnya.
    _resolvedEpisodeId = '';
    _cachedOpenErrorSub?.cancel();
    _cachedOpenErrorSub = null;
    // Apakah hasil pre-parsing dari episode yang berdekatan digunakan ulang (cache dibuang dan dicoba ulang jika gagal).
    bool usedCachedBundle = false;
    bool superseded() => !mounted || token != _bootToken;
    setState(() {
      _loading = true;
      _error = null;
      _errorPosition = null;
      _miniSeekPreview = null;
    });
    try {
      final PlaybackRepository repo = ref.read(playbackRepositoryProvider);
      List<EpisodeInfo> episodes;
      if (androidAutoAdvance && _episodeByNumber(_episode)?.playable == true) {
        episodes = _episodes;
      } else {
        try {
          episodes = await repo.episodes(_seriesId);
        } catch (_) {
          // Fallback offline: saat halaman unduh dimulai ulang dengan localEpisodeId, daftar episode tidak bisa diambil,
          // Gunakan placeholder episode untuk langsung menggunakan file lokal; jika tidak ada file lokal, error ditampilkan seperti aslinya.
          final PlaybackBundle? local =
              _localBundleIfDownloaded(_seriesId, widget.localEpisodeId ?? '');
          if (widget.localEpisodeId == null || local == null) {
            rethrow;
          }
          episodes = <EpisodeInfo>[
            EpisodeInfo(
              id: widget.localEpisodeId!,
              seriesId: _seriesId,
              number: _episode,
              title: '',
              playable: true,
            ),
          ];
        }
      }
      if (superseded()) {
        return; // Ada proses startup yang lebih baru berjalan, hasil lama dibuang.
      }
      _episodes = episodes;
      if (episodes.isNotEmpty) {
        _episodeCount = episodes.length;
      }
      EpisodeInfo? episode;
      for (final EpisodeInfo item in episodes) {
        if (item.number == _episode) {
          episode = item;
          break;
        }
      }
      episode ??= episodes.isNotEmpty ? episodes.first : null;
      if (episode == null) {
        throw StateError('Tidak ada episode tersedia');
      }
      _episode = episode.number;
      _resolvedEpisodeId = episode.id;
      // Pergantian episode/musim memulai sesi baru: alamat cadangan dan reparsing mendapat satu kesempatan lagi.
      _recovery.reset();
      _health.reset();

      // Lebih utama gunakan hasil parsing tetangga: kuota parsing terbatas, tidak perlu request ulang saat ganti episode.
      PlaybackBundle? cached = directRetryBundle;
      if (cached == null &&
          stream == null &&
          _prefetchedEpisode == episode.number) {
        cached = _prefetchedBundle;
        _clearPrefetch();
      }
      usedCachedBundle = cached != null;
      // Jika stream address rusak total (bytevc2), tidak perlu di-cache atau dibuka.
      // Serahkan ke parser untuk mencoba kesempatan pemulihan.
      if (cached != null && !cached.hasPlayableStream) {
        cached = null;
        usedCachedBundle = false;
      }
      // Episode yang sudah diunduh langsung dimainkan dari file lokal: tidak mengkonsumsi kuota parsing, bisa diputar tanpa jaringan (bahkan resolve
      // Semua dihilangkan -- resolve sendiri memerlukan koneksi jaringan, akan dilempar saat offline).
      final PlaybackBundle? localBundle =
          _localBundleIfDownloaded(_seriesId, episode.id);
      final PlaybackBundle bundle = localBundle ??
          (cached ?? await repo.resolveForPlayback(episode.id));
      if (superseded()) {
        return; // Halaman telah keluar atau digantikan oleh startup baru: tidak di open, hindari menimpa.
      }
      _bundle = bundle;
      final StreamInfo chosen = _pickStream(bundle, stream);
      final String playUrl = forcedUrl ?? chosen.url;
      final Uri? cachedUri = directRetryBundle == null &&
              warmedHead?.source.toString() == chosen.url
          ? warmedHead?.playableUri
          : null;
      if (chosen.url.isEmpty) {
        throw StateError('Tidak ada alamat pemutar tersedia');
      }
      // issue #8: semua resolusi bytevc2 menyebabkan mpv gagal dekode (layar hitam tapi
      // Danmaku normal). Reparsing dan retry perangkat sudah masuk ke resolveForPlayback di repositori,
      // Di sini hanya bertanggung jawab memberikan alasan yang jelas jika masih gagal, bukan layar hitam.
      if (!bundle.streams.first.url.startsWith('file:') &&
          bundle.allUndecodable) {
        if (mounted) {
          _probe?.note('player_open_failure', <String, Object>{
            'failure': PlayerOpenFailure.unsupported,
          });
          setState(() {
            _loading = false;
            _error = 'Enkoding video episode ini(bytevc2)belum didukung, coba lagi nanti';
            _errorPosition = player.state.position;
            _endAutoAdvanceTransition(revealControls: true);
          });
        }
        return;
      }

      // Surface baru di-open setelah siap, jika tidak MediaCodec akan gagal inisialisasi karena surface null.
      // Di macOS, jendela di latar belakang/ditutup tidak memiliki callback frame VSync, menyebabkan endOfFrame terus menunggu dan terhenti
      // Ganti episode di background dan loading macet; gunakan fallback timeout singkat di macOS, platform lain tetap perilaku asli.
      if (!androidAutoAdvance ||
          _currentStream == null ||
          _videoWidth <= 0 ||
          _videoHeight <= 0) {
        if (mounted) setState(() {});
        if (defaultTargetPlatform == TargetPlatform.macOS) {
          await WidgetsBinding.instance.endOfFrame.timeout(
            const Duration(milliseconds: 100),
            onTimeout: () {},
          );
        } else {
          await WidgetsBinding.instance.endOfFrame;
        }
        await Future<void>.delayed(const Duration(milliseconds: 350));
      }
      if (superseded()) {
        return; // Keluar saat menunggu atau telah digantikan: tetap dalam keadaa dihancurkan, tidak di open.
      }
      // File lokal tidak menggunakan CDN dan tidak ada alamat cadangan, hitung dulu hasilnya untuk mendengarkan penilaian berikutnya.
      final bool isLocalFile = bundle.streams.first.url.startsWith('file:');

      // Untuk streaming online, pasang listener gagal buka stream secara seragam: coba gunakan header lama, alamat cadangan, dan re-parse secara berurutan.
      // File lokal tidak memiliki opsi fallback, kegagalan langsung dilempar ke atas.
      if (!isLocalFile) {
        StreamSubscription<String>? sub;
        sub = player.stream.error.listen((String message) {
          debugPrint('[player] gagal membuka stream: $message');
          unawaited(sub?.cancel());
          if (identical(_cachedOpenErrorSub, sub)) {
            _cachedOpenErrorSub = null;
          }
          if (!mounted || token != _bootToken) return;
          if (cachedUri != null) {
            // Prefetch header belum pernah digunakan, prioritas coba ulang (pertahankan perilaku asli).
            unawaited(
              _boot(
                androidAutoAdvance: true,
                directRetryBundle: bundle,
                resumeFrom: _loading ? Duration.zero : player.state.position,
                playWhenReady: _loading || player.state.playing,
              ),
            );
            return;
          }
          unawaited(
            _runRecovery(
              bundle: bundle,
              stream: chosen,
              resumeFrom: resumeFrom,
              playWhenReady: playWhenReady,
            ),
          );
        });
        _cachedOpenErrorSub = sub;
      }

      // Aliran terenkripsi: kunci konten diberikan ke lapisan demuxer ffmpeg (setelah dekripsi, encoder menerima plaintext).
      // Setiap rebuild/pemutaran ulang harus direset ulang, jika tidak akan terjadi layar hitam atau suara hilang.
      if (bundle.hasKey) {
        await (player.platform as dynamic).setProperty(
          'demuxer-lavf-o',
          'decryption_key=${bundle.contentKeyHex}',
        );
      }
      // Streaming online wajib pakai UA resmi (UA default mpv ditolak CDN video, hasil uji W2 Windows + POC).
      if (!isLocalFile) {
        await (player.platform as dynamic).setProperty(
          'user-agent',
          kCdnUserAgent,
        );
      }
      if (superseded()) return;
      await _configureWindowsAudio(player);
      if (superseded()) return;
      // play:false —— tidak boleh biarkan open memulai sendiri.
      //
      // open akan langsung mulai play: resume dari titik terputar dulu suara kurang dari 1 detik, lalu seek ke
      // Mulai ulang dari posisi terakhir, akan terdengar 'Episode yang sama diputar dua kali'. Diubah menjadi diam siaga setelah stream dibuka,
      // Tunggu posisi lanjut putar seek sebelum mulai putar bersamaan.
      try {
        await player.open(
          Media(isLocalFile ? playUrl : cachedUri?.toString() ?? playUrl),
          play: false,
        );
      } catch (_) {
        // File lokal tidak ada cache fallback: kegagalan membuka stream langsung throw ke atas.
        if (isLocalFile || cachedUri == null || superseded()) rethrow;
        await _boot(androidAutoAdvance: true, directRetryBundle: bundle);
        return;
      }
      if (superseded()) return;
      _openedSeriesId = _seriesId;
      _openedEpisode = episode.number;
      if (!isLocalFile) {
        _activeHead = cachedUri == null ? null : warmedHead;
        _probe?.note('player_open_path', <String, Object>{
          'episode': episode.number,
          'head_cached': cachedUri != null,
        });
      }

      // Pastikan suara dinyalakan (beberapa perangkat/simulator default volume atau mode senyum akan mewarisi pengaturan sistem).
      await player.setVolume(_muted ? 0 : _volume * 100);
      // Pertahankan kecepatan putar pengaturan (ganti episode / ganti resolusi tidak kembali ke 1.0).
      await player.setRate(_rate);
      if (resumeFrom > Duration.zero) {
        // open() hanya mengeluarkan perintah load lalu langsung return, seek yang dikirim pada saat ini akan diabaikan oleh mpv:
        // Tunggu sampai durasi tercapai (stream sudah dimuat) baru loncat. Jika durasi diketahui dan lebih pendek dari posisi sebelumnya, rem ke akhir.
        final Duration total = await _durationWhenLoaded(player);
        if (superseded()) {
          return;
        }
        final Duration target = total > Duration.zero && resumeFrom > total
            ? total
            : resumeFrom;
        if (target > Duration.zero) {
          await player.seek(target);
        }
      }
      // seek / kecepatan putar saat menunggu mungkin sudah ganti episode, request lama tidak bisa ubah state stream baru.
      if (superseded()) return;
      // Baru putar atau henti setelah posisi siap, hindari 'Putar sejenak lalu lompat'.
      if (playWhenReady) {
        await player.play();
      } else {
        await player.pause();
      }
      if (superseded()) return;
      _currentStream = chosen;
      _preferredDefinition = chosen.definition;
      _probe?.note('player_opened', <String, Object>{
        'episode': episode.number,
        'encrypted': bundle.hasKey,
      });
      unawaited(_loadDanmaku(episode.id));

      if (mounted) {
        setState(() {
          _loading = false;
          // Transisi pemutaran otomatis hingga 'stream baru siap': layer kontrol tetap terlipat, lingkaran pemuatan
          // Juga tidak muncul lagi; mulai dari frame berikutnya adalah tampilan normal saat memutar.
          _autoAdvanceTransition = false;
        });
            _autoAdvanceTimeout?.cancel();
        _autoAdvanceTimeout = null;
        _scheduleFreezeFrameRelease();
        _lastProgressWriteAt = 0;
        unawaited(_persistProgress(force: true));
        // Parse episode berikutnya setelah episode saat ini mulai, hindari mengkonsumsi kuota parse untuk episode yang belum ditonton.
        unawaited(_prefetchNext());
      }
    } on ApiException catch (error) {
      debugPrint('[player] gagal resolusi ${error.code}: ${error.message}');
      if (superseded()) {
        return; // Gagalnya startup lama tidak boleh menimpa hasil startup baru.
      }
      if (usedCachedBundle && !isQualitySwitch) {
        // Pre-fetch address kadaluwarsa, lama pause mungkin sudah expired: buang cache dan retry sekali melalui jalur normal.
        unawaited(
          _retryWithoutCache(
            stream: stream,
            resumeFrom: resumeFrom,
            playWhenReady: playWhenReady,
          ),
        );
        return;
      }
      if (isQualitySwitch) {
        await _handleSwitchFailure(stream, resumeFrom);
      } else if (mounted) {
        _probe?.note('player_open_failure', <String, Object>{
          'failure': PlayerOpenFailure.api,
        });
        setState(() {
          _loading = false;
          _error = error.userMessage;
          _errorPosition = player.state.position;
          _endAutoAdvanceTransition(revealControls: true);
        });
          }
    } catch (error) {
      if (superseded()) {
        return;
      }
      if (usedCachedBundle && !isQualitySwitch) {
        unawaited(
          _retryWithoutCache(
            stream: stream,
            resumeFrom: resumeFrom,
            playWhenReady: playWhenReady,
          ),
        );
        return;
      }
      if (isQualitySwitch) {
        await _handleSwitchFailure(stream, resumeFrom);
      } else if (mounted) {
        _probe?.note('player_open_failure', <String, Object>{
          'failure': PlayerOpenFailure.exception,
        });
        setState(() {
          _loading = false;
          _error = 'Pemutaran gagal, silakan coba lagi';
          _errorPosition = player.state.position;
          _endAutoAdvanceTransition(revealControls: true);
        });
          }
    } finally {
      if (!identical(warmedHead, _activeHead)) unawaited(warmedHead?.close());
      if (!identical(previousHead, _activeHead)) unawaited(previousHead?.close());
    }
  }

  /// Jika sudah diunduh, kembalikan bundle palsu yang hanya berisi file lokal (hasilnya adalah MP4 terdekripsi) ; belum diunduh kembalikan
  /// null. Pure synchronous probe (directory list cached in memory, existsSync doesn't enter event loop),
  /// widget test's fake async can also be safely called.
  PlaybackBundle? _localBundleIfDownloaded(
    String dramaId,
    String episodeId,
  ) {
    try {
      for (final String root in DownloadPaths.knownRootsSync()) {
        final String path =
            DownloadStore.episodePath(root, dramaId, episodeId);
        final File file = File(path);
        if (file.existsSync()) {
          return PlaybackBundle(
            episodeId: episodeId,
            streams: <StreamInfo>[
              StreamInfo(
                definition: 'Terunduh',
                url: Uri.file(path).toString(),
                backupUrl: '',
              ),
            ],
          );
        }
      }
    } catch (_) {
      // Deteksi gagal sistem file dianggap sebagai unduh gagal, lanjutkan dengan parsing online.
    }
    return null;
  }

  /// Pilih stream yang akan diputar dari bundle: prioritas kualitas yang ditentukan eksplisit, berikutnya pilihan terakhir pengguna
  /// Definisi yang dipilih, akhirnya mengikuti [PlaybackBundle.preferred] (tidak dienkripsi + resolusi tertinggi).
  /// Pilihan di level yang sama/fallback lebih memilih untuk melewatkan stream yang tidak bisa di-decode (bytevc2, issue #8).
  StreamInfo _pickStream(PlaybackBundle bundle, StreamInfo? requested) {
    if (requested != null) {
      for (final StreamInfo item in bundle.streams) {
        if (item.definition == requested.definition &&
            item.url.isNotEmpty &&
            !item.undecodable) {
          return item;
        }
      }
      for (final StreamInfo item in bundle.streams) {
        if (item.definition == requested.definition && item.url.isNotEmpty) {
          return item;
        }
      }
    }
    if (_preferredDefinition.isNotEmpty) {
      for (final StreamInfo item in bundle.streams) {
        if (item.definition == _preferredDefinition &&
            item.url.isNotEmpty &&
            !item.undecodable) {
          return item;
        }
      }
      for (final StreamInfo item in bundle.streams) {
        if (item.definition == _preferredDefinition && item.url.isNotEmpty) {
          return item;
        }
      }
    }
    return bundle.decodablePreferred ??
        bundle.preferred ??
        const StreamInfo(definition: 'Tidak diketahui', url: '', backupUrl: '');
  }

  /// Pergantian resolusi: di bawah mediacodec_embed, gunakan ulang Surface secara langsung di Player lama
  /// opening a new stream may cause black screen, so go through dispose → rebuild Player → [._boot] to reopen
  /// → seek back to original position, Surface waiting timing is exactly the same as first entry.
  Future<void> _switchQuality(StreamInfo target) async {
    if (_switchingQuality || _loading || _textureBlackRebuilding) {
      return;
    }
    final Player? player = _player;
    if (player == null) {
      return;
    }
    final Duration resume = player.state.position;
    final bool wasPlaying = player.state.playing;
    // Sauk perubahan resolusi, pemutar saat ini akan dibangun ulang, dan episode berikutnya yang telah di-praload harus dibuang dimulai dari awal.
    _disposePreload();
    // Simpan progres saat sebelum mengganti stream; setelah dibangun kembali, throttled write akan dilanjutkan di stream baru.
    _persistProgress(force: true);
    _switchingQuality = true;
    _probe?.note('player_quality_switch');
    try {
      await _completedSub?.cancel();
      _completedSub = null;
      _releaseProbe();
      try {
        await player.dispose();
      } catch (_) {
        // Gagal menghancurkan Player lama tidak menghambat pembangunan ulang, lanjutkan coba instance baru.
      }
      _player = null;
      _controller = null;
      if (mounted) {
        setState(() {});
      }
      try {
        _buildPlayer();
      } catch (_) {
        widget.environment.diagnosticSink?.record(
          'player_open_failure',
          <String, Object>{'failure': PlayerOpenFailure.exception},
        );
        if (mounted) {
          setState(() {
            _loading = false;
            _error = 'Pemutar gagal diinisialisasi';
            _errorPosition = _player?.state.position;
          });
        }
        return;
      }
      await _boot(
        stream: target,
        resumeFrom: resume,
        playWhenReady: wasPlaying,
        isQualitySwitch: true,
      );
    } finally {
      _switchingQuality = false;
    }
  }

  /// Satukan pemulihan entri: coba secara berurutan 'alamat cadangan → hapus cache dan parsing ulang → hentikan'.
  /// Setiap sesi memiliki maksimal satu backup/refresh, dijamin oleh [_recovery].
  Future<void> _runRecovery({
    required PlaybackBundle bundle,
    required StreamInfo stream,
    required Duration resumeFrom,
    required bool playWhenReady,
  }) async {
    switch (_recovery.next(stream)) {
      case PlaybackRecoveryAction.backup:
        _probe?.note('player_recovery', <String, Object>{
          'action': 'backup',
          'episode': _resolvedEpisodeId,
        });
        await _boot(
          forcedUrl: stream.backupUrl,
          stream: _currentStream,
          resumeFrom: resumeFrom,
          playWhenReady: playWhenReady,
        );
      case PlaybackRecoveryAction.refresh:
        _probe?.note('player_recovery', <String, Object>{
          'action': 'refresh',
          'episode': _resolvedEpisodeId,
        });
        await _retryWithoutCache(
          stream: _currentStream,
          resumeFrom: resumeFrom,
          playWhenReady: playWhenReady,
        );
      case PlaybackRecoveryAction.stop:
        if (mounted) {
          setState(() {
            _loading = false;
            _error = 'Pemutaran gagal, coba lagi nanti';
            _errorPosition = _player?.state.position;
          });
          _endAutoAdvanceTransition(revealControls: true);
        }
    }
  }

  /// Gagal membuka stream/memulai dengan aliran pra-ambil yang digunakan: invalidasi cache parsing episode di gudang sebelum mencoba lagi.
  /// Hanya batalkan episode ini — cache repositori tidak dibuang, jika tidak dibatalkan [._boot] akan mengambil kembali yang sama.
  /// Alamat tidak valid; jika seluruh library bermasalah, hasil parsing episode yang sudah dihilangkan.
  Future<void> _retryWithoutCache({
    StreamInfo? stream,
    Duration resumeFrom = Duration.zero,
    bool playWhenReady = true,
  }) {
    if (_resolvedEpisodeId.isNotEmpty) {
      ref.read(playbackRepositoryProvider).invalidate(_resolvedEpisodeId);
    }
    return _boot(
      stream: stream,
      resumeFrom: resumeFrom,
      playWhenReady: playWhenReady,
    );
  }

  /// Fallback gagal pergantian profil: URL streaming memiliki expiresAt, kedaluwarsa adalah alasan utama kegagalan.
  /// batalkan cache parsing untuk episode ini (paksa fetch ulang saat resolve berikutnya), setelah notifikasi coba lagi dengan alamat baru;
  /// Jika gagal lagi, kembali ke state error umum, tidak rekursif tak terbatas.
  Future<void> _handleSwitchFailure(
    StreamInfo? target,
    Duration resumeFrom,
  ) async {
    if (_resolvedEpisodeId.isNotEmpty) {
      ref.read(playbackRepositoryProvider).invalidate(_resolvedEpisodeId);
    }
    if (mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text('Ganti kualitas gagal, resolusi ulang'),
            behavior: SnackBarBehavior.floating,
          ),
        );
    }
    if (_player == null) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'Pemutar gagal diinisialisasi';
          _errorPosition = _player?.state.position;
        });
      }
      return;
    }
    await _boot(stream: target, resumeFrom: resumeFrom);
  }

  /// Stream selesai diputar secara alami: jika timer memilih 'setelah episode ini selesai' keluar, lainnya putar otomatis untuk memutuskan apakah ganti episode berikutnya.
  void _onStreamCompleted() {
    switch (episodeEndAction(
      autoPlay: _autoPlay,
      sleepTimerStopsAtEpisodeEnd: _sleepTimer.stopsAtEpisodeEnd,
    )) {
      case EpisodeEndAction.closeForSleepTimer:
        _closeForSleepTimer();
      case EpisodeEndAction.advance:
        if (_autoAdvanceExpected) {
          _beginAutoAdvance();
        } else if (!_hasNextEpisode) {
          unawaited(_advanceSeasonAtEnd());
        }
      case EpisodeEndAction.none:
        break;
    }
  }

  Future<void> _advanceSeasonAtEnd() async {
    if (_lookingForNextSeason) return;
    final int token = _bootToken;
    _lookingForNextSeason = true;
    try {
      final List<SeasonInfo> seasons = await _loadSeasons();
      if (!mounted || _route?.isActive != true || token != _bootToken ||
          !_autoPlay || _sleepTimer.stopsAtEpisodeEnd || _sleepTimerClosing ||
          _player?.state.completed != true) {
        return;
      }
      final current = seasons.where((s) => s.seriesId == _seriesId).firstOrNull;
      if (current == null) {
        // Drama satu musim atau seriesId tidak cocok dengan daftar musim: tidak ada musim berikutnya untuk dilanjutkan.
        debugPrint('[player] lanjutan akhir musim dilewati: musim saat ini tidak ada di daftar($_seriesId)');
        return;
      }
      final next = seasons.where((s) => s.index == current.index + 1).firstOrNull;
      if (next != null && next.episodeCount > 0 && next.seriesId.isNotEmpty) {
        _switchKeepsControlsHidden = !_controlsVisible || _controlsLocked;
        _switchSeason(next);
      }
    } catch (error) {
      // Gagal melanjutkan pemutaran harus ditinggalkan: akhir episode sudah berhenti, pengguna masih dapat memilih episode/musim secara manual.
      debugPrint('[player] lanjutan akhir musim gagal: $error');
    } finally {
      _lookingForNextSeason = false;
    }
  }

  /// Masuk ke transisi pemutaran otomatis: langsung sembunyikan lapisan kontrol dan jangan lakukan fade-out.
  ///
  /// Jika hanya bergantung pada penekanan dari [_onPlayingChanged] di atas, tidak masalah jika lapisan kontrol sudah terlipat;
  /// tetapi judul lama akan terlihat saat baru saja dijeda/sedang dijeda dan episode selesai, jadi harus dihilangkan segera untuk menghindari judul lama,
  /// Bilah kemajuan lama dan nomor episode berikutnya muncul bersamaan dalam satu frame.
  void _beginAutoAdvance() {
    _autoAdvanceTransition = true;
    _cancelControlsHide();
    _pendingControlsReveal?.cancel();
    _pendingControlsReveal = null;
    // Parsing macet / bytevc2 retry tidak boleh "freeze frame + no control + no loading circle" terus.
    _autoAdvanceTimeout?.cancel();
    _autoAdvanceTimeout = Timer(_autoAdvanceTimeoutLimit, () {
      if (!mounted || !_autoAdvanceTransition) {
        return;
      }
      debugPrint('[player] transisi autoplay habis waktu, pulihkan lapisan kontrol');
      setState(() {
        _endAutoAdvanceTransition(revealControls: true);
      });
    });
    // Pemutar pra-muat sudah siap dengan frame pertama: langsung ganti tekstur, tidak ada frame hitam atau beku.
    if (_preloadReady) {
      _freezeFrame?.dispose();
      _freezeFrame = null;
      _lastFrame?.dispose();
      _lastFrame = null;
      _hideControlsNow();
      _promotePreload();
      return;
    }
    // Gunakan frame terakhir yang diambil dari akhir video untuk menutupi frame hitam saat reopen; jika tidak ada tangkapan layar, pertahankan kondisi semula.
    _freezeFrame?.dispose();
    _freezeFrame = _lastFrame;
    _lastFrame = null;
    _hideControlsNow();
    if (!_onEpisodeCompleted()) {
      _endAutoAdvanceTransition(revealControls: true);
      setState(() {});
    }
  }

  /// Akhiri transisi pemutaran berkelanjutan. [revealControls] digunakan saat gagal memulai: halaman error harus memiliki kontrol bar.
  void _endAutoAdvanceTransition({bool revealControls = false}) {
    if (!_autoAdvanceTransition) {
      return;
    }
    _autoAdvanceTransition = false;
    _autoAdvanceTimeout?.cancel();
    _autoAdvanceTimeout = null;
    _pendingControlsReveal?.cancel();
    _pendingControlsReveal = null;
    if (revealControls) {
      _showControls(autoHide: false);
    }
    _freezeFrame?.dispose();
    _freezeFrame = null;
  }

  Future<void> _showSleepTimerSheet() async {
    final SleepTimerOption? picked = await _showPlayerSheet<SleepTimerOption>(
      builder: (BuildContext context) =>
          SleepTimerSheet(current: _sleepTimer.state.value),
    );
    if (picked == null || !mounted) {
      return;
    }
    _applySleepTimer(picked);
  }

  /// Terapkan opsi timer dan beri notifikasi. Pemilihan ulangi menimpa: timer dan 'setelah episode ini selesai' saling eksklusif.
  void _applySleepTimer(SleepTimerOption option) {
    if (option == SleepTimerOption.off) {
      _sleepTimer.cancel();
    } else if (option == SleepTimerOption.episodeEnd) {
      _sleepTimer.armUntilEpisodeEnd();
      _cancelNextHead();
    } else {
      _sleepTimer.startCountdown(option.duration);
    }
    debugPrint('[player] timer mati otomatis: ${option.label}');
    _showPlayerSnackBar(sleepTimerFeedback(option));
  }

  /// Petunjuk pendek di halaman pemutaran: bilah melayang di bagian bawah, akan menutupi bar kontrol bawah selama beberapa detik (konsisten dengan petunjuk lain di halaman).
  void _showPlayerSnackBar(String message) {
    if (!mounted) {
      return;
    }
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 3),
        ),
      );
  }

  /// Penutupan otomatis saat waktu habis: hentikan pemutaran dan keluar dari halaman pemutaran.
  ///
  /// Harus berhentikan pemutar secara eksplisit sebelum kembali dari halaman: saat aplikasi di background / layar mati, Flutter tidak men-schedule frame,
  /// Animasi keluar rute tidak akan maju, [dispose] harus menunggu kembali ke depan untuk dieksekusi—hanya pop
  /// Suara akan terus diputar hingga pengguna menyalakan layar.
  void _closeForSleepTimer() {
    if (_sleepTimerClosing || !mounted) {
      return;
    }
    _sleepTimerClosing = true;
    debugPrint('[player] timer mati otomatis: hentikan pemutaran dan keluar');
    // Hapus timer terlebih dahulu: setelah waktunya habis, tidak lagi dalam mode apa pun, dan pintu masuk akan kembali ke keadaan tidak aktif.
    _sleepTimer.cancel();
    // Batalkan startup yang masih dalam perjalanan (misal auto-playback baru diaktifkan): selama 180ms penarikan, halaman ini masih
    // mounted, jika tidak dibatalkan akan memulai stream episode berikutnya. 
    _bootToken++;
    _cancelNextHead();
    _persistProgress(force: true);
    unawaited(_stopPlayback());
    // Saat pengguna sendiri menekan tombol kembali (route sedang keluar), tidak perlu menampilkan notifikasi atau pop lagi.
    if (_popPlayerRoute()) {
      _showPlayerSnackBar('Timer mati otomatis, pemutaran dihentikan');
    }
  }

  /// Hentikan pemutaran dan abaikan pengecualian: [Player.stop] bersifat asinkron, saat keluar dari halaman pemutar mungkin sedang diubah
  /// Rebuild dan destroy; kegagalan tidak menghambat keluar dari halaman, dispose akan berhenti lagi.
  Future<void> _stopPlayback() async {
    try {
      await _player?.stop();
    } catch (_) {}
  }

  /// Keluar dari halaman pemutaran, kembalikan apakah navigasi keluar diinisiasi oleh panggilan ini.
  ///
  /// Saat masih ada lapisan di atas (pilihan episode / panel timer / pengaturan danmaku) tutup semuanya — jika tidak, pop hanya akan
  /// Tutup overlay paling atas, pemutar tetap memutar. `true` dijadikan hasil routing agar [openPlayer]
  /// pemanggil tahu bahwa keluaran ini berasal dari penutupan otomatis.
  bool _popPlayerRoute() {
    final ModalRoute<Object?>? route = _route;
    final NavigatorState? navigator = route?.navigator;
    // Saat rute sedang keluar (baru saja tombol kembali ditekan, halaman masih mounted dalam animasi 180ms) atau sudah dihapus
    // jika isActive adalah false, itu juga bukan 'route saat ini': predikat popUntil berikutnya akan selalu
    // Tidak valid, akan pop hingga ke root route, mengosongkan seluruh tumpukan navigasi.
    if (route == null ||
        !route.isActive ||
        navigator == null ||
        !navigator.mounted) {
      return false;
    }
    if (!route.isCurrent) {
      navigator.popUntil((Route<dynamic> above) => above == route);
    }
    if (!route.isCurrent) {
      return false;
    }
    navigator.pop(true);
    return true;
  }

  /// Android selesai secara otomatis langsung episode berikutnya, iOS potret pertahankan transisi geser atas.
  ///
  /// Mengembalikan apakah pergantian episode benar-benar dimulai; jika tidak, pemanggil harus menghentikan transisi pemutaran berikutnya.
  bool _onEpisodeCompleted() {
    if (_autoAdvancing) {
      return false;
    }
    if (_episodeCount > 0 && _episode + 1 > _episodeCount) {
      return false;
    }
    if (_switchingQuality) {
      return false;
    }
    final isAndroid = defaultTargetPlatform == TargetPlatform.android;
    if (isAndroid || !_isMobilePlatform || _isWideLayout) {
      if (isAndroid && (_swipeDirection != 0 || _swipeController.isAnimating)) {
        ++_swipeToken;
        _swipeController.stop();
        _swipeDy = 0;
        _swipeDirection = 0;
      }
      _playNext(androidAutoAdvance: isAndroid);
      return true;
    }
    _autoAdvancing = true;
    setState(() => _swipeDirection = 1);
    unawaited(
      _commitSwipe(1).whenComplete(() => _autoAdvancing = false),
    );
    return true;
  }

  /// Selama screen casting, pemutar lokal hanya dijeda: semua masukan harus diteruskan ke sesi screen casting, jika tidak akan muncul
  /// Suara lokal dan TV bersamaan, atau preloading episode berikutnya (melewati `_boot`) untuk menghindari screen casting.
  void _playNext({bool androidAutoAdvance = false}) {
    final CastController? cast = _cast;
    if (cast != null) {
      unawaited(cast.next());
      return;
    }
    if (_switchingQuality) {
      return;
    }
    final int next = _episode + 1;
    if (_episodeCount > 0 && next > _episodeCount) {
      return;
    }
    // Episode berikutnya sudah di-praload: langsung ganti tekstur, tanpa frame hitam.
    if (_preloadReady) {
      _promotePreload();
      return;
    }
    _disposePreload();
    // Sebelum mengubah episode, simpan progress akhir episode saat ini (saat selesai, progress==duration,
    // Episode ini akan otomatis pindah dari "lanjut tonton" tapi tetap di riwayat).
    _persistProgress(force: true);
    setState(() {
      _switchKeepsControlsHidden = !_controlsVisible;
      _episode = next;
    });
    // Saat manual beralih ke episode berikutnya, pembukaan sudah siap: gunakan kembali Surface yang sudah muncul,
    // Buka stream langsung dari cache loop, tidak menunggu 350ms untuk cold stream baru (issue #149).
    final bool warmedHeadReady =
        defaultTargetPlatform == TargetPlatform.android &&
        _nextHead?.playableUri != null;
    _boot(androidAutoAdvance: androidAutoAdvance || warmedHeadReady);
  }

  void _playPrevious() {
    final CastController? cast = _cast;
    if (cast != null) {
      unawaited(cast.previous());
      return;
    }
    if (_switchingQuality) {
      return;
    }
    final int previous = _episode - 1;
    if (previous < 1) {
      return;
    }
    _disposePreload();
    _persistProgress(force: true);
    setState(() {
      _switchKeepsControlsHidden = !_controlsVisible;
      _episode = previous;
    });
    _boot();
  }

  /// Apakah menggunakan mode fullscreen Windows: gunakan defaultTargetPlatform bukan
  /// Platform.isWindows, widget test hanya bisa menggunakan debugDefaultTargetPlatformOverride
  /// Simulasi Windows; pada desktop Windows nyata keduanya konsisten.
  bool get _isWindowsPlatform => defaultTargetPlatform == TargetPlatform.windows;

  Future<void> _configureWindowsAudio(Player player) async {
    final PlatformPlayer? platform = player.platform;
    if (_isWindowsPlatform && platform is NativePlayer) {
      // Windows libmpv mutes at high playback speeds by default, increase max limit for variable speed filter.
      await platform.setProperty('af', 'scaletempo2:max-speed=8');
    }
  }

  /// Apakah menggunakan fullscreen jendela (tanpa bilah judul) bukan 'mode lanspak paksa + bilah sistem imersif'.
  ///
  /// Windows, macOS, dan Linux mengontrol jendela melalui window_manager.
  /// Toggle pemutar mini ([_toggleMiniPlayer]) memiliki implementasi asli di Windows dan macOS, lihat
  /// `apexduanju/mini_player` channel.
  bool get _isWindowFullscreenPlatform =>
      _isWindowsPlatform ||
      defaultTargetPlatform == TargetPlatform.macOS ||
      defaultTargetPlatform == TargetPlatform.linux;

  /// Apakah perlu mengatur ulang jendela ke atas saat kembali dari halaman (pin bilah judul asli macOS).
  /// Pemintalan asli di Windows (caption_pin.cpp, dikelola oleh bilah judul sistem), di sisi asli
  /// Bertanggung jawab sendiri, tidak ikut campur di sini. Gunakan defaultTargetPlatform untuk cakupan tes.
  bool get _isMacOSPlatform => defaultTargetPlatform == TargetPlatform.macOS;

  /// Platform dengan implementasi asli jendela kecil: jendela Win32 tingkat dua di Windows, NSWindow di macOS
  /// Pindahkan (macos/Runner/MiniPlayerWindow.swift). Di platform yang tidak terdaftar saluran
  /// invoke akan menyebabkan MissingPluginException, masukan harus ditangkap berdasarkan platform terlebih dahulu.
  bool get _miniPlayerSupported => _isWindowsPlatform || _isMacOSPlatform;

  /// platform yang mendukung "Rotasi layar": Windows dan macOS. Implementasi Dart murni yang sama secara teori
  /// Juga berjalan di Linux, tetapi jalur layar penuh/jendela belum diuji di sana, jadi tidak dikeluarkan dulu.
  bool get _screenRotationSupported => _isWindowsPlatform || _isMacOSPlatform;

  /// Tombol boss key hanya berfungsi pada sistem desktop window (issue #159): pada perangkat mobile tidak ada window yang disembunyikan,
  /// Tombol Home sistem itu sendiri adalah 'sembunyikan', menambahkan satu lapisan lagi hanya akan menambah jeda yang tidak perlu.
  bool get _bossKeySupported => _isDesktopPlatform;

  /// Saat masuk ke halaman pemutaran, pas callback tombol panjang global dan daftarkan Ctrl+Alt+B ke native.
  ///
  /// Hanya Windows / macOS yang memiliki implementasi asli; pendaftaran gagal (kombinasi tombol digunakan aplikasi lain,
  /// (Jika saluran tidak terdaftar) hanya catatan log, shortcut di aplikasi masih bisa digunakan (Linux menggunakan jalur ini).
  void _initBossKey() {
    if (!_bossKeySupported || !bossKeyEnabledNotifier.value) return;
    _bossKeyChannel.setMethodCallHandler((MethodCall call) async {
      if (call.method == 'bossKeyPressed') {
        await _toggleBossKey();
      }
    });
    unawaited(_registerBossKey());
  }

  Future<void> _registerBossKey() async {
    try {
      _bossNative =
          await _bossKeyChannel.invokeMethod<bool>(
            'register',
            bossKeyComboNotifier.value.channelArguments,
          ) ??
          false;
      if (!_bossNative && (_isWindowsPlatform || _isMacOSPlatform)) {
        // Registrasi gagal (combo terpakai/parsing native gagal): gunakan minimized bukan hidden di path fallback,
        // ikon di taskbar selalu ada, bisa diklik kembali meski di minimize, tidak disembunyikan.
        debugPrint('boss key global hotkey unavailable, fallback minimize');
      }
    } catch (error) {
      _bossNative = false;
      debugPrint('boss key register error: $error');
    }
  }

  /// Saat keluar halaman, daftarkan ulang hotkey; jika dalam mode tersembunyi, harus memindahkan jendela kembali dulu,
  /// Jika tidak, jendela akan menghilang dari taskbar/dock dan tidak bisa dipanggil lagi (hotkey asli sudah dicabut).
  void _releaseBossKey() {
    if (!_bossKeySupported) return;
    _bossKeyChannel.setMethodCallHandler(null);
    if (_bossHidden) {
      _bossHidden = false;
      unawaited(_setBossWindowVisible(true));
    }
    unawaited(
      _bossKeyChannel.invokeMethod<void>('unregister').catchError(
        (Object error) => debugPrint('boss key unregister error: $error'),
      ),
    );
  }

  /// Saklar tombol boss key (issue #159): tidak tersembunyi → tekan preferensi 'jeda otomatis saat disembunyikan' untuk menghentikan pemutaran →
  /// Sembunyikan jendela; sudah disembunyikan → kembalikan ke jendela → lanjutkan pemutaran hanya dari jeda yang diakibatkan oleh dirinya sendiri.
  /// Mode jendela kecil: asli menyembunyikan jendela kecil itu sendiri, saat dipulihkan tetap jendela kecil, terus berulang.
  Future<void> _toggleBossKey() async {
    if (_bossBusy || !mounted) return;
    _bossBusy = true;
    try {
      if (_bossHidden) {
        await _setBossWindowVisible(true);
        _bossHidden = false;
        if (_bossPausedByMe) {
          _bossPausedByMe = false;
          final CastController? cast = _cast;
          if (cast != null) {
            unawaited(
              cast.resume().catchError(
                (Object error) => debugPrint('boss key cast resume error: $error'),
              ),
            );
          } else {
            unawaited(_player?.play() ?? Future<void>.value());
          }
        }
        return;
      }
      if (bossAutoStopNotifier.value) {
        final CastController? cast = _cast;
        if (cast != null) {
          _bossPausedByMe = true;
          unawaited(
            cast.pause().catchError(
              (Object error) => debugPrint('boss key cast pause error: $error'),
            ),
          );
        } else if (_playing) {
          _bossPausedByMe = true;
          unawaited(_player?.pause() ?? Future<void>.value());
        }
      }
      await _setBossWindowVisible(false);
      _bossHidden = true;
    } catch (error) {
      debugPrint('boss key toggle error: $error');
    } finally {
      _bossBusy = false;
    }
  }

  /// Sembunyikan/pulihkan jendela yang terlihat saat ini: saat pendaftaran hotkey asli berhasil, gunakan asli (ia mengetahui jendela kecil
  /// Di mana, saluran jendela utama tidak bisa menyembunyikan jendela kecil); jika tidak, fallback ke window_manager (jendela utama,
  /// Cukup untuk platform tanpa jendela kecil). Gagal hanya dicatat di log, tidak menghentikan pause/lanjut putar.
  Future<void> _setBossWindowVisible(bool visible) async {
    try {
      if (_bossNative) {
        await _bossKeyChannel.invokeMethod<void>(
          visible ? 'show' : 'hide',
        );
        return;
      }
      if (visible) {
        await windowManager.restore();
        await windowManager.show();
        await windowManager.focus();
      } else {
        // Tidak ada hotkey global untuk fallback mode, setelah disembunyikan tidak ada yang bisa menekannya kembali: gunakan minimize sebagai ganti,
        // ikon di taskbar selalu ada untuk diklik kembali (Linux selalu menggunakan path ini).
        await windowManager.minimize();
      }
    } catch (error) {
      debugPrint('boss key window ${visible ? 'show' : 'hide'} error: $error');
    }
  }

  /// Fallback saat keluar halaman: biarkan native mengatur ulang pin judul macOS untuk menghindari jendela tetap melayang setelah keluar dari halaman pemutaran.
  /// di dispose adalah fire-and-forget, abaikan pengecualian hanya log; platform non-macOS tidak memiliki implementasi channel ini,
  /// Pemanggilan akan ditangkap oleh MissingPluginException dan tidak langsung dikirim.
  void _resetWindowPin() {
    if (!_isMacOSPlatform) return;
    unawaited(
      _windowPinChannel.invokeMethod<void>('unpin').catchError(
        (Object error) => debugPrint('window pin unpin error: $error'),
      ),
    );
  }

  /// Sinkronkan rasio aspek video ke jendel desktop kecil, agar native dapat membatasi ukuran jendela sesuai rasio gambar dan menghilangkan border hitam.
  /// Windows dan macOS secara asli mengimplementasikan `setAspectRatio`.
  Future<void> _syncMiniPlayerAspectRatio(double aspect) async {
    if (!_miniPlayerSupported || !(aspect > 0) || !aspect.isFinite) return;
    try {
      await _miniPlayerChannel.invokeMethod<void>('setAspectRatio', aspect);
    } catch (error) {
      debugPrint('mini player aspect ratio error: $error');
    }
  }

  Future<void> _toggleMiniPlayer() async {
    if (_windowBusy) return;
    _windowBusy = true;
    final bool entering = !_miniPlayer;
    try {
      // Jendela kecil hanya menampilkan satu video saat ini, episode berikutnya yang di-pramu dilepaskan.
      if (entering) {
        _disposePreload();
        // Saat rotasi aktif, masuk dulu ke jendela kecil; tampilan jendela utama akan dipindah, orientasi diatur normal dulu.
        _resetScreenRotationIfAny();
        // sinkronkan rasio video dulu, agar enter saat membuat window langsung posisi sesuai rasio, hindari hitam instan.
        if (_videoWidth > 0 && _videoHeight > 0) {
          await _syncMiniPlayerAspectRatio(_videoWidth / _videoHeight);
        }
      }
      // macOS dari fullscreen ke window: native enter pertama keluar fullscreen, tunggu transisi selesai pindah view, 
      // Di sini pertama-tama ingat status sumber, setelah keluar dari window kecil kembalikan ke layar penuh (lihat [_miniWasFullscreen]).
      if (entering && _isMacOSPlatform) {
        _miniWasFullscreen = _isFullscreen;
      }
      // Sembunyikan bilah kontrol terlebih dahulu untuk menghindari overflow saat jendela dikecilkan; Tampilkan kembali saat jendela diperbesar.
      if (entering) setState(() => _miniPlayer = true);
      await _miniPlayerChannel.invokeMethod<void>(
        entering ? 'enter' : 'exit',
        entering ? _videoHeight > _videoWidth : null,
      );
      if (!entering && mounted) {
        setState(() {
          _miniPlayer = false;
          _miniSeekPreview = null;
        });
        // Tambahan untuk layar penuh: jendela utama Windows tetap penuh tanpa langkah ini; macOS native
        // fullscreen sudah keluar saat masuk small window, gunakan path yang sama persis dengan tombol F fullscreen. Gagal
        // Hanya kembali ke mode window ([_applyWindowsFullscreen] akan memulihkan bilah judul di dalamnya),
        // [_isFullscreen] ikut kembali ke posisi semula, tidak menampilkan status layar penuh palsu.
        if (_miniWasFullscreen && _isMacOSPlatform) {
          _miniWasFullscreen = false;
          try {
            await _applyWindowsFullscreen(true);
          } catch (error) {
            debugPrint('mini player fullscreen restore error: $error');
            if (mounted) setState(() => _isFullscreen = false);
          }
        }
      }
    } catch (error) {
      _miniWasFullscreen = false;
      if (entering && mounted) setState(() => _miniPlayer = false);
      debugPrint('mini player error: $error');
    } finally {
      _windowBusy = false;
    }
  }

  /// Beralih mode layar penuh di Windows: sembunyikan bilah judul sistem terlebih dahulu, lalu masuk ke layar penuh jendela; saat keluar, keluar dari layar penuh terlebih dahulu
  /// Pulihkan bilah judul lagi (finally memastikan pasti dipulihkan, hindari sementara tanpa bilah judul).
  Future<void> _applyWindowsFullscreen(bool fullscreen) async {
    if (fullscreen) {
      await windowManager.setTitleBarStyle(
        TitleBarStyle.hidden,
        windowButtonVisibility: false,
      );
      try {
        await windowManager.setFullScreen(true);
      } catch (_) {
        // Gagal masuk layar penuh harus kembalikan bilah judul, kalau tidak jendela tidak ada bilah judul juga bukan layar penuh.
        await windowManager.setTitleBarStyle(TitleBarStyle.normal);
        rethrow;
      }
      return;
    }
    try {
      await windowManager.setFullScreen(false);
    } finally {
      await windowManager.setTitleBarStyle(TitleBarStyle.normal);
      // Fallback: Dalam mode layar penuh, window_manager akan menandai jendela sebagai tidak dapat di-resize,
      // Beberapa jalur gagal bisa tertinggal, gejalanya bilah judul tidak bisa digeser dan bingkai tidak bisa ditarik.
      await windowManager.setResizable(true);
      // macOS pin oleh native WindowPinManager kelola, setelah keluar fullscreen dia sendiri mendengar
      // didExitFullScreenNotification restores floating level, Dart doesn't interfere.
    }
  }

  /// Kembalikan jendela utama ke keadaan 'dapat digeser / dapat diubah ukurannya / bilah judul sistem'.
  ///
  /// Hanya digunakan di halaman pemutaran Windows; jalur seperti gagal fullscreen atau dispose yang terputus dapat meninggalkan sisa.
  /// Tanpa bilah judul atau status antara yang tidak dapat di-resize.
  Future<void> _ensureWindowInteractive() async {
    if (!_isWindowFullscreenPlatform) {
      return;
    }
    try {
      await windowManager.setResizable(true);
      await windowManager.setTitleBarStyle(TitleBarStyle.normal);
    } catch (error) {
      debugPrint('windowManager restore interactive error: $error');
    }
  }

  /// pemulihan path saat dispose: abaikan pengecualian, hanya log, tidak memblok penghancuran.
  Future<void> _restoreWindowsWindow() async {
    try {
      await _applyWindowsFullscreen(false);
    } catch (error) {
      debugPrint('windowManager restore error: $error');
    }
    await _ensureWindowInteractive();
  }

  /// Peralihan layar penuh: desktop (Windows) menggunakan jendela tanpa judul untuk layar penuh (tidak mengubah orientasi,
  /// Jangan gerakkan bilah sistem); ponsel mempertahankan "mode lanskap paksa + bilah sistem imersif" asli.
  Future<void> _toggleFullscreen() async {
    if (_miniPlayer || _windowBusy) return;
    final bool fullscreen = !_isFullscreen;
    setState(() => _isFullscreen = fullscreen);
    if (_isWindowFullscreenPlatform) {
      _windowBusy = true;
      try {
        await _applyWindowsFullscreen(fullscreen);
      } catch (error) {
        debugPrint('windowManager fullscreen error: $error');
        // gagal switch, rollback UI state, jangan tampilkan state fullscreen palsu.
        if (mounted && _isFullscreen == fullscreen) {
          setState(() => _isFullscreen = !fullscreen);
        }
        return;
      } finally {
        _windowBusy = false;
      }
      if (!mounted) return;
      // Masuk/keluar mode layar penuh di desktop akan menampilkan ulang bilah kontrol dan mereset timer: saat diputar, tekan idle timeout
      // Sembunyikan, tampilkan saat jeda.
      _showControls();
      return;
    }
    if (fullscreen) {
      if (_useRotatedFullscreen) {
        // pseudo landscape: hanya lock orientation portrait untuk mencegah rotasi fisik memicu resize window, gambar
        // Memutar layar ke orientasi normal (ScreenRotationScope); bar imersi tetap terlipat.
        // exception: sudah dalam landscape saat window dibuka karena user memutar fisik,
        // Hanya kenali mode layar penuh (layout sudah landscape), tidak mengunci portrait (itu akan memicu
        // Resize untuk kembali ke mode potret, memindahkan frame beku yang harus dihindari kembali),
        // juga tidak ada rotasi seluruh pohon (Scope landscape guard akan melewatkinya); klik sekali lagi
        // Keluar cabang untuk kembali ke mode potret, konsisten dengan periluan keluar fisik lanskap.
        final bool physicallyLandscape =
            screenRotationTurns.value % 4 == 0 &&
            MediaQuery.orientationOf(context) == Orientation.landscape;
        if (!physicallyLandscape) {
          SystemChrome.setPreferredOrientations(<DeviceOrientation>[
            DeviceOrientation.portraitUp,
          ]);
          screenRotationTurns.value = 1;
        }
      } else {
        SystemChrome.setPreferredOrientations(<DeviceOrientation>[
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
        ]);
      }
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      // Saat masuk layar penuh langsung mulai hitung waktu, setelah 2 detik pemutaran sembunyikan kontrol.
      _scheduleControlsHide();
    } else {
      // Keluar layar penuh kembali ke mode potret: batalkan timer dan pastikan kontrol terlihat.
      _showControls(autoHide: false);
      // Keluar dari mode pseudo-lanskap reset seluruh rotasi (window tidak perlu diputar, tidak perlu menunggu sistem kembali normal).
      // Reset tanpa syarat: saat membentangkan layar lipat dalam mode layar penuh palsu, _useRotatedFullscreen akan
      // false (shortestSide crosses 600), conditional logic misses reset causing whole app to rotate hang;
      // Cabang ini hanya berjalan di non-platform desktop, rotasi desktop tidak akan mencapai sini.
      _resetScreenRotationIfAny();
      SystemChrome.setPreferredOrientations(<DeviceOrientation>[
        DeviceOrientation.portraitUp,
      ]);
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      // Tunggu arah dipulihkan baru prefetch, hindari masih dalam mode lanskap saat diblokir.
      Future<void>.delayed(const Duration(milliseconds: 400), () {
        if (mounted) {
          unawaited(_prefetchNext());
        }
      });
    }
  }

  /// Mesin status desktop"putar ulang layar": 0 → searah jarum jam 90° → berlawanan jarum jam 90° → kembali ke semula, loop.
  ///
  /// Saat diputar pertama kali, masuk ke layar penuh secara otomatis (putaran berarti mengisi layar fisik yang diletakkan vertikal);
  /// Jika gagal link window full-screen (mis. lingkungan uji tidak ada window_manager channel), hanya log saja,
  /// [_toggleFullscreen] secara internal akan mengembalikan status UI, tidak menghentikan rotasi itu sendiri. Pemulihan tidak dipaksakan
  /// Keluar dari layar penuh, pengaturan layar penuhan diurus oleh saklar terpisah.
  Future<void> _cycleScreenRotation() async {
    if (_miniPlayer || _windowBusy) return;
    if (screenRotationTurns.value % 4 == 0 && !_isFullscreen) {
      await _toggleFullscreen();
    }
    const List<int> cycle = <int>[0, 1, 3];
    final int current = screenRotationTurns.value % 4;
    screenRotationTurns.value = cycle[(cycle.indexOf(current) + 1) % 3];
  }

  /// Saat rotasi aktif, arah dipulihkan dulu sebelum masuk ke jendela kecil: jendela kecil memindahkan tampilan jendela utama ke jendela terapung terpisah,
  /// Bentuk jendela saat rotasi tidak dapat diprediksi.
  void _resetScreenRotationIfAny() {
    if (screenRotationTurns.value % 4 != 0) {
      screenRotationTurns.value = 0;
    }
  }

  void _toggleMute() {
    setState(() => _muted = !_muted);
    _player?.setVolume(_muted ? 0 : _volume * 100);
  }

  void _setVolume(double value) {
    setState(() {
      _volume = value;
      _muted = value <= 0.01;
    });
    _player?.setVolume(_volume * 100);
  }

  /// Container lapisan bawah halaman pemutaran yang seragam (pemilihan episode / resolusi / kecepatan putar berbagi gaya yang sama).
  Future<T?> _showPlayerSheet<T>({required WidgetBuilder builder}) {
    // Saat mode lanskap di ponsel, layar menjadi lebar dan pendek, popup dibatasi lebarnya dan di-center agar opsi tidak menjadi kotak besar.
    // Kriteria konsisten dengan [_isMobilePlatform] pakai shortestSide: lebar layar utama ponsel dalam mode lanskap
    // Umumnya lebih dari 720 (844/851/932), kalau pakai lebar bakal semua terlewat.
    final Size size = MediaQuery.sizeOf(context);
    final bool phoneLandscape =
        size.width > size.height && size.shortestSide < 600;
    return showModalBottomSheet<T>(
      context: context,
      backgroundColor: AppTokens.immersiveSurface,
      isScrollControlled: true,
      constraints: phoneLandscape
          ? const BoxConstraints(maxWidth: _phoneSheetMaxWidth)
          : null,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: builder,
    );
  }

  /// Lebar maksimum lapisan bawah saat mode lanskap di ponsel.
  static const double _phoneSheetMaxWidth = 460;

  /// Pengaturan putar pada perangkat seluler: sisi kanan 'Pengaturan' dan tekan lama di tengah berbagi akses yang sama.
  void _showPlayerActions() {
    final (String label, bool done) = _downloadStateOf(_currentEpisodeId);
    showPlayerActionsSheet(
      context,
      autoPlay: _autoPlay,
      onAutoPlayChanged: _setAutoPlay,
      volume: _muted ? 0 : _volume,
      muted: _muted,
      onVolumeChanged: (double value) {
        setState(() {
          _volume = value;
          _muted = value <= 0.01;
        });
        _player?.setVolume(_volume * 100);
      },
      qualityLabel: _currentStream?.definition ?? '',
      onQuality: _showQualitySheet,
      onDanmakuSettings: () => showDanmakuSettings(context),
      downloadLabel: label.isEmpty ? 'Unduh Episode Ini' : label,
      downloadDone: done,
      onDownload: done ? null : () => _downloadCurrentEpisode(),
      // "Salin judul" global: sekali ketuk langsung masuk clipboard.
      // Judul drama ikut membawa episode aktif: "Judul - Episode N".
      dramaTitle: _activeDrama.title,
      episodeNumber: _episode,
      episodeTitle: _copyEpisodeTitle(),
      // 'Kontrol layar potret' hanya berfungsi di ponsen mode potret (issue #161), tidak ditampilkan saat mode lanskap membuka popup.
      showPortraitControls: _isMobilePlatform && !_isWideLayout,
    );
  }

  /// Teks judul episode untuk "Salin judul episode": gabungan judul drama
  /// dan judul episode server (bila ada) atau nomor episode.
  String _copyEpisodeTitle() {
    final String title = episodeUi(_titleForEpisode(_episode)).trim();
    final String base = _activeDrama.title.trim();
    if (title.isEmpty || title == 'Episode $_episode') {
      return '$base - Episode $_episode';
    }
    return '$base - $title';
  }

  /// episodeId dari episode saat ini (diisi ulang oleh server saat boot; saat fallback lokal, ini adalah id lokal episode).
  String get _currentEpisodeId => _resolvedEpisodeId;

  /// Status tombol unduhan di toolbar desktop (dibaca sekali per build untuk menghindari pemindaian berulang).
  bool get _downloadDoneNow => _downloadStateOf(_currentEpisodeId).$2;
  String get _downloadLabelNow => _downloadStateOf(_currentEpisodeId).$1;

  /// Teks status unduhan episode saat ini; jika sudah diunduh atau dalam antrian, kembalikan (label, true).
  (String, bool) _downloadStateOf(String episodeId) {
    if (episodeId.isEmpty) {
      // Episode ini belum terparse (saat pergantian episode): ditampilkan sebagai dapat diunduh, klik akan
      // _downloadCurrentEpisode blocks; can't mark as 'downloaded' to mislead user.
      return ('', false);
    }
    final DownloadSnapshot? snapshot =
        ref.read(downloadStoreProvider).value;
    if (snapshot != null && snapshot.hasEpisode(_seriesId, episodeId)) {
      return ('Terunduh', true);
    }
    final DownloadManager manager = ref.read(downloadManagerProvider);
    if (manager.isQueuedOrRunning(episodeId)) {
      final double progress = manager.progressOf(episodeId).value;
      return progress > 0
          ? ('Mengunduh ${(progress * 100).toStringAsFixed(0)}%', true)
          : ('Mengantre unduhan', true);
    }
    return ('', false);
  }

  /// Unduh episode saat ini (entri dari popup pengaturan pemutaran / bilah desktop).
  void _downloadCurrentEpisode() {
    final String episodeId = _currentEpisodeId;
    if (episodeId.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Episode ini belum siap, coba lagi nanti')),
      );
      return;
    }
    ref
        .read(downloadManagerProvider)
        .enqueue(
          _activeDrama,
          EpisodeInfo(
            id: episodeId,
            seriesId: _seriesId,
            number: _episode,
            title: '',
            playable: true,
          ),
        );
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text('Ditambahkan ke unduhan: Episode $_episode, pantau progres di"Unduhan Saya"')),
      );
  }

  Future<void> _showEpisodes() async {
    // Idempoten: jika panel sudah dalam status 'Mempersiapkan / Membuka', langsung diabaikan untuk menghindari multiple popup karena klik berulang.
    if (_episodesSheetOpen) {
      return;
    }
    _episodesSheetOpen = true;
    try {
      // Daftar musim mungkin belum di-cache (baru masuk halaman pemutaran dari beranda): hanya future yang diberikan ke panel,
      // Panel dibuka dulu, data musim diisi nanti, agar tidak terasa kliknya.
      final Future<List<SeasonInfo>> seasonsFuture = _loadSeasons();
      final _EpisodePick? picked = await _showPlayerSheet<_EpisodePick>(
        builder: (BuildContext context) => _EpisodeSheet(
          episodes: _episodes,
          current: _episode,
          seasonsFuture: seasonsFuture,
          currentSeriesId: _seriesId,
          dramaTitle: _activeDrama.title,
          // Saat musim lain diklik, daftar episode musim tersebut diambil sesuai permintaan; di dalam panel, daftar diubah terlebih dahulu, lalu menunggu pengguna memilih episode.
          loadEpisodes: (String seriesId) =>
              ref.read(playbackRepositoryProvider).episodes(seriesId),
        ),
      );
      if (picked == null || !mounted) {
        return;
      }
      if (picked.seriesId != _seriesId) {
        // Ganti musim + ganti episode efektif bersamaan: setelah menemukan info musim yang sesuai, buka ulang seluruhnya.
        // Jika panel bisa diklik ke musim lain, berarti daftar musim sudah lama ada, di sini tidak benar-benar menunggu.
        final List<SeasonInfo> seasons = await seasonsFuture;
        if (!mounted) {
          return;
        }
        for (final SeasonInfo season in seasons) {
          if (season.seriesId == picked.seriesId) {
            _switchSeason(season, episode: picked.number);
            break;
          }
        }
        return;
      }
      if (picked.number != _episode) {
        if (_switchingQuality) {
          return;
        }
        _persistProgress(force: true);
        if (_isWindowsPlatform) _disposePreload();
        setState(() => _episode = picked.number);
        _boot();
      }
    } finally {
      _episodesSheetOpen = false;
    }
  }

  /// Ambil daftar multi-musim; halaman pemutaran mungkin masuk dari Ikuti Drama/Riwayat, fetch sekali lagi jika cache miss.
  Future<List<SeasonInfo>> _loadSeasons() async {
    final SeriesDetailData? cached =
        ref.read(seriesDetailProvider(widget.drama.id)).value;
    if (cached != null) {
      return cached.isMultiSeason ? cached.seasons : const <SeasonInfo>[];
    }
    try {
      final SeriesDetailData detail =
          await ref.read(seriesDetailProvider(widget.drama.id).future);
      return detail.isMultiSeason ? detail.seasons : const <SeasonInfo>[];
    } catch (_) {
      return const <SeasonInfo>[];
    }
  }

  /// Mengambil danmaku untuk episode ini; jika gagal atau saat berpindah episode, hasil lama langsung dibuang.
  ///
  /// Teks asli tampil dulu agar tidak menunda; terjemahan Bahasa Indonesia
  /// berjalan di belakang dan mengganti seluruh baris begitu siap (per teks
  /// tersimpan di cache disk, jadi episode berikutnya langsung instan).
  ///
  /// Hasil terjemahan juga diisi ke [_langCues] untuk subtitle Indonesia dan
  /// sulih suara TTS — keduanya bekerja walau danmaku melayang dimatikan.
  Future<void> _loadDanmaku(String episodeId) async {
    final String seriesId = _seriesId;
    _danmakuEpisodeId = episodeId;
    // Reset layer bahasa Indonesia: cue episode lama tidak boleh menempel.
    _resetLanguageOverlays();
    if (mounted) {
      setState(() => _danmakuCues = const <DanmakuCue>[]);
    }
    final List<DanmakuCue> cues =
        await ref.read(playbackRepositoryProvider).danmaku(seriesId, episodeId);
    if (!mounted || _danmakuEpisodeId != episodeId) {
      return;
    }
    // Tidak ada lagi teks China yang tampil berjalan: cue China disembunyikan
    // dulu dan muncul begitu versi Indonesia-nya siap (lihat di bawah).
    setState(() {
      _danmakuCues = <DanmakuCue>[
        for (final DanmakuCue cue in cues)
          if (!hasChinese(cue.text)) cue,
      ];
    });
    if (cues.isEmpty) {
      return;
    }
    final List<String> translated = await TranslateService.instance
        .translateAll(
          <String>[for (final DanmakuCue cue in cues) cue.text],
          concurrency: 6,
          maxItems: 120,
        );
    if (!mounted || _danmakuEpisodeId != episodeId || translated.length != cues.length) {
      return;
    }
    final List<DanmakuCue> langCues = <DanmakuCue>[
      for (int i = 0; i < cues.length; i++)
        DanmakuCue(text: translated[i], offsetMs: cues[i].offsetMs),
    ];
    setState(() {
      _langCues = langCues;
      // Danmaku melayang hanya diganti versi Indonesia saat sedang menyala;
      // kalau mati, tampilan tetap seperti sebelumnya (tanpa terjemahan).
      if (_danmakuOn) {
        _danmakuCues = langCues;
      }
    });
  }

  /// Kosongkan subtitle & sulih suara: dipakai saat ganti episode / keluar.
  void _resetLanguageOverlays() {
    _langCues = const <DanmakuCue>[];
    _spokenCueIndex = -1;
    _ttsSpeaking = false;
    _setTtsDuck(false);
    _subtitleText.value = null;
    unawaited(IndonesianTts.instance.stop());
  }

  /// Cari indeks cue terakhir dengan offset <= [position] (binary search).
  /// Mengembalikan -1 bila posisi masih sebelum cue pertama.
  int _findLangCueIndex(Duration position) {
    int low = 0;
    int high = _langCues.length - 1;
    int found = -1;
    while (low <= high) {
      final int mid = (low + high) >> 1;
      if (_langCues[mid].offsetMs <= position.inMilliseconds) {
        found = mid;
        low = mid + 1;
      } else {
        high = mid - 1;
      }
    }
    return found;
  }

  /// Sinkronkan subtitle Indonesia & sulih suara TTS dengan posisi video.
  /// Dipanggil dari listener position; harus murah (tanpa setState).
  void _updateLanguageOverlays(Duration position) {
    final bool subtitleOn = indonesianSubtitleNotifier.value;
    final bool ttsOn = indonesianTtsNotifier.value;
    if ((!subtitleOn && !ttsOn) || _langCues.isEmpty) {
      if (_subtitleText.value != null) {
        _subtitleText.value = null;
      }
      return;
    }
    final int index = _findLangCueIndex(position);
    // Subtitle: tampilkan baris terakhir yang belum lepas jendela tampil.
    if (subtitleOn && index >= 0) {
      final DanmakuCue cue = _langCues[index];
      final int shownMs = position.inMilliseconds - cue.offsetMs;
      final String? next = shownMs >= 0 && shownMs <= kSubtitleHoldMs
          ? cue.text
          : null;
      if (_subtitleText.value != next) {
        _subtitleText.value = next;
      }
    } else if (_subtitleText.value != null) {
      _subtitleText.value = null;
    }
    // TTS: hanya cue yang baru muncul dibacakan; cue basi hasil seek ke
    // depan ditandai lewat tanpa suara agar tidak menumpuk tertinggal.
    if (ttsOn && index >= 0 && !_ttsSpeaking && index != _spokenCueIndex) {
      final DanmakuCue cue = _langCues[index];
      final int shownMs = position.inMilliseconds - cue.offsetMs;
      if (shownMs >= 0 && shownMs <= kTtsFreshWindowMs) {
        _spokenCueIndex = index;
        unawaited(_speakLangCue(cue.text));
      } else if (index > _spokenCueIndex) {
        _spokenCueIndex = index;
      }
    }
  }

  /// Bacakan satu baris terjemahan; volume video diturunkan selama bicara.
  Future<void> _speakLangCue(String text) async {
    if (_ttsSpeaking) {
      return;
    }
    _ttsSpeaking = true;
    _setTtsDuck(true);
    try {
      await IndonesianTts.instance.speak(text);
    } finally {
      _ttsSpeaking = false;
      _setTtsDuck(false);
    }
  }

  /// Ducking volume video (25% saat TTS bicara); pulih saat bicara selesai.
  void _setTtsDuck(bool duck) {
    if (duck == _ttsDucked) {
      return;
    }
    _ttsDucked = duck;
    final Player? player = _player;
    if (player == null) {
      return;
    }
    final double base = _muted ? 0 : _volume;
    unawaited(player.setVolume((duck ? base * 0.25 : base) * 100));
  }

  /// Pref TTS berubah dari setelan: matikan/nyalakan sisi pemutar.
  void _onIndonesianTtsPrefChanged() {
    if (indonesianTtsNotifier.value) {
      unawaited(IndonesianTts.instance.warmup());
    } else {
      _spokenCueIndex = -1;
      _ttsSpeaking = false;
      _setTtsDuck(false);
      unawaited(IndonesianTts.instance.stop());
    }
  }

  /// Saklar danmaku: diingat secara global, dipertahankan lintas drama dan sesi seperti kecepatan putar.
  void _toggleDanmaku() {
    setState(() => _danmakuOn = !_danmakuOn);
    unawaited(saveDanmakuEnabled(_danmakuOn));
  }

  /// Pergantian musim: Kemajuan dicatat per musim, jadi simpan musim saat ini terlebih dahulu, lalu ganti secara keseluruhan dengan musim baru dan mulai memutar.
  /// [episode] (episode yang dipilih di panel episode, default episode 1).
  void _switchSeason(SeasonInfo season, {int episode = 1}) {
    if (season.seriesId == _seriesId || _switchingQuality) {
      return;
    }
    if (season.episodeCount <= 0) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(content: Text('Musim ini belum tayang, segera hadir')),
        );
      return;
    }
    _persistProgress(force: true);
    // Prefetch / Preload berisi alamat musim sebelumnya, jika tidak dibersihkan akan memutar episode yang salah.
    _clearPrefetch();
    _disposePreload();
    setState(() {
      _activeDrama = dramaForSeason(widget.drama, season);
      _seriesId = season.seriesId;
      _episode = episode;
      _episodeCount = season.episodeCount;
      _episodes = const <EpisodeInfo>[];
    });
    _boot();
  }

  Future<void> _showQualitySheet() async {
    if (_switchingQuality) {
      return;
    }
    final StreamInfo? picked = await _showPlayerSheet<StreamInfo>(
      builder: (BuildContext context) => _QualitySheet(
        streams: _bundle?.streams ?? const <StreamInfo>[],
        currentDefinition: _currentStream?.definition ?? '',
      ),
    );
    if (picked == null || !mounted) {
      return;
    }
    // Tidak beralih untuk episode yang sama.
    if (picked.definition == _currentStream?.definition) {
      return;
    }
    await _switchQuality(picked);
  }

  Future<void> _showSpeedSheet() async {
    final double? picked = await _showPlayerSheet<double>(
      builder: (BuildContext context) => _SpeedSheet(current: _rate),
    );
    if (picked == null || picked == _rate) {
      return;
    }
    _applyRate(picked);
  }

  /// Perubahan kecepatan putar langsung berlaku dan diingat: status disimpan di [_rate], pergantian episode/kualitas dipertahankan oleh _boot.
  /// Simultaneously menulis ke preferensi lokal, nilai ini digunakan kembali saat membuka drama apa pun berikutnya.
  void _applyRate(double rate) {
    setState(() => _rate = rate);
    _player?.setRate(rate);
    unawaited(rememberPlaybackRate(rate));
  }

  /// Label singkat kecepatan putar di tombol kanan: 1.0 menampilkan 'kecepatan putar', yang lain menampilkan seperti '1.5x'.
  String get _speedLabel => _rate == 1.0 ? 'Kecepatan' : '${_compactRate(_rate)}x';

  static String _compactRate(double rate) {
    if (rate == rate.roundToDouble()) {
      return rate.toStringAsFixed(0);
    }
    return '$rate';
  }

  void _togglePlay() {
    // Saat casting, klik gambar / spasi: tampilkan panel casting, bukan memulai pemutaran lokal kembali.
    if (_cast != null) {
      unawaited(_openCast());
      return;
    }
    _player?.playOrPause();
  }

  /// Tabel shortcut keyboard desktop (↔ pemetaan kunci/mouse untuk gerakan mobile, lihat dokumentasi kelas).
  ///
  /// Spasi tidak ada di tabel: ditangani oleh HardwareKeyboard handler sebagai fallback (klik kontrol mengambil fokus
  /// Nanti CallbackShortcuts akan tidak berfungsi, lihat [_handleKeyEvent]).
  ///
  /// Gunakan handler yang sama batch untuk gesture/tombol yang ada; autofocus [Focus] hanyalah biasa
  /// Node fokus (bukan input teks), tidak membuka keyboard virtual juga tidak merebut fokus input dari tempat lain——halaman ini
  /// Jika tidak ada input teks dalam rentang ini, popup (pilih episode/kejernihan/kecepatan) adalah rute terpisah, saat dibuka
  /// Fokus berpindah, shortcut berhenti berfungsi secara otomatis, setelah ditutup kembali ke halaman ini dilanjutkan.
  Map<ShortcutActivator, VoidCallback> get _shortcutBindings {
    final Map<ShortcutActivator, VoidCallback> bindings =
        <ShortcutActivator, VoidCallback>{
      const SingleActivator(LogicalKeyboardKey.keyM): _toggleMute,
      const SingleActivator(LogicalKeyboardKey.keyF): _toggleFullscreen,
      const SingleActivator(LogicalKeyboardKey.escape): () {
        if (_miniPlayer) {
          _toggleMiniPlayer();
        } else if (_isFullscreen) {
          _toggleFullscreen();
        }
      },
    };
    // boss key (issue #159): In-app path when app gains focus. Windows/macOS
    // Ketika hotkey global sudah terdaftar, sistem operasi akan mengonsumsi kombinasi tombol tersebut terlebih dahulu, sehingga tidak akan ada double trigger di sini;
    // Hanya ada satu path ini di Linux. Pemulihan serupa: setelah jendela disembunyikan, path dalam aplikasi tidak menerima key,
    // Bergantung pada hotkey global (atau setelah klik ikon di taskbar dan sekali langsung lanjutkan pemutaran—mode tersembunyi dipulihkan dari luar
    // Saat _bossHidden masih true, tombol berikutnya 'kembalikan' lanjut putar, state konsisten).
    if (_bossKeySupported && bossKeyEnabledNotifier.value) {
      bindings[bossKeyComboNotifier.value.activator] = () =>
          unawaited(_toggleBossKey());
    }
    // Saat kontrol terlihat, tombol arah dikembalikan ke sistem fokus (berpindah di dalam kontrol), tidak lagi mengambil alih untuk pergantian episode/cepat maju.
    // Desktop keyboard tetap mempertahankan shortcut master: pengguna mouse tidak bergantung pada tombol arah untuk fokus.
    if (!_controlsVisible || _isDesktopPlatform) {
      bindings[const SingleActivator(LogicalKeyboardKey.arrowUp)] =
          _playPrevious;
      bindings[const SingleActivator(LogicalKeyboardKey.pageUp)] = _playPrevious;
      bindings[const SingleActivator(LogicalKeyboardKey.arrowDown)] = _playNext;
      bindings[const SingleActivator(LogicalKeyboardKey.pageDown)] = _playNext;
      bindings[const SingleActivator(LogicalKeyboardKey.arrowLeft)] =
          () => _seekBy(-_keyboardSeekStep);
      // Desktop → Dikelola secara eksklusif oleh [_handleArrowRight] (tekan untuk maju cepat / tekan lama untuk kecepatan putar sementara);
      // Ponsel / TV tidak punya perangkat keras desktop itu, fast-forward tetap lewat sini.
      if (!_isDesktopPlatform) {
        bindings[const SingleActivator(LogicalKeyboardKey.arrowRight)] =
            () => _seekBy(_keyboardSeekStep);
      }
    }
    return bindings;
  }

  /// Sinkronisasi fokus saat bilah kontrol muncul/hilang: saat muncul, fokus ditempatkan pada tombol 'Putar/Jeda'; saat hilang, kembalikan ke halaman.
  ///
  /// Di remote ini satu-satunya penjelasan untuk "Tekan OK sekarang memengaruhi apa", dikombinasikan dengan outline fokus global
  /// Pengguna baru bisa melihat tombol mana yang sedang disentuhnya.
  // Awalnya false: kontrol bar frame pertama selalu terlihat. Jika true, akan dianggap "Tidak berubah" dan
  // tidak request focus sama sekali, saat remote masuk focus tetap di Focus page.
  bool _syncedControlsVisible = false;

  /// Node fokus tingkat halaman (terpasang pada [Focus] dari [CallbackShortcuts]).
  ///
  /// Setelah lapisan kontrol disusun, fokus harus dikembalikan ke sana: `_playButtonFocus.unfocus()` secara default menggunakan
  /// [UnfocusDisposition.scope], akan menghapus seluruh FocusScope bersama-sama,
  /// Subtree CallbackShortcuts kehilangan fokus, arahkan tombol / F / M / Esc semua tidak berfungsi.
  final FocusNode _pageFocus = FocusNode(debugLabel: 'player.page');

  void _syncControlsFocus() {
    if (_controlsVisible == _syncedControlsVisible) {
      return;
    }
    _syncedControlsVisible = _controlsVisible;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      if (_controlsVisible && !_controlsLocked) {
        _requestPlayFocus('sync');
      } else {
        _releaseControlsFocus();
      }
    });
  }

  /// Saat lapisan kontrol disusun/dikunci, fokus dikembalikan ke halaman.
  ///
  /// Secara eksplisit jatuh ke [_pageFocus], node anak lain di lapisan kontrol (senyap / pilih episode...) ikut terpengaruh.
  /// Dikeluarkan, tidak akan dibiarkan ada posisi fokus yang tidak terlihat.
  void _releaseControlsFocus() {
    _cancelFocusRetry();
    // Saat popup/rute lain menutupi, fokus tetap pada mereka, tidak diambil-alih.
    if (_route?.isCurrent != true) {
      return;
    }
    _pageFocus.requestFocus();
  }

  /// Sisa frame untuk mencoba minta fokus lagi (lihat [_scheduleFocusRetry]).
  int _focusRetryFrames = 0;
  bool _focusRetryScheduled = false;

  void _cancelFocusRetry() {
    _focusRetryFrames = 0;
  }

  /// Permintaan fokus tombol putar, dan jika tidak didapat, diganti dengan frame callback dua kali.
  ///
  /// Kontrol mungkin belum terpasang ke pohon sebelum penataan lapisan fokus selesai (bilah kontrol memiliki fade-in/kondisional build),
  /// requestFocus gagal satu kali, tidak akan ada kesempatan kedua.
  ///
  /// Jangan gunakan `Future.delayed`: halaman dihancurkan / lapisan kontrol ditutup / pengguna sudah memindahkan fokus ke tempat lain
  /// pada saat itu, tugas tertunda tidak dapat dicegah atau dibersihkan, dan akan menjadi pending yang masih berjalan setelah halaman ditutup.
  /// timer, juga akan merebut pilihan pengguna sendiri (atau fokus popup).
  void _requestPlayFocus(String why) {
    if (_route?.isCurrent != true) {
      return; // Popup / rute lain di atas: fokus kembali ke situ.
    }
    _playButtonFocus.requestFocus();
    debugPrint(
      '[tv-focus] $why hasFocus=${_playButtonFocus.hasFocus} '
      'attached=${_playButtonFocus.context != null} '
      'visible=$_controlsVisible locked=$_controlsLocked',
    );
    _focusRetryFrames = 2;
    _scheduleFocusRetry();
  }

  void _scheduleFocusRetry() {
    if (_focusRetryScheduled) {
      return;
    }
    _focusRetryScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _focusRetryScheduled = false;
      if (!mounted || _focusRetryFrames <= 0) {
        return;
      }
      // Menyembunyikan / Mengunci / Popup: tidak lagi memfokuskan.
      if (!_controlsVisible || _controlsLocked || _route?.isCurrent != true) {
        _focusRetryFrames = 0;
        return;
      }
      final FocusNode? primary = FocusManager.instance.primaryFocus;
      final bool pageLevel =
          primary == null ||
          primary is FocusScopeNode ||
          identical(primary, _pageFocus) ||
          identical(primary, _playButtonFocus);
      if (!pageLevel) {
        // User sudah memilih kontrol lain: jangan rebut.
        _focusRetryFrames = 0;
        return;
      }
      if (_playButtonFocus.hasFocus) {
        _focusRetryFrames = 0;
        return;
      }
      _focusRetryFrames--;
      _playButtonFocus.requestFocus();
      debugPrint(
        '[tv-focus] retry hasFocus=${_playButtonFocus.hasFocus} '
        'attached=${_playButtonFocus.context != null}',
      );
      _scheduleFocusRetry();
    });
  }

  void _seekToFraction(double fraction) {
    if (_cast != null) {
      return;
    }
    final Player? player = _player;
    if (player == null) {
      return;
    }
    final Duration total = player.state.duration;
    if (total == Duration.zero) {
      return;
    }
    player.seek(total * fraction.clamp(0.0, 1.0));
  }

  /// Tekan lama dimulai: sementara kecepatan berubah ke [_activeHoldRate], lepas kembali ke kecepatan asli.
  /// Perilaku sisi kiri dan kanan konsisten (fast-forward/rewind diberikan ke geser kiri/kanan) .
  void _startHoldSpeed() {
    final Player? player = _player;
    if (player == null || _holdSpeedActive) {
      return;
    }
    _holdSpeedActive = true;
    player.setRate(_activeHoldRate);
    if (mounted) {
      setState(() {});
    }
  }

  void _stopHoldSpeed() {
    if (!_holdSpeedActive) {
      return;
    }
    _holdSpeedActive = false;
    _player?.setRate(_rate);
    if (mounted) {
      setState(() {});
    }
  }

  void _onSwipeTick() {
    final Animation<double>? animation = _swipeAnimation;
    if (animation == null || !mounted) {
      return;
    }
    setState(() => _swipeDy = animation.value);
  }

  Future<void> _animateSwipe(
    double target, {
    Duration duration = const Duration(milliseconds: 240),
  }) {
    final Completer<void> done = Completer<void>();
    _swipeController.stop();
    _swipeAnimation = Tween<double>(begin: _swipeDy, end: target).animate(
      CurvedAnimation(parent: _swipeController, curve: Curves.easeOutCubic),
    );
    _swipeController.duration = duration;
    // stop() akan membatalkan ticker; gunakan whenCompleteOrCancel untuk memastikan Future terealisasi,
    // Kalau tidak, geser cepat kedua akan membuat _commitSwipe sebelumnya terhenti selamanya.
    final TickerFuture ticker = _swipeController.forward(from: 0);
    ticker.whenCompleteOrCancel(() {
      _swipeAnimation = null;
      if (!done.isCompleted) {
        done.complete();
      }
    });
    return done.future;
  }

  void _onVerticalDragStart(DragStartDetails details) {
    if (!_isMobilePlatform) {
      return;
    }
    // Batalkan pengajuan/lenturan sebelumnya yang belum selesai, hindari animasi lama masih mengubah nomor episode setelah lepas tangan.
    _swipeToken++;
    _swipeController.stop();
  }

  void _onVerticalDragUpdate(DragUpdateDetails details) {
    if (!_isMobilePlatform) {
      return;
    }
    final double height = MediaQuery.sizeOf(context).height;
    final double next = (_swipeDy + details.delta.dy).clamp(-height, height);
    if (next == _swipeDy) {
      return;
    }
    setState(() {
      _swipeDy = next;
      _swipeDirection = next < 0
          ? 1
          : next > 0
          ? -1
          : 0;
    });
  }

  void _onVerticalDragEnd(DragEndDetails details) {
    if (!_isMobilePlatform) {
      return;
    }
    final double height = MediaQuery.sizeOf(context).height;
    final int direction = swipeCommitDirection(
      dy: _swipeDy,
      velocity: details.velocity.pixelsPerSecond.dy,
      height: height,
    );
    if (direction == 0) {
      final int token = ++_swipeToken;
      unawaited(
        _animateSwipe(0, duration: const Duration(milliseconds: 220)).then((_) {
          if (mounted && token == _swipeToken) {
            setState(() => _swipeDirection = 0);
          }
        }),
      );
      return;
    }
    unawaited(_commitSwipe(direction));
  }

  Future<void> _commitSwipe(int direction) async {
    final int token = ++_swipeToken;
    final double height = MediaQuery.sizeOf(context).height;
    await _animateSwipe(-direction * height);
    if (!mounted || token != _swipeToken) {
      return;
    }
    if (direction > 0) {
      _playNext();
      setState(() {
        _swipeDy = 0;
        _swipeDirection = 0;
      });
      return;
    }
    _playPrevious();
    setState(() {
      _swipeDy = 0;
      _swipeDirection = 0;
    });
  }

  EpisodeInfo? _episodeByNumber(int number) {
    for (final EpisodeInfo item in _episodes) {
      if (item.number == number) {
        return item;
      }
    }
    return null;
  }

  /// Layar episode saat ini + danmaku.
  ///
  /// Pisah menjadi metode sendiri: saat diam jangan bungkus Transform——Android mediacodec_embed
  /// Video adalah PlatformView asli, meletakkannya di lapisan Transform akan menyebabkan layar hitam total.
  Widget _buildCurrentVideoLayer(Drama drama) {
    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        if (_controller == null ||
            (_currentStream == null && (_loading || _error != null)))
          PosterArtwork(drama: drama, variant: PosterVariant.full)
        else
          IgnorePointer(
            child: Center(
              child: Video(
                controller: _controller!,
                controls: NoVideoControls,
                fit: BoxFit.contain,
              ),
            ),
          ),
        // Layer danmaku di atas gambar, di bawah layer kontrol; tidak dibuat saat dimatikan.
        // Hanya gambar di dalam area video: area hitam di atas/bawah layar potret dan bilah status tidak menampilkan danmaku.
        if (_danmakuOn && _danmakuCues.isNotEmpty)
          Positioned.fromRect(
            rect: danmakuVideoRect(
              area: MediaQuery.sizeOf(context),
              videoWidth: _videoWidth,
              videoHeight: _videoHeight,
            ),
            child: ValueListenableBuilder<DanmakuSettings>(
              valueListenable: danmakuSettingsNotifier,
              builder:
                  (
                    BuildContext context,
                    DanmakuSettings settings,
                    _,
                  ) {
                    return DanmakuLayer(
                      cues: _danmakuCues,
                      position: _danmakuClock,
                      playing: _danmakuPlaying,
                      travel: settings.travel,
                      fontSize: settings.fontSize,
                      area: settings.area,
                      // Tekan lama untuk kecepatan putar sementara juga perlu membuat danmaku mengikuti progres.
                      rate: _holdSpeedActive ? _activeHoldRate : _rate,
                    );
                  },
            ),
          ),
        // Subtitle Indonesia: baris terjemahan di dalam area video, tepat
        // di atas tepi bawah. Selalu dipasang (builder bisa kosong) supaya
        // toggling dari setelan tidak butuh setState pemutar.
        Positioned.fromRect(
          rect: danmakuVideoRect(
            area: MediaQuery.sizeOf(context),
            videoWidth: _videoWidth,
            videoHeight: _videoHeight,
          ),
          child: ValueListenableBuilder<bool>(
            valueListenable: indonesianSubtitleNotifier,
            builder: (BuildContext context, bool on, _) {
              if (!on) {
                return const SizedBox.shrink();
              }
              // Tirai bawah: subtitle China menempel permanen di piksel
              // video (tidak bisa dihapus), jadi bagian bawah gambar
              // digelapkan permanen selama subtitle Indonesia menyala
              // supaya teks China tidak terbaca.
              return Stack(
                children: <Widget>[
                  const Align(
                    alignment: Alignment.bottomCenter,
                    child: FractionallySizedBox(
                      widthFactor: 1.0,
                      heightFactor: 0.22,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: <Color>[
                              Colors.transparent,
                              Color(0x59000000),
                              Color(0xD9000000),
                            ],
                            stops: <double>[0.0, 0.5, 1.0],
                          ),
                        ),
                      ),
                    ),
                  ),
                  ValueListenableBuilder<String?>(
                    valueListenable: _subtitleText,
                    builder: (BuildContext context, String? text, _) {
                      if (text == null || text.isEmpty) {
                        return const SizedBox.shrink();
                      }
                      return Align(
                        alignment: Alignment.bottomCenter,
                        child: Padding(
                          padding: const EdgeInsets.only(
                            bottom: 14,
                            left: 16,
                            right: 16,
                          ),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 7,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.55),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            constraints: const BoxConstraints(maxWidth: 560),
                            child: Text(
                              text,
                              textAlign: TextAlign.center,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 17,
                                height: 1.35,
                                color: Colors.white,
                                fontWeight: FontWeight.w600,
                                shadows: <Shadow>[
                                  Shadow(blurRadius: 6, color: Colors.black),
                                ],
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ],
              );
            },
          ),
        ),
        _buildWatermark(),
      ],
    );
  }

  /// Dua watermark (permintaan pengguna, siap upload TikTok):
  /// 1. Banner "Episode N © RiswanTSM" bergaya di BAWAH-TENGAH area video
  ///    (pusat banner ±88,5% dari tepi atas) dengan teks ber-glow biru neon
  ///    agar menonjol;
  /// 2. Watermark TikTok (logo note + "TikTok" + "@RiswanTSM" putih) di
  ///    POJOK KANAN-BAWAH (pusat blok ±94,3% tinggi, rata kanan) — sengaja
  ///    di bawah kolom tombol TikTok (suka/komentar/bagikan) dan di atas
  ///    caption paling bawah supaya tidak tertutup UI TikTok.
  /// Mengikuti nomor episode yang sedang diputar; tampilan SAMA PERSIS
  /// dengan watermark yang dibakar ke video galeri. Di semua mode pemutar:
  /// potret, layar penuh, TV, maupun desktop; IgnorePointer supaya tidak
  /// pernah mengganggu gestur pemutar.
  Widget _buildWatermark() {
    return Positioned.fromRect(
      rect: danmakuVideoRect(
        area: MediaQuery.sizeOf(context),
        videoWidth: _videoWidth,
        videoHeight: _videoHeight,
      ),
      child: IgnorePointer(
        child: Stack(
          children: <Widget>[
            Align(
              // Bawah-tengah seperti gambar referensi: pusat banner ±88,5%
              // dari tepi atas area video (Alignment.y -1 = tepi atas,
              // 1 = tepi bawah; y = 2 × 0,885 - 1 = 0,77).
              alignment: const Alignment(0, 0.77),
              child: _watermarkBanner(
                // Ikut episode aktif: berganti otomatis saat pindah episode
                // (semua jalur ganti episode mengubah _episode via setState).
                WatermarkBurn.watermarkLine(_episode),
              ),
            ),
            Align(
              // Pojok kanan-bawah: pusat blok ±94,3% tinggi (y = 2 × 0,943
              // - 1 = 0,886), rata kanan dengan margin kecil — jauh dari
              // tombol TikTok di sisi kanan dan caption paling bawah.
              alignment: const Alignment(1, 0.886),
              child: Padding(
                padding: const EdgeInsets.only(right: 16),
                child: _tiktokWatermark(),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Banner watermark bergaya (senada dengan hasil bakar galeri):
  /// mahkota biru di atas, baris teks dua warna ber-outline gelap dengan
  /// sayap biru di kiri-kanan, dan garis glow biru di bawah — terbaca jelas
  /// di gambar terang maupun gelap.
  Widget _watermarkBanner(String text) {
    // Pecah jadi bagian awal ("Episode N © ") dan merek ("RiswanTSM") yang
    // diberi warna biru muda; pemisahan gagal aman — semua teks jadi putih.
    final String brand = WatermarkBurn.watermarkText;
    final int brandIndex = text.lastIndexOf(brand);
    final String head = brandIndex > 0 ? text.substring(0, brandIndex) : text;
    final String tail = brandIndex > 0 ? text.substring(brandIndex) : '';

    const TextStyle base = TextStyle(
      fontSize: 18,
      height: 1.15,
      fontWeight: FontWeight.w900,
      letterSpacing: 1.1,
    );
    // Lapisan outline gelap (agar teks tetap tegas di gambar terang).
    final TextStyle outline =
        base.copyWith(
          foreground:
              Paint()
                ..style = PaintingStyle.stroke
                ..strokeWidth = 3.2
                ..strokeCap = StrokeCap.round
                ..strokeJoin = StrokeJoin.round
                ..color = const Color(0xD9000A1E),
        );
    // Lapisan isi putih + GLOW BIRU NEON (halo biru terang di sekeliling
    // inti teks supaya menonjol di video apa pun saat diunggah ke TikTok).
    final TextStyle fillWhite =
        base.copyWith(
          color: Colors.white,
          shadows: const <Shadow>[
            Shadow(blurRadius: 14, color: Color(0xB328D7FF)),
            Shadow(blurRadius: 3, offset: Offset(0, 1), color: Colors.black45),
          ],
        );
    // Merek diberi warna biru NEON (senada bitmap burner WatermarkBurner.kt).
    final TextStyle fillBrand = fillWhite.copyWith(
      color: const Color(0xFF40E5FF),
    );

    // FittedBox scaleDown: bila area video lebih sempit dari banner (mini
    // player, mode desktop sempit, teks sistem sangat besar) banner menyusut
    // proporsional — tidak pernah overflow, tetap rapi seperti referensi.
    return FittedBox(
      fit: BoxFit.scaleDown,
      child: IntrinsicWidth(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: <Widget>[
            // Mahkota biru di atas teks (ikon gaya banner).
            SizedBox(
              width: 17,
              height: 13,
              child: CustomPaint(painter: _WatermarkCrownPainter()),
            ),
            const SizedBox(height: 2),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                // Sayap biru di kiri teks (menyempit ke arah luar).
                SizedBox(
                  width: 26,
                  height: 10,
                  child: CustomPaint(
                    painter: _WatermarkWingPainter(flip: false),
                  ),
                ),
                const SizedBox(width: 5),
                Stack(
                  children: <Widget>[
                    Text.rich(
                      TextSpan(
                        children: <InlineSpan>[
                          TextSpan(text: head, style: outline),
                          TextSpan(text: tail, style: outline),
                        ],
                      ),
                    ),
                    Text.rich(
                      TextSpan(
                        children: <InlineSpan>[
                          TextSpan(text: head, style: fillWhite),
                          TextSpan(text: tail, style: fillBrand),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(width: 5),
                // Sayap biru di kanan teks (cermin kiri).
                SizedBox(
                  width: 26,
                  height: 10,
                  child: CustomPaint(
                    painter: _WatermarkWingPainter(flip: true),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 3),
            // Garis glow biru bercahaya di bawah banner (lebar penuh banner).
            SizedBox(
              height: 5,
              width: double.infinity,
              child: CustomPaint(painter: _WatermarkGlowPainter()),
            ),
          ],
        ),
      ),
    );
  }

  /// Watermark TikTok ala watermark bawaan TikTok: logo note tiga lapis
  /// (cyan-merah-putih) + teks "TikTok" tebal putih, dan handle
  /// "@RiswanTSM" rata kanan di bawahnya — pasangan watermark banner
  /// episode (kanan-bawah, bebas tombol TikTok & caption).
  Widget _tiktokWatermark() {
    const List<Shadow> shadow = <Shadow>[
      Shadow(blurRadius: 4, offset: Offset(0, 1.2), color: Color(0xCC000000)),
    ];
    const TextStyle logoStyle = TextStyle(
      fontSize: 11.5,
      fontWeight: FontWeight.w900,
      letterSpacing: 0.2,
      color: Colors.white,
      height: 1.0,
      shadows: shadow,
    );
    const TextStyle handleStyle = TextStyle(
      fontSize: 9,
      fontWeight: FontWeight.w700,
      letterSpacing: 0.2,
      color: Colors.white,
      height: 1.1,
      shadows: shadow,
    );
    // FittedBox scaleDown: di jendela mungil (mini player Windows 208x156,
    // area video tinggal ±88 px) blok TikTok menyusut proporsional — tidak
    // pernah overflow, seperti banner episode.
    return FittedBox(
      fit: BoxFit.scaleDown,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: <Widget>[
          Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: <Widget>[
              const SizedBox(
                width: 13,
                height: 12,
                child: CustomPaint(painter: _TiktokNotePainter()),
              ),
              const SizedBox(width: 3),
              const Text('TikTok', style: logoStyle),
            ],
          ),
          const SizedBox(height: 1),
          const Text('@RiswanTSM', style: handleStyle),
        ],
      ),
    );
  }

  /// Praraih episode berikutnya: hanya menyimpan hasil parsing, tidak membuat pemutar kedua.
  ///
  /// Kedua `mediacodec_embed` di Android asli akan merebut output video (ada suara tapi gambar) , 
  /// Namun yang benar-benar langka adalah kuota parsing - cache bundle sudah cukup untuk mencegah parsing kedua saat beralih episode.
  ///
  /// Pre-fetch untuk semua platform: Di sini tidak membuat pemutar tidak menyentuh output video, tidak ada pemutar ganda.
  /// Konflik Surface; Windows sebelumnya diblokir oleh `_isMobilePlatform`, menyebabkan setiap kali otomatis
  /// Maraton tetap harus ambil alamat saat itu juga (satu round-trip jaringan + kemungkinan retry 1s/3s/6s), ganti episode terasa jelas tersendat.
  Future<void> _prefetchNext() async {
    if (!_prefetchEnabled) {
      return;
    }
    final int next = nextPreloadEpisode(_episode, _episodeCount);
    if (next == 0) {
      _clearPrefetch();
      return;
    }
    if (_prefetchedEpisode == next) {
      return;
    }
    if (_prefetching) {
      // Saat pergantian episode cepat, antrikan permintaan, setelah pramuat selesai jalankan ulang dengan episode baru.
      _prefetchQueued = true;
      return;
    }
    _prefetching = true;
    // Saat prefetch mungkin ada pergantian musim: hasil yang dalam perjalanan dari musim lama tidak boleh dibiarkan untuk musim baru (nomor episode sama tapi bukan episode yang sama).
    final String seriesId = _seriesId;
    try {
      final EpisodeInfo? info = _episodeByNumber(next);
      if (info == null) {
        return;
      }
      final PlaybackBundle bundle = await ref
          .read(playbackRepositoryProvider)
          .resolve(info.id);
      if (!mounted) {
        return;
      }
      if (_episode != next - 1 || seriesId != _seriesId || !_prefetchEnabled) {
        return;
      }
      _prefetchedBundle = bundle;
      _prefetchedEpisode = next;
    } catch (error) {
      // Gagal parse tidak mengganggu main content: _boot akan parse ulang saat ganti episode.
      debugPrint('[player] praresolusi gagal episode $next: $error');
    } finally {
      _prefetching = false;
      if (_prefetchQueued) {
        _prefetchQueued = false;
        unawaited(_prefetchNext());
      }
    }
  }

  void _clearPrefetch() {
    _prefetchedBundle = null;
    _prefetchedEpisode = null;
    _cancelNextHead();
  }

  void _cancelNextHead() {
    final head = _nextHead;
    _nextHead = null;
    unawaited(head?.close());
  }

  void _maybePrefetchAndroidHead(Player player, Duration position) {
    if (defaultTargetPlatform != TargetPlatform.android ||
        _controller == null ||
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed ||
        _headPrefetchAttempted ||
        !_autoAdvanceExpected ||
        _loading ||
        _switchingQuality ||
        _cast != null ||
        !player.state.playing ||
        player.state.buffering ||
        _prefetchedEpisode != _episode + 1) {
      return;
    }
    final remaining = player.state.duration - position;
    if (!shouldPrefetchAndroidHead(
      remaining: remaining,
      bufferedAhead: player.state.buffer - position,
    )) {
      return;
    }
    // Preloading jalur kedua tidak mengunduh ulang byte yang sama untuk warm-up header jika sudah memiliki frame pertama; jika gagal
    // Akan mencatat nomor episode yang gagal, nanti posisi callback masih bisa diisi kembali di sini sebagai fallback (issue #149).
    if (_preloadPlayer != null || _preloading) return;
    final bundle = _prefetchedBundle;
    if (bundle == null) return;
    final stream = _pickStream(bundle, null);
    final uri = Uri.tryParse(stream.url);
    if (!canWarmEpisodeHead(stream: stream, uri: uri) ||
        (bundle.expiresAt > 0 &&
            bundle.expiresAt * 1000 <
                widget.environment.now().add(remaining + const Duration(seconds: 5))
                    .millisecondsSinceEpoch)) {
      return;
    }
    _headPrefetchAttempted = true;
    //canWarmEpisodeHead sudah memastikan uri tidak kosong, di sini gunakan ! untuk menutup tipe.
    final head = EpisodeHeadCache(uri!);
    _nextHead = head;
    _probe?.note('player_head_start', <String, Object>{
      'episode': _episode + 1,
      'remaining_ms': remaining.inMilliseconds,
    });
    unawaited(
      head.prepare().then((_) {
        if (mounted && identical(_nextHead, head)) {
          _probe?.note('player_head_prepared', <String, Object>{
            'episode': _episode + 1,
            'ready': head.playableUri != null,
          });
        }
      }),
    );
  }

  /// Mendekati akhir episode: pramuat episode berikutnya: buat pemutar kedua saja, diam-diam dijeda di bingkai pertama.
  void _maybePreloadNext(Duration position) {
    if (!_seamlessPreloadEnabled) {
      return;
    }
    // Saat jendela macOS tidak di foreground, tidak ada callback frame VSync, VideoController dari media_kit_video
    // Konstruksi ini akan menunggu addPostFrameCallback; sedangkan NativePlayer.lock dari media_kit
    // Kunci statis global, pembuat pemutar preload di latar belakang akan mengunci kunci global dan merusak otomatis pemutar utama.
    if (defaultTargetPlatform == TargetPlatform.macOS &&
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      return;
    }
    // Hal yang sama di Android: saat ke background, membuat VideoController kedua akan menunggu callback frame dan terjebak lock global,
    // Siapkan dulu episode berikutnya di latar depan; saat kembali ke latar depan, callback posisi akan otomatis terisi (issue #149).
    if (defaultTargetPlatform == TargetPlatform.android &&
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      return;
    }
    final Player? player = _player;
    if (player == null) {
      return;
    }
    final Duration total = player.state.duration;
    if (total <= Duration.zero) {
      return;
    }
    final Duration remaining = total - position;
    // Sudah ada preloading: hanya dilepas saat pengguna secara jelas menarik ke belakang (keluar dari window akhir episode),
    // Pada akhir video saat remaining menjadi 0, jangan salah lepaskan.
    if (_preloadPlayer != null) {
      if (remaining > _preloadLead + const Duration(seconds: 2)) {
        _disposePreload();
      }
      return;
    }
    if (!shouldStartPreload(
      enabled: _seamlessPreloadEnabled,
      alreadyPreloaded: false,
      preloading: _preloading,
      miniPlayer: _miniPlayer,
      switchingQuality: _switchingQuality,
      loading: _loading,
      failedThisEpisode: _preloadFailedEpisode == _episode + 1,
      autoAdvanceExpected: _autoAdvanceExpected,
      remaining: remaining,
      lead: _preloadLead,
      minimum: _preloadMinRemaining,
    )) {
      return;
    }
    unawaited(_preloadNext());
  }

  Future<void> _preloadNext() async {
    final int next = _episode + 1;
    if (_episodeCount > 0 && next > _episodeCount) {
      return;
    }
    final EpisodeInfo? info = _episodeByNumber(next);
    if (info == null) {
      // Jika tidak ada info episode, tetap catat kegagalan, hindari retry di setiap update progress.
      _preloadFailedEpisode = next;
      return;
    }
    _preloading = true;
    final int generation = _preloadGeneration;
    bool superseded() => !mounted || generation != _preloadGeneration ||
        !_seamlessPreloadEnabled || _episode != next - 1;
    Player? player;
    PlayerProbe? probe;
    widget.environment.diagnosticSink?.record(
      'player_preload_start',
      <String, Object>{'episode': next},
    );
    try {
      final PlaybackBundle bundle =
          _prefetchedEpisode == next && _prefetchedBundle != null
          ? _prefetchedBundle!
          : await ref.read(playbackRepositoryProvider).resolve(info.id);
      if (superseded()) {
        return;
      }
      if (defaultTargetPlatform == TargetPlatform.macOS &&
          WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
        return;
      }
      final StreamInfo chosen = _pickStream(bundle, _currentStream);
      if (chosen.url.isEmpty ||
          ((_isWindowsPlatform ||
                  defaultTargetPlatform == TargetPlatform.android) &&
              bundle.allUndecodable)) {
        _preloadFailedEpisode = next;
        widget.environment.diagnosticSink?.record(
          'player_preload_fail',
          <String, Object>{
            'episode': next,
            'failure': PlayerOpenFailure.noStream,
          },
        );
        return;
      }
      final PlayerBundle created = widget.environment.createPlayer(
        videoOutputConfiguration(VideoOutputMode.texture),
        role: PlayerRole.preload,
        outputMode: VideoOutputMode.texture,
      );
      player = created.player;
      probe = created.probe;
      final VideoController? controller = created.controller;
      if (controller == null) {
        _preloadFailedEpisode = next;
        probe?.note('player_preload_fail', <String, Object>{
          'failure': PlayerOpenFailure.noOutput,
        });
        return;
      }
      await player.setVolume(0);
      await player.setRate(_rate);
      if (bundle.hasKey) {
        await (player.platform as dynamic).setProperty(
          'demuxer-lavf-o',
          'decryption_key=${bundle.contentKeyHex}',
        );
      }
      await (player.platform as dynamic).setProperty(
        'user-agent',
        kCdnUserAgent,
      );
      if (_isWindowsPlatform) {
        await _configureWindowsAudio(player);
        await player.open(Media(chosen.url), play: false);
        // Saat inisialisasi, Windows juga akan mengalokasikan tekstur 1×1. Tunggu ukuran asli dan data awal video,
        // Hindari menganggap pemutar yang masih menunggu CDN sebagai cache hit.
        final deadline = Stopwatch()..start();
        while (!_windowsPreloadReady(controller.rect.value, player.state)) {
          if (superseded()) return;
          if (deadline.elapsed >= _preloadLead) {
            probe?.note('player_preload_timeout', <String, Object>{
              'elapsed_s': deadline.elapsed.inSeconds,
            });
            throw TimeoutException('Bufor awal episode habis waktu');
          }
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
      } else if (defaultTargetPlatform == TargetPlatform.android) {
        // Android: hentikan streaming dulu (play:false), tunggu sampai ukuran dan durasi frame pertama ditemukan baru dianggap siap.
        // Jika timeout, lempar exception dan catat nomer episode gagal, fallback ke jalur asli dengan warm intro/cold stream.
        // jangan naikkan player yang belum menampilkan frame pertama untuk menyiasati tanpa jeda (issue #149).
        await player.open(Media(chosen.url), play: false);
        final deadline = Stopwatch()..start();
        const readyTimeout = Duration(seconds: 5);
        while (!preloadFirstFrameReady(
          width: player.state.width ?? 0,
          height: player.state.height ?? 0,
          duration: player.state.duration,
        )) {
          if (superseded()) return;
          if (deadline.elapsed >= readyTimeout) {
            probe?.note('player_preload_timeout', <String, Object>{
              'elapsed_s': deadline.elapsed.inSeconds,
            });
            throw TimeoutException('Frame pertama awal episode habis waktu');
          }
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
      } else {
        await player.open(Media(chosen.url));
        await player.setVolume(0);
        await player.pause();
        await Future<void>.delayed(const Duration(milliseconds: 500));
      }
      if (superseded()) {
        return;
      }
      _preloadPlayer = player;
      _preloadController = controller;
      _preloadEpisode = next;
      _preloadBundle = bundle;
      _preloadStream = chosen;
      _preloadProbe = probe;
      probe = null;
      player = null; // Serahkan kepemilikan ke field pra-muat
      _preloadProbe?.note('player_preload_ready', <String, Object>{
        'episode': next,
      });
      if (mounted) {
        setState(() {});
      }
    } catch (error) {
      // Gagal preload tidak mengganggu main content: akhir video tetap jalur open ulang.
      if (!superseded()) _preloadFailedEpisode = next;
      probe?.note('player_preload_fail', <String, Object>{
        'failure': PlayerOpenFailure.exception,
      });
      debugPrint('[player] pramuat episode berikutnya gagal: $error');
    } finally {
      if (player != null) {
        try {
          await player.dispose();
        } catch (_) {}
      }
      probe?.release();
      _preloading = false;
    }
  }

  bool get _preloadReady =>
      _preloadPlayer != null &&
      _preloadController != null &&
      shouldPromotePreload(
        hasPreload: true,
        preloadEpisode: _preloadEpisode,
        currentEpisode: _episode,
      );

  void _disposePreload() {
    _preloadGeneration++;
    final Player? player = _preloadPlayer;
    _preloadPlayer = null;
    _preloadController = null;
    _preloadEpisode = null;
    _preloadBundle = null;
    _preloadStream = null;
    _preloadProbe?.release();
    _preloadProbe = null;
    if (player != null) {
      unawaited(_stopAndDisposePreload(player));
    }
  }

  /// Lakukan await stop sebelum dispose: kedua perintah bersifat asinkron, pengiriman berurutan langsung akan menyebabkan kompetisi sumber daya.
  Future<void> _stopAndDisposePreload(Player player) async {
    try {
      await player.stop();
    } catch (_) {}
    try {
      await player.dispose();
    } catch (_) {}
  }

  /// Promosi pre-loader pemutaran menjadi episode saat ini: tekstur sudah di-frame pertama, jadi tidak ada frame hitam.
  void _promotePreload() {
    final Player? nextPlayer = _preloadPlayer;
    final VideoController? nextController = _preloadController;
    final int? nextEpisode = _preloadEpisode;
    final PlaybackBundle? bundle = _preloadBundle;
    final StreamInfo? stream = _preloadStream;
    if (nextPlayer == null || nextController == null || nextEpisode == null) {
      return;
    }
    final EpisodeInfo? info = _episodeByNumber(nextEpisode);
    _autoAdvanceTimeout?.cancel();
    _autoAdvanceTimeout = null;
    _persistProgress(force: true);
    final Player? oldPlayer = _player;
    _cachedOpenErrorSub?.cancel();
    _cachedOpenErrorSub = null;
    final PlayerProbe? promoted = _preloadProbe;
    _preloadProbe = null;
    _preloadPlayer = null;
    _preloadController = null;
    _preloadEpisode = null;
    _preloadBundle = null;
    _preloadStream = null;
    // Episode yang sudah di-promosi tidak lagi menggunakan buffering awal untuk memulai stream, layanan loop yang tertunda dimatikan saat di-promosi (issue #149).
    _cancelNextHead();
    // Probe pemutar utama lama ikut berakhir, jalur ini dari sekarang pemutar utama baru.
    _releaseProbe();
    _probe = promoted;
    promoted?.setRole(PlayerRole.main);
    promoted?.note('player_preload_promote', <String, Object>{
      'episode': nextEpisode,
    });
    _lastFrame?.dispose();
    _lastFrame = null;
    _freezeFrame?.dispose();
    _freezeFrame = null;
    setState(() {
      _player = nextPlayer;
      _controller = nextController;
      _episode = nextEpisode;
      _bundle = bundle;
      _currentStream = stream;
      _resolvedEpisodeId = info?.id ?? '';
      _preferredDefinition = stream?.definition ?? _preferredDefinition;
      _loading = false;
      _error = null;
      _errorPosition = null;
      _openedSeriesId = _seriesId;
      _openedEpisode = nextEpisode;
      _autoAdvanceTransition = false;
    });
    _hideControlsNow();
    _listenCompleted(nextPlayer);
    _observeProgress(nextPlayer);
    unawaited(_persistProgress(force: true));
    _listenPlayerLog(nextPlayer);
    nextPlayer.setVolume(_muted ? 0 : _volume * 100);
    nextPlayer.setRate(_rate);
    // Windows menghentikan streaming pada frame pertama, saat transfer seek akan memutus pipeline decoding yang sudah siap.
    if (!_isWindowsPlatform) unawaited(nextPlayer.seek(Duration.zero));
    nextPlayer.play();
    // Fallback Android: setelah peningkatan, ambil satu frame untuk verifikasi, jika semua hitam kembalikan embed dan mulai ulang (#149).
    // Saat validasi di perangkat nyata tanpa frame hitam, ini hanya akan memotong screenshot satu kali lagi; texture path tidak bisa di beberapa perangkat/driver
    // Layar berakhir dengan ini, bukan membiarkan pengguna menonton episode layar hitam.
    if (defaultTargetPlatform == TargetPlatform.android) {
      unawaited(_checkPromotedFrame(nextPlayer, nextEpisode, _bootToken));
    }
    if (info != null) {
      unawaited(_loadDanmaku(info.id));
    }
    // Saat pembukaan (warm-up) untuk episode ini, layanan loop yang terpasang di _activeHead dimatikan bersama pemutar episode sebelumnya;
    // Tangkap lokal dulu lalu kosongkan field, hindari callback delay mematikan cache awal episode baru.
    final EpisodeHeadCache? staleHead = _activeHead;
    _activeHead = null;
    // Sejalan dengan _boot: setelah memasuki episode baru, fallback cache akhir episode harus dapat dimulai ulang (#149).
    _headPrefetchAttempted = false;
    // Pemutar lama sudah berhenti di akhir episode; tunggu 1 frame lagi sebelum lepas, hindari persaingan perangkat audio saat ganti tekstur.
    if (oldPlayer != null) {
      Future<void>.delayed(const Duration(milliseconds: 300), () async {
        try {
          await oldPlayer.stop();
        } catch (_) {}
        try {
          await oldPlayer.dispose();
        } catch (_) {}
        unawaited(staleHead?.close());
      });
    } else {
      unawaited(staleHead?.close());
    }
    unawaited(_prefetchNext());
  }

  /// Tingkatkan fallback bingkai hitam (issue #149): pemutar tekstur kedua di simulator dan beberapa driver tertentu
  /// Bisa terjadi "progres berjalan normal tapi gambar hitam total". Penentuan harus memenuhi semuanya: sedang memutar, tidak buffering,
  /// Progres telah melewati 1 detik (ciri khas frame hitam murni), dan dalam interval 700ms dua sampling menunjukkan hitam—sampling tunggal
  /// akan menganggap animasi fade-in pembuka/pencairan malam sebagai frame hitam, dan secara tidak sengaja menutup transisi episode tanpa jeda. Tangkapan layar itu sendiri
  /// Saat gagal, hentikan penilaian, jangan sekali-kali salah menganggap gambar normal bermasalah karena satu kali gagal. Pengaman membawa token startup dan
  /// Status muatan/casting: setelah perjalanan prev→next, pemain yang sama akan dibuka ulang aliran oleh _boot,
  /// Hanya memeriksa instance dan nomor episode akan menerapkan penilaian lama ke stream baru.
  Future<void> _checkPromotedFrame(Player player, int episode, int token) async {
    bool stillCurrent() =>
        mounted &&
        identical(_player, player) &&
        _episode == episode &&
        _cast == null &&
        !_loading &&
        token == _bootToken;
    bool playingWithProgress() =>
        player.state.playing &&
        !player.state.buffering &&
        player.state.position > const Duration(seconds: 1);

    Future<bool> sampleBlack() async {
      try {
        return await _frameLooksBlack(player);
      } catch (_) {
        return false; // Gagal screenshot/dekode tidak dianggap, hindari fallback salah.
      }
    }

    await Future<void>.delayed(const Duration(milliseconds: 1200));
    if (!stillCurrent() || !playingWithProgress()) return;
    if (!await sampleBlack() || !stillCurrent()) return;
    await Future<void>.delayed(const Duration(milliseconds: 700));
    if (!stillCurrent() || !playingWithProgress()) return;
    if (!await sampleBlack() || !stillCurrent()) return;
    debugPrint('[player] frame tekstur gelap total setelah upgrade, kembali ke jalur embed');
    _texturePreloadDisabled = true;
    _disposePreload();
    _probe?.note('player_texture_black_fallback', <String, Object>{
      'episode': episode,
    });
    unawaited(_rebuildEmbedAfterTextureBlack(player));
  }

  /// Ambil satu frame dan periksa apakah hampir seluruhnya hitam; jika tidak dapat mengambil frame, kembalikan false (tidak dianggap).
  Future<bool> _frameLooksBlack(Player player) async {
    final Uint8List? bytes = await player.screenshot(format: 'image/jpeg');
    if (bytes == null || bytes.isEmpty) return false;
    final ui.Codec codec = await ui.instantiateImageCodec(bytes);
    try {
      final ui.FrameInfo frame = await codec.getNextFrame();
      try {
        final ui.Image image = frame.image;
        final ByteData? data = await image.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        );
        if (data == null) return false;
        return frameMostlyBlack(
          rgba: data.buffer.asUint8List(),
          width: image.width,
          height: image.height,
        );
      } finally {
        frame.image.dispose();
      }
    } finally {
      codec.dispose();
    }
  }

  /// Jalur tekstur dianggap bermasalah: hancurkan, kembali ke pemutar embed utama, mulai ulang episode dari posisi saat ini.
  /// Jalan rekonstruksi yang saling cermin dengan "fallback ke soft decode jika hard decode gagal", perbedaannya adalah mode akhir.
  Future<void> _rebuildEmbedAfterTextureBlack(Player blackPlayer) async {
    if (_textureBlackRebuilding) return;
    final StreamInfo? stream = _currentStream;
    if (stream == null) return;
    _textureBlackRebuilding = true;
    final Duration resume = blackPlayer.state.position;
    final bool wasPlaying = blackPlayer.state.playing;
    try {
      await _completedSub?.cancel();
      _completedSub = null;
      _releaseProbe();
      try {
        await blackPlayer.dispose();
      } catch (_) {
        // Gagal menghancurkan pemutar lama tidak menghambat pembangunan ulang (sesuai dengan [_rebuildWithSoftwareDecode]).
      }
      // Selama menunggu jika sudah diganti pemutar oleh path lain, jangan tumpangi lagi.
      if (!mounted || !identical(_player, blackPlayer)) return;
      _player = null;
      _controller = null;
      _outputMode = VideoOutputMode.embed;
      if (mounted) {
        setState(() {});
      }
      _buildPlayer();
      await _boot(stream: stream, resumeFrom: resume, playWhenReady: wasPlaying);
    } catch (_) {
      // Sama dengan fallback state error saat rebuild software: saat rebuild gagal laporkan error jelas, tidak biarkan layar hitam tanpa notifikasi.
      final PlayerProbe? probe = _probe;
      if (probe != null) {
        probe.note('player_open_failure', <String, Object>{
          'failure': PlayerOpenFailure.exception,
        });
      } else {
        widget.environment.diagnosticSink?.record(
          'player_open_failure',
          <String, Object>{'failure': PlayerOpenFailure.exception},
        );
      }
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'Pemutar gagal diinisialisasi';
          _errorPosition = _player?.state.position;
        });
      }
    } finally {
      _textureBlackRebuilding = false;
    }
  }

  /// Seek langkah demi langkah (gunakan shortcut desktop ←/→): tambahkan di posisi saat ini
  /// [delta] (positif = maju cepat, negatif = mundur cepat), dibatasi dalam [0, duration];
  /// diabaikan jika durasi tidak diketahui.
  void _seekBy(Duration delta) {
    if (_cast != null) {
      return;
    }
    final Player? player = _player;
    if (player == null) {
      return;
    }
    final Duration total = player.state.duration;
    if (total == Duration.zero) {
      return;
    }
    Duration target = player.state.position + delta;
    if (target < Duration.zero) {
      target = Duration.zero;
    }
    if (target > total) {
      target = total;
    }
    player.seek(target);
    if (mounted) {
      setState(() {}); // Segarkan waktu indikator tengah.
    }
  }

  /// Geser kiri-kanan atur progress: pergeseran lebar layar penuh = proporsi durasi episode penuh, lepas untuk submit.
  void _startScrub() {
    final Player? player = _player;
    if (player == null || player.state.duration == Duration.zero) {
      return;
    }
    _scrubbing = true;
    _cancelControlsHide();
    _scrubTarget = player.state.position;
    setState(() {});
  }

  void _updateScrub(double dx, double width) {
    final Player? player = _player;
    if (player == null || width <= 0) {
      return;
    }
    final Duration total = player.state.duration;
    if (total == Duration.zero) {
      return;
    }
    Duration next = _scrubTarget + total * (dx / width);
    if (next < Duration.zero) {
      next = Duration.zero;
    }
    if (next > total) {
      next = total;
    }
    _scrubTarget = next;
    setState(() {});
  }

  void _endScrub() {
    if (!_scrubbing) {
      return;
    }
    _scrubbing = false;
    final Player? player = _player;
    if (player != null && player.state.duration > Duration.zero) {
      player.seek(_scrubTarget);
      _persistProgress(force: true);
    }
    // Setelah drag selesai, hitung ulang waktu, agar kontrol kembali ke ritme auto-hide.
    _scheduleControlsHide();
    setState(() {});
  }

  Widget _buildMiniPlayerControls() {
    final Player? player = _player;
    const TextStyle timeStyle = TextStyle(
      color: Colors.white,
      fontSize: 11,
      fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
    );
    return Stack(
      children: <Widget>[
        const Positioned.fill(
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: <Color>[
                    Colors.black38,
                    Colors.transparent,
                    Colors.transparent,
                    Colors.black87,
                  ],
                  stops: <double>[0, 0.25, 0.75, 1],
                ),
              ),
            ),
          ),
        ),
        Positioned(
          top: 2,
          right: 4,
          child: _GlassSquareButton(
            icon: Icons.open_in_full_rounded,
            tooltip: 'Kembali ke jendela pemutar',
            onPressed: _toggleMiniPlayer,
          ),
        ),
        if (player != null && !_loading && _error == null) ...<Widget>[
          Center(
            child: DecoratedBox(
              decoration: const ShapeDecoration(
                color: Colors.black54,
                shape: StadiumBorder(),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  _GlassSquareButton(
                    icon: Icons.replay_10_rounded,
                    tooltip: 'Mundur 10 detik',
                    onPressed: () => _seekBy(const Duration(seconds: -10)),
                  ),
                  ValueListenableBuilder<bool>(
                    valueListenable: _danmakuPlaying,
                    builder: (context, playing, _) => IconButton(
                      tooltip: playing ? 'Jeda' : 'Putar',
                      focusNode: _playButtonFocus,
                      icon: Icon(
                        playing
                            ? Icons.pause_rounded
                            : Icons.play_arrow_rounded,
                      ),
                      iconSize: 30,
                      color: Colors.white,
                      onPressed: _togglePlay,
                    ),
                  ),
                  _GlassSquareButton(
                    icon: Icons.forward_10_rounded,
                    tooltip: 'Maju 10 detik',
                    onPressed: () => _seekBy(const Duration(seconds: 10)),
                  ),
                ],
              ),
            ),
          ),
          Positioned(
            left: 10,
            right: 10,
            bottom: 2,
            child: StreamBuilder<Duration>(
              stream: player.stream.duration,
              initialData: player.state.duration,
              builder: (context, snapshot) {
                final Duration total = snapshot.data ?? Duration.zero;
                return ValueListenableBuilder<Duration>(
                  valueListenable: _danmakuClock,
                  builder: (context, position, _) {
                    final double fraction =
                        _miniSeekPreview ??
                        (total.inMilliseconds > 0
                            ? (position.inMilliseconds / total.inMilliseconds)
                                  .clamp(0.0, 1.0)
                            : 0.0);
                    return Row(
                      children: <Widget>[
                        Text(
                          _formatDuration(total * fraction),
                          style: timeStyle,
                        ),
                        Expanded(
                          child: _EscapableSlider(
                            builder: (FocusNode node) => Slider(
                            focusNode: node,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 14,
                            ),
                            activeColor: AppTokens.immersiveAccent,
                            inactiveColor: Colors.white38,
                            thumbColor: Colors.white,
                            value: fraction,
                            semanticFormatterCallback: (value) =>
                                _formatDuration(total * value),
                            onChangeStart: (value) {
                              _cancelControlsHide();
                              setState(() => _miniSeekPreview = value);
                            },
                            onChanged: total > Duration.zero
                                ? (value) =>
                                      setState(() => _miniSeekPreview = value)
                                : null,
                            onChangeEnd: (value) {
                              _seekToFraction(value);
                              setState(() => _miniSeekPreview = null);
                              _scheduleControlsHide();
                            },
                            ),
                          ),
                        ),
                        Text(_formatDuration(total), style: timeStyle),
                      ],
                    );
                  },
                );
              },
            ),
          ),
        ],
      ],
    );
  }

  /// Bilah aksi koleksi / berbagi (digunakan bersama untuk mode potret dan layar penuh lanskap).
  /// Koleksi dan halaman detail / halaman ikuti berbagi store yang sama, statusnya terhubung secara alami.
  /// Di ponsel, pindahkan kecepatan putar / pemilihan episode ke sisi kanan dan sembunyikan berbagi;
  /// Di mobile, kolom kanan disempurnakan menjadi capsule toolbar efek buram (setelah disembunyikan otomatis, akan fade out bersama kontrol layer).
  Widget _buildActionRail({required bool compact}) {
    final Widget rail = _ActionRail(
      onFavorite: _toggleFavorite,
      onShare: () {
        // setelah panel share ditutup, mulai ulang timer, pastikan control layer tidak disembunyikan saat timeout oleh panel.
        DramaShare.share(context, _activeDrama.title).then((_) {
          if (mounted) {
            _scheduleControlsHide();
          }
        });
      },
      favorited: ref.watch(isFavoriteProvider(_seriesId)),
      compact: compact,
      // Saat terus tampil, bilah lama di layar, ikon sedikit dikecilkan untuk mengurangi penutupan (masalah #161 selanjutnya).
      iconSize: _portraitAlwaysVisible ? 23 : 27,
      speedLabel: _speedLabel,
      onSpeed: _showSpeedSheet,
      danmakuOn: _danmakuOn,
      onToggleDanmaku: _toggleDanmaku,
      onDanmakuSettings: () => showDanmakuSettings(context),
      onMore: _showPlayerActions,
    );
    // Kontainer mode potret: latar belakang semi-transparan + tepi tipis, membuat grup tombol tampak sebagai satu
    // Toolbar melayang bukan tombol teks besar yang tersebar; landscape (compact=false) tetap seperti aslinya.
    if (!compact) {
      return rail;
    }
    return DecoratedBox(
      decoration: BoxDecoration(
        color: const Color(0x8C141418),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: const Color(0x1FFFFFFF)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
        child: rail,
      ),
    );
  }

  /// Toggle koleksi: sertakan episode saat ini dan kemajuan pemutaran, daftar koleksi dapat menampilkan 'sampai episode N'.
  Future<void> _toggleFavorite() async {
    final Player? player = _player;
    await ref
        .read(favoritesProvider.notifier)
        .toggleFavorite(
          snapshotFromDrama(
            _activeDrama,
            episodeNumber: _episode,
            episodeTitle: _titleForEpisode(_episode),
            progressSeconds: player?.state.position.inSeconds ?? 0,
            durationSeconds: player?.state.duration.inSeconds ?? 0,
          ),
        );
  }

  /// Teks dan ikon indikator tengah: geser kiri-kanan = lepas untuk lompat, tekan lama = sementara 2x.
  ({IconData icon, String label, String time}) _seekIndicatorData() {
    final Duration total = _player?.state.duration ?? Duration.zero;
    final Duration shown = _scrubbing
        ? _scrubTarget
        : (_player?.state.position ?? Duration.zero);
    final String time = '${_formatDuration(shown)} / ${_formatDuration(total)}';
    if (_scrubbing) {
      return (
        icon: shown >= (_player?.state.position ?? Duration.zero)
            ? Icons.fast_forward_rounded
            : Icons.fast_rewind_rounded,
        label: 'Lepas untuk lompat',
        time: time,
      );
    }
    return (
      icon: Icons.fast_forward_rounded,
      label: 'Berputar ${_compactRate(_activeHoldRate)}x',
      time: time,
    );
  }

  /// Ambil judul untuk satu episode: utamakan data episode asli, fallback ke placeholder judul yang ada di dalam drama.
  String _titleForEpisode(int number) {
    for (final EpisodeInfo item in _episodes) {
      if (item.number == number) {
        return item.title;
      }
    }
    return _activeDrama.episodeTitle(number);
  }

  @override
  Widget build(BuildContext context) {
    _syncControlsFocus();
    final Drama drama = _activeDrama;
    final int nextEpisode = _episodeCount > 0 && _episode >= _episodeCount
        ? 1
        : _episode + 1;
    // Layout lanskap mengikuti orientasi layar sebenarnya: tombol layar penuh (permintaan SystemChrome) dan rotasi fisik
    // (Otomatis rotasi sistem) Jika salah satunya berlaku, gunakan tata letak lanskap, untuk menghindari beberapa permintaan arah perangkat yang
    // Ketika sistem mengabaikan, tanda potret memindahkan bilah operasi ke bagian atas layar.
    final bool isWide =
        _isFullscreen ||
        MediaQuery.orientationOf(context) == Orientation.landscape;
    // Mode potret mobile: bagian bawah hanya menyisakan progress + layar penuh, tombol transfer diberikan pada ketukan/geser.
    final bool compactControls = !isWide && _isMobilePlatform;
    final double screenHeight = MediaQuery.sizeOf(context).height;
    // Kunci mode: semua gesture dinonaktifkan kecuali sudut kunci (pengenali tidak terdaftar, paling bersih).
    final bool locked = _controlsLocked;
    final bool windowsLocked = _isWindowsPlatform && locked;
    // Perangkat seluler (mode potret / lanskap) geser vertikal untuk beralih episode; status terkunci dan jendela mini tidak didaftarkan.
    final bool swipeToSwitch = _isMobilePlatform && !locked && !_miniPlayer;
    final bool canEnterMiniPlayer =
        _miniPlayerSupported &&
        !_loading &&
        _error == null &&
        _videoWidth > 0 &&
        _videoHeight > 0;
    final Widget? miniPlayerButton = canEnterMiniPlayer
        ? _GlassSquareButton(
            icon: Icons.picture_in_picture_alt_rounded,
            tooltip: 'Buka jendela kecil',
            onPressed: _toggleMiniPlayer,
          )
        : null;
    // Masukan boss key (issue #159): satu di bilah kontrol desktop, dengan switch yang sama untuk shortcut global.
    final Widget? bossKeyButton =
        _bossKeySupported && bossKeyEnabledNotifier.value && !_miniPlayer
        ? _GlassSquareButton(
            icon: Icons.visibility_off_rounded,
            tooltip: 'Tombol Boss (${bossKeyComboNotifier.value.label})',
            onPressed: () => unawaited(_toggleBossKey()),
          )
        : null;
    // Desktop "rotasi layar": statusnya sendiri ada di global notifier (rotasi dibungkus di root App),
    // Hanya sebagai titik masuk di sini, letakkan ValueListenableBuilder agar teks petunjuk mengikuti perubahan status.
    final Widget? rotateButton = _screenRotationSupported && !_miniPlayer
        ? ValueListenableBuilder<int>(
            valueListenable: screenRotationTurns,
            builder: (BuildContext context, int turns, _) => _GlassSquareButton(
              icon: Icons.screen_rotation_alt_rounded,
              tooltip: screenRotationTooltip(turns),
              onPressed: _cycleScreenRotation,
            ),
          )
        : null;
    // Sumber lanskap + pemutaran potret: bagian bawah gambar akan memiliki hitam, tempatkan tombol 'layar penuh' di sebelah kanan hitam
    // Shortcut (TikTok-style). Hanya berlaku untuk sumber landscape horizontal; tidak ada jika gambar sudah memenuhi layar secara vertikal
    // Hitam boleh ditampilkan, jadi tidak ada masukannya. Hitam terlalu terang (<40) tidak ditampilkan, untuk menghindari menekan bilah kemajuan.
    final Rect fullscreenHintVideoRect = danmakuVideoRect(
      area: MediaQuery.sizeOf(context),
      videoWidth: _videoWidth,
      videoHeight: _videoHeight,
    );
    final bool showFullscreenHint =
        compactControls &&
        !locked &&
        _error == null &&
        _videoHeight > 0 &&
        _videoWidth > _videoHeight &&
        screenHeight - fullscreenHintVideoRect.bottom >= 40;
    final Widget? miniPlayerControls = _miniPlayer ? _buildMiniPlayerControls() : null;
    // Saat transisi pemutaran beruntun, kontrol harus disembunyikan sepenuhnya (termasuk fallback muatan/error jendela kecil).
    // Mode potret: selalu tampilkan, meskipun [_controlsVisible] di lipat oleh path seperti pergantian episode,
    // Tapi saat terkunci masih disusupkan (hanya target klik yang tersisa adalah ikon buka kunci).
    final bool showControls =
        !windowsLocked &&
        !_autoAdvanceTransition &&
        (_controlsVisible ||
            (_portraitAlwaysVisible && !_controlsLocked) ||
            (_miniPlayer && (_loading || _error != null)));
    final bool hideCursor = _desktopFullscreen &&
        _playerRouteCurrent &&
        _playing &&
        !_loading &&
        _error == null &&
        !showControls &&
        !(windowsLocked && _unlockVisible);

    return PopScope(
      // Saat terkunci, intercept tombol kembali (mencegah geser keluar secara tidak sengaja), setelah membuka kunci layar potrait, keluar dari mode kunci dengan menekar sudut kiri atas.
      canPop: !_backNeedsPortraitExit && !_controlsLocked,
      onPopInvokedWithResult: (bool didPop, Object? result) async {
        if (didPop) {
          // Saat canPop = true, pop terjadi dulu baru callback: rotasi harus diatur ulang setelah pop sudah
          // Lakukan pada cabang yang terjadi, agar halaman di bawah mulai dari frame pertama animasi keluar dengan benar.
          _resetScreenRotationIfAny();
          return;
        }
        if (_controlsLocked) {
          // Klik kembali hanya menunjukkan sudah terkunci, tidak keluar dari halaman pemutaran; klik area terkunci untuk menampilkan ikon buka kunci.
          return;
        }
        // Mode layar penuh di mobile: kembali ke mode potret dulu baru keluar, halaman detail tidak melewati frame lanskap.
        await _restorePortraitBeforePop();
        // Mode rotasi desktop: arah direstorasi sebelum keluar dari halaman (jalur intersepsi dengan canPop = false,
        // Setelah reset, pop secara manual).
        _resetScreenRotationIfAny();
        if (context.mounted) {
          Navigator.of(context).pop();
        }
      },
      child: CallbackShortcuts(
      bindings: _shortcutBindings,
      child: Focus(
        focusNode: _pageFocus,
        skipTraversal: true,
        autofocus: true,
        child: AnnotatedRegion<SystemUiOverlayStyle>(
          value: const SystemUiOverlayStyle(
            statusBarColor: Colors.transparent,
            statusBarIconBrightness: Brightness.light,
            statusBarBrightness: Brightness.dark,
            systemNavigationBarColor: AppTokens.playerBackground,
            systemNavigationBarIconBrightness: Brightness.light,
          ),
          child: Scaffold(
            backgroundColor: AppTokens.playerBackground,
            // Solusi gestur:
            // - Klik terbagi berdasarkan sumber PointerEvent ([_handleScreenTapUp]):
            //   Mouse tetap makna desktop: satu kali klik langsung ganti putar; sentuh/stylus pakai ulang perilaku mobile layar miring
            //   Makna: satu kali klik tampilkan/sembunyikan bilah kontrol, dua kali klik ganti putar (efektif juga di desktop layar sentuh);
            //   Sentuh layar potret di ponsat tetap satu kali klik untuk putar/jeda;
            //   Sentuh dan mouse sintetis dide duplikasi berdasarkan posisi & waktu, prioritas sentuh asli.
            // - Setelah terkunci hanya bisa dibuka kunci melalui ikon pojok, klik gambar di desktop/mobile bisa panggil ikon.
            // - Geser atas/bawah ganti episode pakai Listener bawah bandingkan pergeseran pointer, lewati arena gesture,
            //   Hindari direbut oleh recognizer anak (scroll/slider);
            // - Tekan lama bagian kiri/kanan layar untuk cepat mundur/maju, geser kiri/kanan untuk geser progress (di arena tekan diam
            //   → Tekan lama menang, geser dulu → drag menang, saling eksklusif dengan geser atas/bawah untuk ganti episode).
            body: MouseRegion(
              onHover: _onMouseHover,
              cursor: hideCursor
                  ? SystemMouseCursors.none
                  : _isWindowsPlatform
                  ? SystemMouseCursors.basic
                  : MouseCursor.defer,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                // Klik menggunakan satu handler klik tunggal/ganda ([_handleScreenTapUp]):
                // Tidak mendaftar onTap/onDoubleTap, hindari 300ms double click Flutter default
                // Jeda ganda pada window handle dengan kecepatan klik sedikit lambat akan berubah menjadi dua klik tunggal. Klik tombol kontrol lapisan
                // yang akan dimakan oleh arena gestur, tidak akan salah memicu klik gambar.
                onTapUp: locked
                    ? (_) => _showUnlockBadge()
                    : _handleScreenTapUp,
                // Tekan lama pada layar: Sementara 2x hanya di perangkat seluler, kembalikan ke kecepatan asli saat dilepaskan.
                // Desktop tidak memiliki tekan lama, pertahankan interaksi mouse/spasi asli.
                // Mobile mode potret: tekan lama 1/3 bagian tengah popup pengaturan pemutaran, sisi kiri/kanan tetap kecepatan 2x sementara.
                // Mode penuh mempertahankan perilaku asli (tekan lama di mana saja 2x); desktop tidak memiliki tekan lama.
                onLongPressStart: _isMobilePlatform && !locked
                    ? (LongPressStartDetails details) {
                        final double width =
                            MediaQuery.sizeOf(context).width;
                        if (!isWide &&
                            isPlayerSheetZone(
                              details.localPosition.dx,
                              width,
                            )) {
                          _showPlayerActions();
                        } else {
                          _startHoldSpeed();
                        }
                      }
                    : null,
                onLongPressEnd: _isMobilePlatform && !locked
                    ? (_) => _stopHoldSpeed()
                    : null,
                onLongPressCancel: _isMobilePlatform && !locked
                    ? _stopHoldSpeed
                    : null,
                onHorizontalDragStart: locked || _miniPlayer
                    ? null
                    : (_) => _startScrub(),
                onHorizontalDragUpdate: locked || _miniPlayer
                    ? null
                    : (DragUpdateDetails details) {
                        final Size size = MediaQuery.sizeOf(context);
                        _updateScrub(details.delta.dx, size.width);
                      },
                onHorizontalDragEnd: locked || _miniPlayer
                    ? null
                    : (_) => _endScrub(),
                onHorizontalDragCancel: locked || _miniPlayer
                    ? null
                    : _endScrub,
                // Mobile mode potret / lanskap: geser atas/bahan untuk beralih episode (sama dengan threshold dan penentuan lepas tangan).
    // Desktop tidak mendaftar pengenali vertikal, tetap menggunakan perbandingan pergerakan Listener di bawah, dan hindari merebut tekan lama.
    onVerticalDragStart: swipeToSwitch ? _onVerticalDragStart : null,
    onVerticalDragUpdate: swipeToSwitch ? _onVerticalDragUpdate : null,
    onVerticalDragEnd: swipeToSwitch ? _onVerticalDragEnd : null,
    onVerticalDragCancel: !swipeToSwitch
                    ? null
                    : () {
                        _swipeToken++;
                        unawaited(_animateSwipe(0));
                      },
                child: Listener(
                  behavior: HitTestBehavior.translucent,
                  // Roda desktop geser ke atas/bawah untuk pergantian episode (sama dengan geser sentuh atas/bawah: scroll ke bawah = episode berikutnya).
                  onPointerSignal: _handleWheelSignal,
                  onPointerDown: (PointerDownEvent event) {
                    _pointerStart = event.position;
                    _activePointers.add(event.pointer);
                    if (_isDirectPointerKind(event.kind)) {
                      _recordDirectInput(event.position);
                    }
                    // Saat menahan kontrol apa pun (termasuk tombol bilah kontrol), hentikan timer terlebih dahulu,
                    // Lepas jari untuk mengembalikan timer sembunyi otomatis; state terkunci akan memunculkan ikon buka kunci.
                    if (_controlsLocked) {
                      _showUnlockBadge();
                    } else {
                      _scheduleControlsHide();
                    }
                  },
                  onPointerUp: (PointerUpEvent event) {
                    _activePointers.remove(event.pointer);
                    if (_controlsLocked) {
                      _scheduleUnlockHide();
                    } else {
                      _scheduleControlsHide();
                    }
                    final Offset? start = _pointerStart;
                    _pointerStart = null;
                    if (_controlsLocked) {
                      return; // State terkunci menonaktifkan geser untuk pergantian episode.
                    }
                    if (_miniPlayer || _isMobilePlatform) {
                      return; // Perangkat seluler pergantian episode vertikal diberikan ke animasi tangan
                    }
                    if (start == null) {
                      return;
                    }
                    final Offset delta = event.position - start;
                    // Geser vertikal: geser ke atas = episode berikutnya, geser ke bawah = episode sebelumnya (sesuai dengan drama pendek umum).
                    if (delta.dy.abs() >= 90 &&
                        delta.dy.abs() > delta.dx.abs() * 1.5) {
                      if (delta.dy < 0) {
                        _playNext();
                      } else {
                        _playPrevious();
                      }
                    }
                  },
                  onPointerCancel: (PointerCancelEvent event) {
                    _activePointers.remove(event.pointer);
                    _pointerStart = null;
                    if (_controlsLocked) {
                      _scheduleUnlockHide();
                    } else {
                      _scheduleControlsHide();
                    }
                  },
                  child: Stack(
                    fit: StackFit.expand,
                    children: <Widget>[
                      // Layar episode saat ini + danmaku: seluruhnya ikut geser ke atas/bawah bersama jari.
                      // Catatan: di bawah vo=mediacodec_embed, Video adalah PlatformView native,
                      // Akan menelan semua sentuhan di area tertutupnya (menyebabkan klik untuk beralih layer control, geser atas/bawah,
                      // Klik panel episode mengakibatkan semua tidak berfungsi), jadi harus dibungkus dengan IgnorePointer,
                      // Serahkan semua gesture ke lapisan gesture Flutter di atas.
                      // Tetap pertahankan lapisan video jika streaming sudah pernah dibuka: jika tidak, satu startup yang gagal akan
                      // Ganti layar yang sedang diputar dengan sampul, muncul sebagai "Ada suara tapi tanpa gambar dan terus error".
                      // State diam sepenuhnya mempertahankan pohon sebelum perubahan: Video/danmaku langsung sebagai Stack
                      // Node anak. Video dari mediacodec_embed Android adalah native
                      // PlatformView, ditempatkan di dalam Positioned/Transform/nested Stack
                      // Keduanya akan menyebabkan layar hitam. Hanya saat pergeseran tidak 0 yang baru ke lapisan nested.
                      // Di mode lanskap mobile, hanya sampul transisi yang bisa dislide, layar saat ini diam: layar lanskap
                      // Memenuhi layar penuh, saat pergeseran keseluruhan, blok hitam mediacodec_embed akan muncul sebelum
                      // Sampul akan muncul, terlihat seperti "menjadi hitam saat disentuh".
                      if (_swipeDy == 0 || _isMobilePlatform) ...<Widget>[
                        // Halaman pramuat episode berikutnya: disembunyikan di belakang halaman saat ini,
                        // Keluar frame; saat ganti episode, naikkan ke utama dan langsung tukar key.
                        // Ponsel Android juga mount texture pramuat: tidak mount saat frame kedua mungkin
                        // tidak dirender, texture dipasang kemudian latar hitam di bawah menutupinya, tidak mengubah tampilan.
                        if (_preloadController != null)
                          IgnorePointer(
                            child: Center(
                              child: Video(
                                key: ValueKey<VideoController>(
                                  _preloadController!,
                                ),
                                controller: _preloadController!,
                                controls: NoVideoControls,
                                fit: BoxFit.contain,
                              ),
                            ),
                          ),
                        // Latar hitam pembatas: ketika aspek rasio episode berbeda, batas hitam atas/bawah episode saat tidak
                        // Tampilkan frame pertama episode berikutnya.
                        // Ponsel Android juga mount texture pramuat: tidak mount saat frame kedua mungkin
                        // tidak dirender, texture dipasang kemudian latar hitam di bawah menutupinya, tidak mengubah tampilan.
                        if (_preloadController != null)
                          const Positioned.fill(
                            child: ColoredBox(
                              color: AppTokens.playerBackground,
                            ),
                          ),
                        if (_controller == null ||
                            (_currentStream == null &&
                                (_loading || _error != null)))
                          PosterArtwork(
                            drama: drama,
                            variant: PosterVariant.full,
                          )
                        else
                          IgnorePointer(
                            child: Center(
                              child: Video(
                                key: ValueKey<VideoController>(_controller!),
                                controller: _controller!,
                                controls: NoVideoControls,
                                fit: BoxFit.contain,
                              ),
                            ),
                          ),
                        if (_danmakuOn && _danmakuCues.isNotEmpty)
                          Positioned.fromRect(
                            rect: danmakuVideoRect(
                              area: MediaQuery.sizeOf(context),
                              videoWidth: _videoWidth,
                              videoHeight: _videoHeight,
                            ),
                            child: ValueListenableBuilder<DanmakuSettings>(
                              valueListenable: danmakuSettingsNotifier,
                              builder:
                                  (
                                    BuildContext context,
                                    DanmakuSettings settings,
                                    _,
                                  ) {
                                    return DanmakuLayer(
                                      cues: _danmakuCues,
                                      position: _danmakuClock,
                                      playing: _danmakuPlaying,
                                      travel: settings.travel,
                                      fontSize: settings.fontSize,
                                      area: settings.area,
                                      // Tekan lama untuk kecepatan putar sementara juga harus membuat danmaku mengikuti progres.
                                      rate: _holdSpeedActive
                                          ? _activeHoldRate
                                          : _rate,
                                    );
                                  },
                            ),
                          ),
                        // Watermark banner "Episode N © RiswanTSM" di bagian
                        // tengah: ikut episode aktif, semua mode pemutar,
                        // tampilan sama persis dengan video hasil unduhan
                        // di galeri.
                        _buildWatermark(),
                      ] else
                        Positioned.fill(
                          child: Transform.translate(
                            offset: Offset(0, _swipeDy),
                            child: _buildCurrentVideoLayer(drama),
                          ),
                        ),
                      // Geser atas (episode berikutnya) tidak pakai Video kedua lagi: Android
                      // mediacodec_embed merebut output video menyebabkan suara tanpa gambar.
                      // Gunakan sampul selama transisi, setelah lepas, _boot akan membuka ulang dari cache.
                      if (_swipeDirection > 0 && !_miniPlayer)
                        Positioned.fill(
                          child: Transform.translate(
                            offset: Offset(0, screenHeight + _swipeDy),
                            child: PosterArtwork(
                              drama: _activeDrama,
                              variant: PosterVariant.full,
                            ),
                          ),
                        ),
                      // Geser bawah (episode sebelumnya) juga pakai cover masuk dari atas.
                      if (_swipeDirection < 0 && !_miniPlayer)
                        Positioned.fill(
                          child: Transform.translate(
                            offset: Offset(0, -screenHeight + _swipeDy),
                            child: PosterArtwork(
                              drama: _activeDrama,
                              variant: PosterVariant.full,
                            ),
                          ),
                        ),
                      if (_miniPlayer)
                        Positioned.fill(
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onPanStart: (_) => _miniPlayerChannel.invokeMethod<void>('drag'),
                          ),
                        ),
                      // Autoplay desktop: saat open ulang, tampilkan frame terakhir dulu agar tidak ada layar hitam.
                      // Untuk autoplay di mode potret ponsel, gunakan animasi geser halaman penuh, tidak bertumpukan di lapisan ini.
                      if (_freezeFrame != null && !_isMobilePlatform)
                        Positioned.fill(
                          child: ColoredBox(
                            color: AppTokens.playerBackground,
                            child: RawImage(
                              image: _freezeFrame,
                              fit: BoxFit.contain,
                            ),
                          ),
                        ),
                      // Tampilkan tidak ada loading circle selama transisi autoplay: dari akhir episode sampai awal episode berikutnya hanya boleh
                      // Pertahankan gambar, seharusnya tidak ada tampilan "Memuat satu episode".
                      if (_loading && !_autoAdvanceTransition)
                        const _CenteredStatus(loading: true),
                      if (_error != null)
                        _CenteredStatus(message: _error!, onRetry: _boot),
                      AnimatedOpacity(
                        key: const Key('player-controls'),
                        opacity: showControls ? 1 : 0,
                        // Transisi tidak pakai fade out: judul/progress bar lama tidak boleh muncul sama sekali.
                        duration: _autoAdvanceTransition || windowsLocked
                            ? Duration.zero
                            : const Duration(milliseconds: 160),
                        child: IgnorePointer(
                          ignoring: !showControls,
                          child: miniPlayerControls ?? DecoratedBox(
                            // scrim hanya menutupi header/bottom bar, area tengah tidak gelap
                            // (issue #139; lihat konstan di docs/prototypes/player-scrim-compare.html).
                            decoration: const BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                colors: <Color>[
                                  Color(0xA6000000),
                                  Color(0x00000000),
                                  Color(0x00000000),
                                  Color(0xD9000000),
                                ],
                                stops: <double>[0, 0.16, 0.84, 1],
                              ),
                            ),
                            // Gunakan top/bottom alignment bukan Column+Spacer:
                            // Spacer akan memenuhi area tengah dan menelan klik, menyebabkan layer gesture di bawah tidak menerima event.
                            child: SafeArea(
                              child: Stack(
                                children: <Widget>[
                                  Align(
                                    alignment: Alignment.topCenter,
                                    child: _PlayerTopBar(
                                      drama: drama,
                                      episodeNumber: _episode,
                                      qualityLabel:
                                          _currentStream?.definition ?? '',
                                      sleepTimer: _sleepTimer.state,
                                      onSleepTimer: _showSleepTimerSheet,
                                      showMobileActions: compactControls,
                                      speedLabel: _speedLabel,
                                      onSpeed: _showSpeedSheet,
                                      isFullscreen: _fullscreenIndicator,
                                      onToggleFullscreen: _toggleFullscreen,
                                      onCast: castEntryAvailable()
                                          ? _openCast
                                          : null,
                                      casting: _cast?.isCasting ?? false,
                                      // Di layar utama aplikasi mobile, tombol unduh dipindah ke dalam popup pengaturan pemutaran.
                                      onDownload:
                                          (compactControls ||
                                              _currentEpisodeId.isEmpty)
                                          ? null
                                          : () => _downloadCurrentEpisode(),
                                      downloadDone: _downloadDoneNow,
                                      downloadTooltip: _downloadLabelNow.isEmpty
                                          ? 'Unduh Episode Ini'
                                          : _downloadLabelNow,
                                    ),
                                  ),
                                  // Kunci pemutaran dan sakelar cache Windows ditempatkan di bawah layar utama.
                                  if (_lockAvailable)
                                    Align(
                                      alignment: Alignment.topLeft,
                                      child: Padding(
                                        padding: const EdgeInsets.only(
                                          left: 8,
                                          top: 52,
                                        ),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            _GlassSquareButton(
                                              icon: Icons.lock_open_rounded,
                                              tooltip: 'Kunci Lapisan Kontrol',
                                              onPressed: _toggleLock,
                                            ),
                                            if (_isWindowsPlatform)
                                              IconButton(
                                                tooltip: windowsPreloadEnabled
                                                    ? 'Matikan pracas episode berikutnya'
                                                    : 'Aktifkan pracas episode berikutnya',
                                                isSelected: windowsPreloadEnabled,
                                                icon: const Icon(Icons.cloud_off_outlined),
                                                selectedIcon: const Icon(Icons.cloud_download_outlined),
                                                color: Colors.white,
                                                onPressed: _toggleWindowsPreload,
                                              ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  Align(
                                    alignment: Alignment.bottomCenter,
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: <Widget>[
                                        if (_player != null)
                                          Padding(
                                            padding: const EdgeInsets.fromLTRB(
                                              16,
                                              0,
                                              16,
                                              2,
                                            ),
                                            child: _PlaybackProgress(
                                              // Selama pra-muat, durasi total mungkin sudah tersedia, saat ganti episode baca ulang status player baru.
                                              key: ObjectKey(_player),
                                              player: _player!,
                                              onTogglePlay: _togglePlay,
                                              playFocusNode: _playButtonFocus,
                                              onSeek: _seekToFraction,
                                              onPrevious: _playPrevious,
                                              onNext: _playNext,
                                              muted: _muted,
                                              volume: _volume,
                                              onToggleMute: _toggleMute,
                                              onVolumeChanged: (double value) {
                                                if (_muted) {
                                                  _toggleMute();
                                                }
                                                _setVolume(value);
                                              },
                                              // Saat fokus pada volume desktop → masih tetap tekan lama
                                              // Tentukan pipa (issue #88); TV tetap
                                              // Slider memiliki kontrol nilai bawaan.
                                              onArrowRightHold: _isDesktopPlatform
                                                  ? _handleArrowRight
                                                  : null,
                                              speedLabel: _speedLabel,
                                              onSpeed: _showSpeedSheet,
                                              onShowQuality: _showQualitySheet,
                                              onOpenEpisodes: _showEpisodes,
                                              rotateButton: rotateButton,
                                              miniPlayerButton: miniPlayerButton,
                                              bossKeyButton: bossKeyButton,
                                              isFullscreen:
                                                  _fullscreenIndicator,
                                              onToggleFullscreen:
                                                  _toggleFullscreen,
                                              // Hanya di perangkat seluler yang dipindahkan ke bilah operasi kanan;
                                              // Desktop selalu mempertahankan layout desktop asli.
                                              compact: compactControls,
                                              // Nomor episode dan total episode untuk pemilihan episode di mode potret.
                                              episodeNumber: _episode,
                                              episodeTotal: _episodeCount > 0
                                                  ? _episodeCount
                                                  : drama.episodes,
                                            ),
                                          )
                                        else
                                          // Player tidak siap (lingkuan UI murni): sisi
                                          // Tombol grup tidak bergantung pada instance player, tetap dapat digunakan;
                                          // Hanya sembunyikan tombol putar/ganti episode/volume yang memerlukan instance.
                                          Padding(
                                            padding: const EdgeInsets.fromLTRB(
                                              12,
                                              0,
                                              8,
                                              0,
                                            ),
                                            child: Row(
                                              children: <Widget>[
                                                const Spacer(),
                                                if (!compactControls) ...<
                                                  Widget
                                                >[
                                                  _RailTextAction(
                                                    label: _speedLabel,
                                                    onTap: _showSpeedSheet,
                                                  ),
                                                  _GlassSquareButton(
                                                    icon: Icons
                                                        .high_quality_rounded,
                                                    tooltip: 'Kualitas',
                                                    onPressed:
                                                        _showQualitySheet,
                                                  ),
                                                  _GlassSquareButton(
                                                    icon: Icons.list_rounded,
                                                    tooltip: 'Pilih Episode',
                                                    onPressed: _showEpisodes,
                                                  ),
                                                ],
                                                // Mode potret di perangkat seluler: fullscreen dan kecepatan putar di bilah atas,
                                                // Player tidak siap: tidak ada fallback lagi di bagian bawah.
                                                if (!compactControls)
                                                  _GlassSquareButton(
                                                    icon: _fullscreenIndicator
                                                        ? Icons
                                                              .fullscreen_exit_rounded
                                                        : Icons
                                                              .fullscreen_rounded,
                                                    tooltip:
                                                        _fullscreenIndicator
                                                        ? 'Keluar Layar Penuh'
                                                        : 'Layar Penuh',
                                                    onPressed:
                                                        _toggleFullscreen,
                                                  ),
                                              ],
                                            ),
                                          ),
                                        // Desktop tetap mempertahankan panel 'Episode berikutnya'; perangkat seluler
                                        // Mode potret sudah diubah menjadi geser atas/bawah untuk beralih episode, tidak ditampilkan lagi.
                                        if (!isWide && !_isMobilePlatform) ...<
                                          Widget
                                        >[
                                          const SizedBox(height: 10),
                                          _NextEpisodePanel(
                                            drama: drama,
                                            nextEpisode: nextEpisode,
                                            episodeTitle: _titleForEpisode(
                                              nextEpisode,
                                            ),
                                            autoPlay: _autoPlay,
                                            enabled:
                                                _episodeCount == 0 ||
                                                _episode < _episodeCount,
                                            onToggleAutoPlay: () =>
                                                _setAutoPlay(!_autoPlay),
                                            onOpenNext: _playNext,
                                          ),
                                        ],
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                      // Mainkan sumber lanskap di mode potret: pintasan "layar penuh" di dalam hitam, secara horizontal di tengah.
                      // Ditempatkan sengaja di lapisan kontrol—tidak disembunyikan secara otomatis bersama lapisan kontrol,
                      // Kalau tidak, saat layar gelap pengguna tidak akan punya kesempatan menemukan masukannya.
                      if (showFullscreenHint)
                        Positioned(
                          top: fullscreenHintVideoRect.bottom + 4,
                          left: 0,
                          right: 0,
                          child: Center(
                            child: _PortraitFullscreenHint(
                              key: const Key('portrait-fullscreen-hint'),
                              onPressed: _toggleFullscreen,
                            ),
                          ),
                        ),
                      // Umpan balik pause di mobile: ikon putar abu-abu putih setengah transparan di tengah (seperti TikTok).
                      IgnorePointer(
                        child: AnimatedOpacity(
                          opacity: shouldShowPausedIndicator(
                                mobile: _isMobilePlatform,
                                hasPlayer: _player != null,
                                playing: _playing,
                                // Transisi pemutaran berurutan tidak dianggap jeda, jangan tampilkan ikon putar di tengah sebentar.
                                loading: _loading || _autoAdvanceTransition,
                                hasError: _error != null,
                              )
                              ? 1
                              : 0,
                          duration: const Duration(milliseconds: 160),
                          child: const Center(
                            child: Icon(
                              Icons.play_arrow_rounded,
                              size: 64,
                              color: Color(0x9EFFFFFF),
                              shadows: <Shadow>[
                                Shadow(
                                  color: Color(0x59000000),
                                  blurRadius: 10,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      // Tekan lama 2x menampilkan pesan di tengah atas (tidak menutupi layar);
                      // Geser kiri-kanan untuk mengatur progress masih menggunakan indikator tengah.
                      // Posisi waktu di-refresh real-time: saat ditekan lama di desktop bisa puluhan detik,
                      // Menggunakan snapshot saat build akan tetap di titik awal tekan lama (issue #88).
                      if (_holdSpeedActive)
                        Align(
                          alignment: Alignment.topCenter,
                          child: Padding(
                            padding: const EdgeInsets.only(top: 104),
                            child: StreamBuilder<Duration>(
                              stream: _player?.stream.position,
                              initialData: _player?.state.position,
                              builder: (BuildContext context, _) =>
                                  _SeekIndicator(data: _seekIndicatorData()),
                            ),
                          ),
                        ),
                      // Tanda kunci independen dari masker, di desktop dan mobile secara konsisten muncul berdasarkan aktivitas pengguna,
                      // Sembunyikan otomatis setelah 5 detik timeout; ditempatkan di lapisan paling atas terlepas dari lapisan kontrol, untuk memastikan
                      // Satu-satunya target yang bisa diklik dalam keadaan terkunci.
                      if (locked && _unlockVisible)
                        Align(
                          alignment: Alignment.topLeft,
                          child: SafeArea(
                            child: Padding(
                              padding: const EdgeInsets.only(left: 8, top: 52),
                              child: _GlassSquareButton(
                                icon: Icons.lock_rounded,
                                tooltip: 'Buka Kunci',
                                onPressed: _toggleLock,
                              ),
                            ),
                          ),
                        ),
                      if (_scrubbing)
                        Center(
                          child: _SeekIndicator(data: _seekIndicatorData()),
                        ),
                      // Bilah operasi: di mode potret, vertikal tengah di sisi kanan (ponsel hanya menampilkan danmaku / setelan /
                      // Koleksi, tidak lagi menempel di progress bar, agar bar kontrol bawah tidak sesak);
                      // Mode lanskap (layar penuh / rotasi fisik) juga vertikal tengah di sisi kanan.
                      // Pengecualian: mode potret selalu tampil (setelah issue #161) — layer control tidak hilang,
                      // Pusat akan menutupi pusat layar untuk lama, jadi diubah ke pojok kanan bawah (seperti TikTok),
                      // Dan ikon diperkecil; posisi lain tetap di tengah.
                      if (showControls && !_miniPlayer && !windowsLocked) ...<
                        Widget
                      >[
                        if (isWide)
                          Positioned(
                            right: 10,
                            top: 0,
                            bottom: 0,
                            child: Center(
                              child: _buildActionRail(compact: false),
                            ),
                          )
                        else if (_portraitAlwaysVisible)
                          Positioned(
                            right: 12,
                            // Hindari bar progress bawah dan pemilihan episode (safe zone ~100-110 tinggi).
                            bottom: 120,
                            child: _buildActionRail(compact: compactControls),
                          )
                        else
                          Positioned(
                            right: 12,
                            top: 0,
                            bottom: 0,
                            child: Center(
                              // Desktop: Tetap pertahankan toolbar asli bahkan jika jendela sempit
                              // (Koleksi / Bagikan), jangan beralih ke layout versi mobile.
                              child: _buildActionRail(
                                compact: compactControls,
                              ),
                            ),
                          ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
    );
  }
}

/// Kapsul indikator di tengah saat tekan lama maju/mundur cepat dan geser kiri-kanan mengatur progres.
class _SeekIndicator extends StatelessWidget {
  const _SeekIndicator({required this.data});

  final ({IconData icon, String label, String time}) data;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.72),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(data.icon, size: 20, color: Colors.white),
          const SizedBox(width: 8),
          Text(
            data.label,
            style: const TextStyle(
              fontSize: 14,
              height: 1.2,
              fontWeight: FontWeight.w700,
              color: Colors.white,
            ),
          ),
          const SizedBox(width: 10),
          Text(
            data.time,
            style: TextStyle(
              fontSize: 12.5,
              height: 1.2,
              color: Colors.white.withValues(alpha: 0.75),
            ),
          ),
        ],
      ),
    );
  }
}

class _CenteredStatus extends StatelessWidget {
  const _CenteredStatus({this.loading = false, this.message, this.onRetry});

  final bool loading;
  final String? message;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: loading
          ? const SizedBox(
              width: 26,
              height: 26,
              child: CircularProgressIndicator(strokeWidth: 2.4),
            )
          : Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(
                  message ?? '',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.4,
                    color: Colors.white.withValues(alpha: 0.86),
                  ),
                ),
                const SizedBox(height: 14),
                Material(
                  color: AppTokens.immersiveAccent,
                  borderRadius: BorderRadius.circular(9),
                  child: InkWell(
                    onTap: onRetry,
                    borderRadius: BorderRadius.circular(9),
                    child: const Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: 18,
                        vertical: 9,
                      ),
                      child: Text(
                        'Coba Lagi',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
    );
  }
}

class _PlayerTopBar extends StatelessWidget {
  const _PlayerTopBar({
    required this.drama,
    required this.episodeNumber,
    required this.qualityLabel,
    required this.sleepTimer,
    required this.onSleepTimer,
    this.showMobileActions = false,
    this.speedLabel = '',
    this.onSpeed,
    this.isFullscreen = false,
    this.onToggleFullscreen,
    this.onCast,
    this.casting = false,
    this.onDownload,
    this.downloadDone = false,
    this.downloadTooltip = 'Unduh Episode Ini',
  });

  final Drama drama;
  final int episodeNumber;

  /// Kualitas streaming saat ini (misal 1080P); string kosong berarti belum siap, subtitle hanya menampilkan nomor episode.
  final String qualityLabel;

  /// Status dan akses untuk penutupan otomatis: setiap layout menempatkannya di sisi kanan bilah atas, dengan countdown yang berubah sesuai status.
  final ValueListenable<SleepTimerState?> sleepTimer;
  final VoidCallback onSleepTimer;

  /// Mode potret pada perangkat seluler: di sebelah kanan judul tempatkan tombol kecepatan putar dan layar penuh (layar penuh dipindahkan dari bar kontrol bawah).
  final bool showMobileActions;
  final String speedLabel;
  final VoidCallback? onSpeed;
  final bool isFullscreen;
  final VoidCallback? onToggleFullscreen;

  /// Masuk screen casting; null berarti platform saat ini tidak menampilkannya (misalnya iOS belum mengaktifkan eksperimental flag).
  final VoidCallback? onCast;
  final bool casting;

  /// Masukan unduhan: null tidak ditampilkan (di ponsel masuk ke lapisan pengaturan pemutaran); [downloadDone] di-gray-kan.
  final VoidCallback? onDownload;
  final bool downloadDone;
  final String downloadTooltip;

  @override
  Widget build(BuildContext context) {
    final String subtitle = qualityLabel.isEmpty
        ? 'Episode $episodeNumber'
        : 'Episode $episodeNumber · $qualityLabel';
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 2, 6, 0),
      child: Row(
        children: <Widget>[
          IconButton(
            tooltip: 'Kembali',
            onPressed: () => Navigator.of(context).maybePop(),
            icon: const Icon(
              Icons.arrow_back_ios_new_rounded,
              size: 20,
              color: Colors.white,
            ),
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints.tightFor(width: 44, height: 44),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                AutoTranslateText(
                  drama.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14,
                    height: 1.2,
                    fontWeight: FontWeight.w600,
                    color: Colors.white.withValues(alpha: 0.94),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    height: 1.2,
                    color: Colors.white.withValues(alpha: 0.60),
                  ),
                ),
              ],
            ),
          ),
          if (onCast != null)
            _GlassSquareButton(
              icon: casting
                  ? Icons.cast_connected_rounded
                  : Icons.cast_rounded,
              tooltip: casting ? 'Sedang cast' : 'Cast',
              onPressed: onCast!,
            ),
          // Di desktop, tombol unduh ditempatkan di bilah atas (di mobile, ruang di bilah atas terlalu sempit, jadi unduh dimasukkan ke popup pengaturan pemutaran).
          if (onDownload != null)
            _GlassSquareButton(
              icon: downloadDone
                  ? Icons.download_done_rounded
                  : Icons.download_rounded,
              tooltip: downloadTooltip,
              onPressed: downloadDone ? null : onDownload,
            ),
          // Window pinning di macOS di native title bar (WindowPinManager), top bar tidak memasukkan pintu masuk.
          // Timer close: layout portrait dan landscape ditempatkan di kanan top bar, judul adalah Expanded tidak akan tumpah.
          // Letakkan klaster di Expanded dengan rata kanan: di layar sempit, kapsul dan akses kecepatan putar dapat menyusut secara fleksibel
          // (elipsis teks), bar bawah tidak akan overflow di lebar dan bahasa apa pun.
          Expanded(
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: <Widget>[
                Flexible(child: SleepTimerEntry(timer: sleepTimer, onTap: onSleepTimer)),
                if (showMobileActions) ...<Widget>[
                  Flexible(
                    child: _RailTextAction(label: speedLabel, onTap: onSpeed ?? () {}),
                  ),
                  _GlassSquareButton(
                    icon: isFullscreen
                        ? Icons.fullscreen_exit_rounded
                        : Icons.fullscreen_rounded,
                    tooltip: isFullscreen ? 'Keluar Layar Penuh' : 'Layar Penuh',
                    onPressed: onToggleFullscreen ?? () {},
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _GlassSquareButton extends StatelessWidget {
  const _GlassSquareButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  final IconData icon;
  final String tooltip;

  /// Saat null, tombol di-disable dan tidak bisa diklik (misal tombol unduh saat status 'telah diunduh').
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      icon: Icon(icon, size: 20, color: Colors.white.withValues(alpha: 0.86)),
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints.tightFor(width: 36, height: 36),
    );
  }
}

/// Umpan balik pause mobile: ada pemutar, tidak sedang memutar, belum dimuat, tanpa error menampilkan ikon putar di tengah.
@visibleForTesting
bool shouldShowPausedIndicator({
  required bool mobile,
  required bool hasPlayer,
  required bool playing,
  required bool loading,
  required bool hasError,
}) {
  return mobile && hasPlayer && !playing && !loading && !hasError;
}

/// Tekan lama sepertiga tengah membuka setelan pemutar; kedua sisi tetap 2x sementara.
@visibleForTesting
bool isPlayerSheetZone(double x, double width) {
  if (width <= 0) {
    return false;
  }
  return x >= width / 3 && x <= width * 2 / 3;
}

const double _swipeCommitFraction = 0.28;
const double _swipeCommitVelocity = 800;

/// Toggle pre-resolve episode tetangga (hanya cache hasil resolve, tidak membangun pemutar kedua).
const bool _kEnablePrefetch = true;

const Duration _nextEpisodeLead = Duration(seconds: 30);

@visibleForTesting
bool shouldPrefetchAndroidHead({
  required Duration remaining,
  required Duration bufferedAhead,
}) =>
    remaining <= _nextEpisodeLead &&
    remaining >= const Duration(seconds: 2) &&
    bufferedAhead >= const Duration(seconds: 2);

/// Stream jenis apa yang layak menghangatkan intro: hanya tautan langsung MP4 progresif. Stream terenkripsi (cenc) juga bisa dihangatkan —
/// Layanan loopback meneruskan byte terenkripsi apa adanya, decryption_key yang mpv set sebelum open mendekripsi seperti biasa
/// (issue #149 layar hitam ganti episode Android: dulu seluruh batch yang membawa kunci dikecualikan, hanya bisa mulai stream dingin).
@visibleForTesting
bool canWarmEpisodeHead({required StreamInfo stream, required Uri? uri}) =>
    !stream.undecodable &&
    !stream.hls &&
    !stream.dash &&
    uri != null &&
    uri.hasAuthority &&
    (uri.scheme == 'https' || uri.scheme == 'http');

/// Platform yang mengizinkan jalur pra-muat kedua untuk ganti episode mulus. Hanya desktop: tekstur adalah jalur pemutar utamanya,
/// Cara dekode sebelum dan sesudah promosi konsisten. Android dan iOS sama-sama memakai satu pemutar untuk mulai stream.
///
/// Android pernah membuka jalur tekstur pra-muat untuk verifikasi perangkat nyata (issue #149), pengujian ulang menolak
/// (issue #150): jalur kedua dibangun mode texture (vo=gpu + hwdec=no, soft-decode penuh),
/// Setelah promosi satu episode penuh terjebak soft-decode — teruji Mi Box S generasi 1 tanggal 2026-12-23 episode ke-3 auto-maraton
/// CPU ~92% tanpa resource hard-decode, langsung embed hard-decode hanya ~35%. Setelah gerbang Android ditutup
/// Maraton memakai mulai stream embed milik _boot, tetap memakan simpanan intro hangat (_nextHead) untuk mempercepat.
@visibleForTesting
bool seamlessPreloadEnabledForPlatform(TargetPlatform platform) =>
    platform == TargetPlatform.windows ||
    platform == TargetPlatform.macOS ||
    platform == TargetPlatform.linux;

/// Kriteria siapnya pra-muat Android: jalur kedua harus sudah mengeluarkan ukuran frame pertama dan durasi baru dianggap siap,
/// Sukses open saja tidak cukup, lebih baik dinilai timeout dan kembali ke rantai stream asli daripada menaikkan pemutar yang belum keluar satu frame pun.
@visibleForTesting
bool preloadFirstFrameReady({
  required int width,
  required int height,
  required Duration duration,
}) =>
    width > 0 && height > 0 && duration > Duration.zero;

/// Apakah satu frame nyaris hitam total: sampling sekitar 1024 piksel, nilai maksimum saluran mana pun mencapai 8 dinilai tidak hitam.
/// Tanpa data piksel valid tidak dinilai (kembalikan false), menghindari fallback keliru ke gambar normal.
@visibleForTesting
bool frameMostlyBlack({
  required Uint8List rgba,
  required int width,
  required int height,
}) {
  if (width <= 0 || height <= 0) return false;
  final int total = width * height;
  if (rgba.length < total * 4) return false;
  final int step = total > 1024 ? total ~/ 1024 : 1;
  for (int i = 0; i < total; i += step) {
    final int o = i * 4;
    final int r = rgba[o];
    final int g = rgba[o + 1];
    final int b = rgba[o + 2];
    final int brightest = r > g ? (r > b ? r : b) : (g > b ? g : b);
    if (brightest >= 8) return false;
  }
  return true;
}

/// Target pre-resolve episode berikutnya; mengembalikan 0 untuk episode terakhir atau input tidak valid.
@visibleForTesting
int nextPreloadEpisode(int current, int count) {
  if (count <= 0 || current < 1 || current >= count) {
    return 0;
  }
  return current + 1;
}

/// Apakah pause di akhir video perlu menekan control layer (tidak memunculkan judul dan progress bar).
///
/// Hanya bila "benar-benar akan maraton" dan "pause berasal dari akhir video" baru ditekan; episode terakhir, autoplay mati,
/// Timer "putar sampai episode ini habis" juga harus memunculkan control layer dengan normal.
@visibleForTesting
bool shouldSuppressPauseControls({
  required bool autoPlay,
  required bool sleepTimerStopsAtEpisodeEnd,
  required bool lastEpisode,
  required bool episodeEnded,
}) {
  return episodeEnded &&
      autoPlay &&
      !sleepTimerStopsAtEpisodeEnd &&
      !lastEpisode;
}

/// Apakah harus mulai pra-muat episode berikutnya.
@visibleForTesting
bool shouldStartPreload({
  required bool enabled,
  required bool alreadyPreloaded,
  required bool preloading,
  required bool miniPlayer,
  required bool switchingQuality,
  required bool loading,
  required bool failedThisEpisode,
  required bool autoAdvanceExpected,
  required Duration remaining,
  Duration lead = const Duration(seconds: 8),
  Duration minimum = const Duration(seconds: 1),
}) {
  if (!enabled ||
      alreadyPreloaded ||
      preloading ||
      miniPlayer ||
      switchingQuality ||
      loading ||
      failedThisEpisode ||
      !autoAdvanceExpected) {
    return false;
  }
  return remaining <= lead && remaining >= minimum;
}

/// Apakah pemutar pra-muat boleh dinaikkan menjadi episode saat ini.
@visibleForTesting
bool shouldPromotePreload({
  required bool hasPreload,
  required int? preloadEpisode,
  required int currentEpisode,
}) {
  return hasPreload && preloadEpisode == currentEpisode + 1;
}

/// Pemutar cadangan Windows berhenti di awal, minimal buffer dua detik (video sangat pendek buffer sampai akhir).
bool _windowsPreloadReady(Rect? texture, PlayerState state) {
  if (texture == null || texture.width <= 1 || texture.height <= 1 ||
      state.duration <= Duration.zero) {
    return false;
  }
  const lead = Duration(seconds: 2);
  final target = state.duration < lead ? state.duration : lead;
  return state.buffer >= target;
}

/// Arah lepas geser atas-bawah: 1 = episode berikutnya, -1 = episode sebelumnya, 0 = memantul.
@visibleForTesting
int swipeCommitDirection({
  required double dy,
  required double velocity,
  required double height,
}) {
  if (height <= 0) {
    return 0;
  }
  final double threshold = height * _swipeCommitFraction;
  if (dy < 0 && (dy.abs() >= threshold || velocity <= -_swipeCommitVelocity)) {
    return 1;
  }
  if (dy > 0 && (dy.abs() >= threshold || velocity >= _swipeCommitVelocity)) {
    return -1;
  }
  return 0;
}

String _formatDuration(Duration value) {
  final int totalSeconds = value.inSeconds;
  final int minutes = (totalSeconds ~/ 60) % 60;
  final int seconds = totalSeconds % 60;
  final int hours = totalSeconds ~/ 3600;
  final String mm = minutes.toString().padLeft(2, '0');
  final String ss = seconds.toString().padLeft(2, '0');
  return hours > 0 ? '$hours:$mm:$ss' : '$mm:$ss';
}

/// Area kontrol bawah (mengikuti konvensi pemutar desktop):
/// Baris atas — waktu saat ini, progress bar tipis selebar layar, total durasi rata kanan-kiri;
/// Baris bawah — episode sebelumnya / putar-pause / episode berikutnya / mute + bar volume inline di kiri,
/// Kecepatan / kualitas / pilih episode / layar penuh di kanan.
class _PlaybackProgress extends StatelessWidget {
  const _PlaybackProgress({
    super.key,
    required this.player,
    required this.onTogglePlay,
    this.playFocusNode,
    required this.onSeek,
    required this.onPrevious,
    required this.onNext,
    required this.muted,
    required this.volume,
    required this.onToggleMute,
    required this.onVolumeChanged,
    this.onArrowRightHold,
    required this.speedLabel,
    required this.onSpeed,
    required this.onShowQuality,
    required this.onOpenEpisodes,
    this.rotateButton,
    this.miniPlayerButton,
    this.bossKeyButton,
    required this.isFullscreen,
    required this.onToggleFullscreen,
    this.compact = false,
    this.episodeNumber = 1,
    this.episodeTotal = 0,
  });

  final Player player;
  final VoidCallback onTogglePlay;

  /// Node fokus tombol putar di bilah kontrol lebar layar/TV (remote masuk ke sini).
  final FocusNode? playFocusNode;
  final ValueChanged<double> onSeek;
  final VoidCallback onPrevious;
  final VoidCallback onNext;
  final bool muted;
  final double volume;
  final VoidCallback onToggleMute;
  final ValueChanged<double> onVolumeChanged;

  /// Desktop: fokus durasi volume bar menentukan deteksi ketukan/tekan lama tombol → ([_PlayerScreenState
  /// ._handleArrowRight]) . Kirim null (TV) untuk mempertahankan nilai bawaan Slider ←/→.
  final bool Function(KeyEvent event)? onArrowRightHold;
  final String speedLabel;
  final VoidCallback onSpeed;
  final VoidCallback onShowQuality;
  final VoidCallback onOpenEpisodes;

  /// Entri desktop"putar ulang layar"; null tidak ditampilkan (mobile / jendela kecil).
  final Widget? rotateButton;
  final Widget? miniPlayerButton;

  /// Entri tombol bos desktop (issue #159); null tidak ditampilkan (mobile / jendela kecil / sudah dimatikan di pengaturan).
  final Widget? bossKeyButton;
  final bool isFullscreen;
  final VoidCallback onToggleFullscreen;
  final bool compact;

  /// Jumlah episode saat ini dan total di bar pemilihan bagian bawah mode potret (0 = tidak diketahui).
  final int episodeNumber;
  final int episodeTotal;
  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        StreamBuilder<Duration>(
          stream: player.stream.position,
          initialData: player.state.position,
          builder: (BuildContext context, AsyncSnapshot<Duration> posSnap) {
            return StreamBuilder<Duration>(
              stream: player.stream.duration,
              initialData: player.state.duration,
              builder: (BuildContext context, AsyncSnapshot<Duration> durSnap) {
                final Duration position = posSnap.data ?? Duration.zero;
                final Duration total = durSnap.data ?? Duration.zero;
                final double fraction = total.inMilliseconds > 0
                    ? (position.inMilliseconds / total.inMilliseconds).clamp(
                        0.0,
                        1.0,
                      )
                    : 0.0;
                return Column(
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Text(
                          _formatDuration(position),
                          style: TextStyle(
                            fontSize: 11,
                            height: 1.2,
                            color: Colors.white.withValues(alpha: 0.72),
                          ),
                        ),
                        Expanded(
                          child: Semantics(
                            label: 'Progres ${(fraction * 100).round()}%',
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                              ),
                              child: _ProgressBar(
                                value: fraction,
                                onSeek: onSeek,
                              ),
                            ),
                          ),
                        ),
                        Text(
                          _formatDuration(total),
                          style: TextStyle(
                            fontSize: 11,
                            height: 1.2,
                            color: Colors.white.withValues(alpha: 0.72),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    // Di perangkat seluler mode potret: baris di bawah bilah kemajuan adalah masukan pemilihan episode, buka panel episode saat diklik.
                    // Pemilihan episode di sidebar telah dihapus, ini adalah satu-satunya masukan pemilihan episode di mode potret, jadi hanya
                    // Hanya tidak ditampilkan jika 'hanya ada satu episode' (film / satu episode); episode tidak tersedia
                    // (Jika total 0) masih perlu dipertahankan, jika tidak pengguna tidak akan ada masukannya.
                    if (compact && episodeTotal != 1)
                      Padding(
                        padding: const EdgeInsets.only(top: 4, bottom: 6),
                        child: _CompactEpisodeBar(
                          episodeNumber: episodeNumber,
                          total: episodeTotal,
                          onTap: onOpenEpisodes,
                        ),
                      ),
                    Row(
                      children: <Widget>[
                        // Mobile mode potret: klik gambar untuk jeda, geser atas/bawah untuk ganti episode; layar penuh dan kecepatan putar
                        // sudah pindah ke header, hanya waktu dan progress bar yang di bawah.
                        if (!compact) ...<Widget>[
                          _GlassSquareButton(
                            icon: Icons.skip_previous_rounded,
                            tooltip: 'Episode Sebelumnya',
                            onPressed: onPrevious,
                          ),
                          StreamBuilder<bool>(
                            stream: player.stream.playing,
                            initialData: player.state.playing,
                            builder:
                                (
                                  BuildContext context,
                                  AsyncSnapshot<bool> snapshot,
                                ) {
                                  final bool playing =
                                      snapshot.data ?? false;
                                  return Semantics(
                                    button: true,
                                    label: playing ? 'Jeda' : 'Putar',
                                    child: IconButton(
                                      tooltip: playing ? 'Jeda' : 'Putar',
                                      focusNode: playFocusNode,
                                      onPressed: onTogglePlay,
                                      icon: Icon(
                                        playing
                                            ? Icons.pause_rounded
                                            : Icons.play_arrow_rounded,
                                        size: 26,
                                        color: Colors.white,
                                      ),
                                      padding: EdgeInsets.zero,
                                      constraints:
                                          const BoxConstraints.tightFor(
                                            width: 34,
                                            height: 34,
                                          ),
                                    ),
                                  );
                                },
                          ),
                          _GlassSquareButton(
                            icon: Icons.skip_next_rounded,
                            tooltip: 'Episode Berikutnya',
                            onPressed: onNext,
                          ),
                          const SizedBox(width: 6),
                          _GlassSquareButton(
                            icon: muted
                                ? Icons.volume_off_rounded
                                : Icons.volume_up_rounded,
                            tooltip: muted ? 'Suarakan' : 'Bisukan',
                            onPressed: onToggleMute,
                          ),
                          Expanded(
                            child: Align(
                              alignment: Alignment.centerLeft,
                              // Padding 90px hanya lebar diharapkan: 320px di mode potret dengan Expanded
                              // Jika tidak dapat dibagi 90, gunakan ConstrainedBox agar slider mengikuti ruang yang tersedia
                              // Ruang menciut untuk menghindari overflow pada bottom bar.
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(
                                  maxWidth: 90,
                                ),
                                child: SliderTheme(
                                  data: SliderThemeData(
                                    trackHeight: 3,
                                    overlayShape: SliderComponentShape.noOverlay,
                                    thumbShape: const RoundSliderThumbShape(
                                      enabledThumbRadius: 5,
                                    ),
                                    activeTrackColor: AppTokens.immersiveAccent,
                                    inactiveTrackColor: Colors.white.withValues(
                                      alpha: 0.24,
                                    ),
                                    thumbColor: Colors.white,
                                  ),
                                  child: _EscapableSlider(
                                    // Fokus pada slider volume dengan tekan lama → juga dikelola oleh kecepatan putar sementara,
                                    // Tidak lagi diambil alih oleh Slider untuk menaikkan volume secara terus-menerus (issue #88).
                                    onArrowRight: onArrowRightHold,
                                    builder: (FocusNode node) => Slider(
                                      focusNode: node,
                                      value: (muted ? 0.0 : volume).clamp(
                                        0.0,
                                        1.0,
                                      ),
                                      onChanged: onVolumeChanged,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          _RailTextAction(
                            label: speedLabel,
                            onTap: onSpeed,
                          ),
                          _GlassSquareButton(
                            icon: Icons.high_quality_rounded,
                            tooltip: 'Kualitas',
                            onPressed: onShowQuality,
                          ),
                          _GlassSquareButton(
                            icon: Icons.list_rounded,
                            tooltip: 'Pilih Episode',
                            onPressed: onOpenEpisodes,
                          ),
                          ?rotateButton,
                          ?miniPlayerButton,
                          ?bossKeyButton,
                          _GlassSquareButton(
                            icon: isFullscreen
                                ? Icons.fullscreen_exit_rounded
                                : Icons.fullscreen_rounded,
                            tooltip: isFullscreen ? 'Keluar Layar Penuh' : 'Layar Penuh',
                            onPressed: onToggleFullscreen,
                          ),
                        ],
                      ],
                    ),
                  ],
                );
              },
            );
          },
        ),
      ],
    );
  }
}

/// Saat memutar sumber lanskap dalam potret, pintu masuk "Layar Penuh" di kanan letterbox bawah gambar.
/// Tampil permanen (tidak masuk control layer), ketuk sekali masuk layar penuh lanskap, aksi sama dengan tombol layar penuh di bar atas.
class _PortraitFullscreenHint extends StatelessWidget {
  const _PortraitFullscreenHint({super.key, required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: 'Putar Layar Penuh',
      child: Material(
        color: const Color(0x73000000),
        borderRadius: BorderRadius.circular(14),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onPressed,
          child: Container(
            height: 32,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: const Color(0x1FFFFFFF)),
            ),
            child: const Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Icon(
                  Icons.fullscreen_rounded,
                  size: 16,
                  color: Color(0xE6FFFFFF),
                ),
                SizedBox(width: 4),
                Text(
                  'Layar Penuh',
                  style: TextStyle(
                    fontSize: 12.5,
                    height: 1.2,
                    fontWeight: FontWeight.w600,
                    color: Color(0xE6FFFFFF),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Pintu masuk pilih episode di bawah progress bar pada potret mobile.
/// Satu baris kapsul gelap: ikon daftar + "Pilih Episode" + episode saat ini / total episode + panah atas,
/// Yang terbuka adalah panel pilih episode yang sama dengan rail aksi di kanan.
class _CompactEpisodeBar extends StatelessWidget {
  const _CompactEpisodeBar({
    required this.episodeNumber,
    required this.total,
    required this.onTap,
  });

  final int episodeNumber;
  final int total;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final String count = total > 0 ? 'Total $total episode' : '';
    final String subtitle = count.isEmpty
        ? 'Episode $episodeNumber'
        : 'Episode $episodeNumber · $count';
    return Semantics(
      button: true,
      label: 'Pilih episode. $subtitle',
      child: Material(
        color: const Color(0x8C141418),
        borderRadius: BorderRadius.circular(14),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Container(
            height: 40,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: const Color(0x1FFFFFFF)),
            ),
            child: Row(
              children: <Widget>[
                const Icon(
                  Icons.video_library_outlined,
                  size: 17,
                  color: Color(0xFFE8E8EC),
                ),
                const SizedBox(width: 8),
                const Text(
                  'Pilih Episode',
                  style: TextStyle(
                    fontSize: 13.5,
                    height: 1.2,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12,
                      height: 1.2,
                      color: Color(0xB3FFFFFF),
                    ),
                  ),
                ),
                const Icon(
                  Icons.keyboard_arrow_up_rounded,
                  size: 20,
                  color: Color(0xB3FFFFFF),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Tombol teks pada baris kontrol bawah (kecepatan "1.5x" dll).
class _RailTextAction extends StatelessWidget {
  const _RailTextAction({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(6),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            softWrap: false,
            textScaler: MediaQuery.textScalerOf(context).clamp(
              maxScaleFactor: 1.3,
            ),
            style: TextStyle(
              fontSize: 12.5,
              height: 1.2,
              fontWeight: FontWeight.w600,
              color: Colors.white.withValues(alpha: 0.90),
            ),
          ),
        ),
      ),
    );
  }
}

/// Progress bar pemutaran utama: saat digeser hanya preview posisi lokal, seek dikirim sekali saat lepas.
///
/// issue #142: implementasi lama mengubah setiap event geser menjadi satu seek, saat digeser cepat
/// Puluhan sampai ratusan seek per detik dilempar ke pemutar, gambar tersendat bahkan seluruh proses crash.
/// Semantik sama dengan progress bar jendela kecil dan geser layar penuh: preview hanya mengubah tampilan, seek dilakukan saat lepas.
class _ProgressBar extends StatefulWidget {
  const _ProgressBar({required this.value, required this.onSeek});

  final double value;
  final ValueChanged<double> onSeek;

  @override
  State<_ProgressBar> createState() => _ProgressBarState();
}

class _ProgressBarState extends State<_ProgressBar> {
  /// Skor pratinjau saat sedang ditarik; saat tidak ditarik, null, menunjukkan posisi pemutar yang sebenarnya.
  double? _dragPreview;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 22,
      child: LayoutBuilder(
        builder: (BuildContext context, BoxConstraints constraints) {
          final double width = constraints.maxWidth;
          final double playedWidth = width * (_dragPreview ?? widget.value);

          double? fractionAt(Offset localPosition) {
            if (width <= 0) {
              return null;
            }
            return (localPosition.dx / width).clamp(0.0, 1.0);
          }

          return GestureDetector(
            key: const Key('player-progress-bar'),
            behavior: HitTestBehavior.opaque,
            // Satu kali klik: saat diangkat lakukan seek sekali; setelah drag menang tap tidak lagi terpicu,
            // Jadi satu kali drag hanya mengirim seek sekali saat dilepas.
            onTapUp: (TapUpDetails details) {
              final double? fraction = fractionAt(details.localPosition);
              if (fraction != null) {
                widget.onSeek(fraction);
              }
            },
            onHorizontalDragStart: (DragStartDetails details) {
              setState(() => _dragPreview = fractionAt(details.localPosition));
            },
            onHorizontalDragUpdate: (DragUpdateDetails details) {
              setState(() => _dragPreview = fractionAt(details.localPosition));
            },
            onHorizontalDragEnd: (DragEndDetails details) {
              final double? preview = _dragPreview;
              setState(() => _dragPreview = null);
              if (preview != null) {
                widget.onSeek(preview);
              }
            },
            onHorizontalDragCancel: () {
              setState(() => _dragPreview = null);
            },
            child: Stack(
              alignment: Alignment.centerLeft,
              children: <Widget>[
                Container(
                  height: 2,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.24),
                    borderRadius: BorderRadius.circular(1),
                  ),
                ),
                Container(
                  width: playedWidth,
                  height: 2,
                  decoration: BoxDecoration(
                    color: AppTokens.immersiveAccent,
                    borderRadius: BorderRadius.circular(1),
                  ),
                ),
                Positioned(
                  left: (playedWidth - 4).clamp(0, width),
                  child: Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: AppTokens.immersiveAccent,
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.85),
                        width: 1,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _ActionRail extends StatelessWidget {
  const _ActionRail({
    required this.onFavorite,
    required this.onShare,
    required this.speedLabel,
    required this.onSpeed,
    required this.danmakuOn,
    required this.onToggleDanmaku,
    required this.onDanmakuSettings,
    required this.onMore,
    this.favorited = false,
    this.compact = false,
    this.iconSize = 27,
  });

  final VoidCallback onFavorite;
  final VoidCallback onShare;
  final String speedLabel;
  final VoidCallback onSpeed;
  final bool danmakuOn;
  final VoidCallback onToggleDanmaku;
  final VoidCallback onDanmakuSettings;

  /// Di sisi kanan pada perangkat seluler, akses 'Pengaturan Putar': membuka pengaturan kejelasan/danmaku (komentar berjalan)/putar otomatis/volume.
  final VoidCallback onMore;
  final bool favorited;
  final bool compact;

  /// Ukuran ikon: mode potret yang selalu tampil mengirim 23, yang lain 27 (lihat [_PlayerScreenState._buildActionRail]).
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        if (compact) ...<Widget>[
          // Kecepatan putar sudah dipindah ke top bar; pemilihan episode sekarang ditangani oleh bar episode di bagian bawah (dengan info nomor episode, lebih dekat ke ibu jari),
          // Kapsul hanya menyimpan danmaku / pengaturan / koleksi.
          _RailAction(
            icon: danmakuOn
                ? Icons.subtitles_rounded
                : Icons.subtitles_off_rounded,
            label: danmakuOn ? 'Danmaku Nyala' : 'Danmaku Mati',
            onTap: onToggleDanmaku,
            iconSize: iconSize,
          ),
          const SizedBox(height: 10),
          _RailAction(
            icon: Icons.tune_rounded,
            label: 'Pengaturan',
            tooltip: 'Setelan Pemutaran',
            onTap: onMore,
            iconSize: iconSize,
          ),
          const SizedBox(height: 18),
          _RailAction(
            icon: favorited ? Icons.star_rounded : Icons.star_border_rounded,
            label: favorited ? 'Terfavorit' : 'Favorit',
            onTap: onFavorite,
            iconColor: favorited ? const Color(0xFFFFC94D) : null,
            iconSize: iconSize,
          ),
        ] else ...<Widget>[
          _RailAction(
            icon: danmakuOn
                ? Icons.subtitles_rounded
                : Icons.subtitles_off_rounded,
            label: danmakuOn ? 'Danmaku Nyala' : 'Danmaku Mati',
            onTap: onToggleDanmaku,
          ),
          const SizedBox(height: 10),
          // Di samping switch: pintu masuk pengaturan; desktop membuka panel floating.
          _RailAction(
            icon: Icons.tune_rounded,
            label: 'Setelan Danmaku',
            onTap: onDanmakuSettings,
          ),
          const SizedBox(height: 18),
          _RailAction(
            icon: favorited ? Icons.star_rounded : Icons.star_border_rounded,
            label: favorited ? 'Terfavorit' : 'Favorit',
            onTap: onFavorite,
            iconColor: favorited ? const Color(0xFFFFC94D) : null,
          ),
          const SizedBox(height: 20),
          _RailAction(
            icon: Icons.forward_rounded,
            label: 'Bagikan',
            onTap: onShare,
          ),
        ],
      ],
    );
  }
}

class _RailAction extends StatelessWidget {
  const _RailAction({
    required this.icon,
    required this.label,
    required this.onTap,
    this.iconColor,
    this.tooltip,
    this.iconSize = 27,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  /// Ukuran ikon (mode potret yang selalu tampil diperkecil, lihat [_ActionRail.iconSize]).
  final double iconSize;

  /// Warna ikon yang ditimpa (misalnya emas untuk status terpilih); jika tidak diisi, akan menggunakan putih secara default.
  final Color? iconColor;

  /// Tooltip opsional; bagian kanan 'Pengaturan Putar' menggunakannya untuk memberi akses stabil ke pengujian dan aksesibilitas.
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final Widget action = Semantics(
      button: true,
      label: label,
      child: InkResponse(
        onTap: onTap,
        radius: 26,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(
              icon,
              size: iconSize,
              color: iconColor ?? Colors.white.withValues(alpha: 0.94),
              shadows: <Shadow>[
                Shadow(
                  color: Colors.black.withValues(alpha: 0.35),
                  blurRadius: 8,
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              label,
              style: TextStyle(
                fontSize: 10.5,
                height: 1.2,
                color: Colors.white.withValues(alpha: 0.86),
                shadows: <Shadow>[
                  Shadow(
                    color: Colors.black.withValues(alpha: 0.45),
                    blurRadius: 6,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
    if (tooltip == null) {
      return action;
    }
    return Tooltip(message: tooltip!, child: action);
  }
}

class _NextEpisodePanel extends StatelessWidget {
  const _NextEpisodePanel({
    required this.drama,
    required this.nextEpisode,
    required this.episodeTitle,
    required this.autoPlay,
    required this.enabled,
    required this.onToggleAutoPlay,
    required this.onOpenNext,
  });

  final Drama drama;
  final int nextEpisode;

  /// Judul episode saat ini; digunakan untuk menampilkan nama episode di kartu 'Episode Berikutnya'.
  final String episodeTitle;
  final bool autoPlay;

  /// Dinonaktifkan saat sudah di episode terakhir.
  final bool enabled;
  final VoidCallback onToggleAutoPlay;
  final VoidCallback onOpenNext;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 13, 16, 12),
      decoration: const BoxDecoration(
        color: Color(0xFF101014),
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        border: Border(top: BorderSide(color: Color(0x14FFFFFF), width: 0.8)),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                const Text(
                  'Episode Berikutnya',
                  style: TextStyle(
                    fontSize: 15,
                    height: 1.2,
                    fontWeight: FontWeight.w600,
                    color: Colors.white,
                  ),
                ),
                const Spacer(),
                Text(
                  'Putar otomatis',
                  style: TextStyle(
                    fontSize: 10.5,
                    height: 1.2,
                    color: Colors.white.withValues(alpha: 0.52),
                  ),
                ),
                const SizedBox(width: 7),
                _AutoPlaySwitch(value: autoPlay, onToggle: onToggleAutoPlay),
              ],
            ),
            const SizedBox(height: 11),
            Opacity(
              opacity: enabled ? 1 : 0.45,
              child: InkWell(
                onTap: enabled ? onOpenNext : null,
                borderRadius: BorderRadius.circular(12),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Row(
                    children: <Widget>[
                      ClipRRect(
                        borderRadius: BorderRadius.circular(9),
                        child: SizedBox(
                          width: 56,
                          height: 72,
                          child: PosterArtwork(
                            drama: drama,
                            variant: PosterVariant.thumb,
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Text(
                              'Episode $nextEpisode',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 13.5,
                                height: 1.25,
                                fontWeight: FontWeight.w600,
                                color: Colors.white,
                              ),
                            ),
                            const SizedBox(height: 5),
                            Text(
                              episodeTitle.isNotEmpty
                                  ? episodeTitle
                                  : drama.episodeTitle(nextEpisode),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                height: 1.3,
                                color: Colors.white.withValues(alpha: 0.58),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Icon(
                        Icons.play_circle_outline_rounded,
                        size: 26,
                        color: Colors.white.withValues(alpha: 0.74),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AutoPlaySwitch extends StatelessWidget {
  const _AutoPlaySwitch({required this.value, required this.onToggle});

  final bool value;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      toggled: value,
      label: 'Putar otomatis',
      child: GestureDetector(
        onTap: onToggle,
        behavior: HitTestBehavior.opaque,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          width: 36,
          height: 21,
          padding: const EdgeInsets.all(2),
          decoration: BoxDecoration(
            color: value
                ? AppTokens.immersiveAccent
                : Colors.white.withValues(alpha: 0.20),
            borderRadius: BorderRadius.circular(11),
          ),
          child: AnimatedAlign(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            alignment: value ? Alignment.centerRight : Alignment.centerLeft,
            child: Container(
              width: 17,
              height: 17,
              decoration: const BoxDecoration(
                color: Colors.white,
                shape: BoxShape.circle,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Panel pilih episode: chip musim + grid pembagian episode.
///
/// Menekan musim hanya mengganti "daftar episode musim mana yang sedang dipilih", tidak langsung mengganti gambar pemutaran;
/// Barulah setelah episode tertentu dipilih "musim + episode" diserahkan bersama ke halaman putar, menghindari salah ketik musim langsung lompat.
class _EpisodeSheet extends StatefulWidget {
  const _EpisodeSheet({
    required this.episodes,
    required this.current,
    required this.seasonsFuture,
    required this.currentSeriesId,
    required this.loadEpisodes,
    this.dramaTitle = '',
  });

  /// Daftar episode untuk musim yang sedang diputar (digunakan ulang di layar pertama tanpa permintaan ulang); kosong berarti belum diambil.
  final List<EpisodeInfo> episodes;
  final int current;

  /// Daftar musim drama multi-musim (masih mungkin dalam permintaan); tidak menampilkan bar musim jika kurang dari dua musim.
  final Future<List<SeasonInfo>> seasonsFuture;
  final String currentSeriesId;

  /// Judul drama untuk "salin judul" lewat tekan lama sel episode.
  final String dramaTitle;

  /// Ambil episode per musim; panggil sesuai permintaan saat musim lain dipilih.
  final Future<List<EpisodeInfo>> Function(String seriesId) loadEpisodes;

  @override
  State<_EpisodeSheet> createState() => _EpisodeSheetState();
}

class _EpisodeSheetState extends State<_EpisodeSheet> {
  late String _seriesId = widget.currentSeriesId;
  late List<EpisodeInfo> _episodes = widget.episodes;
  List<SeasonInfo> _seasons = const <SeasonInfo>[];
  bool _loading = false;
  String? _error;

  /// Nomor urutan permintaan pergantian musim: saat beberapa musim diklik berurutan, hanya hasil terakhir yang diakui.
  int _seasonToken = 0;

  /// Pengontrol scroll untuk grid episode: saat panel dibuka, fokus ke baris di mana episode saat ini berada.
  final ScrollController _gridController = ScrollController();

  /// Apakah perlu menggulirkan grid ke episode saat ini setelah tata letak berikutnya (saat pertama dibuka / mengganti musim untuk mengambil data kembali).
  bool _scrollToCurrentPending = false;

  @override
  void initState() {
    super.initState();
    // Panel dibuka dulu, data diisi nanti: daftar musim masih dalam permintaan, atau baru masuk halaman pemutaran episode belum kembali,
    // Biarkan panel terlihat segera, jangan user merasa klik tidak ada respons.
    unawaited(_loadSeasons());
    if (widget.episodes.isEmpty) {
      _loading = true; // Dalam initState, tetapkan nilai langsung tanpa perlu setState
      unawaited(_fetchEpisodes(_seriesId));
    }
    _scrollToCurrentPending = true;
  }

  @override
  void dispose() {
    _gridController.dispose();
    super.dispose();
  }

  Future<void> _loadSeasons() async {
    final List<SeasonInfo> seasons = await widget.seasonsFuture;
    if (!mounted) {
      return;
    }
    setState(() => _seasons = seasons);
  }

  Future<void> _selectSeason(SeasonInfo season) async {
    if (season.seriesId == _seriesId) {
      return;
    }
    final bool empty = season.episodeCount <= 0;
    setState(() {
      _seriesId = season.seriesId;
      _episodes = const <EpisodeInfo>[];
      _error = empty ? 'Musim ini belum tayang, segera hadir' : null;
      _loading = !empty;
    });
    if (empty) {
      return;
    }
    await _fetchEpisodes(season.seriesId);
  }

  /// Mengambil episode untuk satu musim: digunakan bersama dengan 'panel dibuka dulu, isi layar pertama kemudian' untuk pergantian musim, hanya mengenali permintaan terakhir.
  Future<void> _fetchEpisodes(String seriesId) async {
    final int token = ++_seasonToken;
    try {
      final List<EpisodeInfo> list = await widget.loadEpisodes(seriesId);
      if (!mounted || token != _seasonToken) {
        return;
      }
      setState(() {
        _episodes = list;
        _loading = false;
        _error = list.isEmpty ? 'Musim ini belum tayang, segera hadir' : null;
        // Setiap data tiba layout akan berubah, posisi episode saatini dicari di frame berikutnya.
        _scrollToCurrentPending = true;
      });
    } on ApiException catch (error) {
      if (!mounted || token != _seasonToken) {
        return;
      }
      setState(() {
        _loading = false;
        _error = error.userMessage;
      });
    }
  }

  /// Indeks episode saat ini dalam daftar episode; tidak ditemukan (belum tayang dll) kembali ke 0, jatuh ke bagian atas daftar.
  int _indexOfNumber(int number) {
    for (int i = 0; i < _episodes.length; i++) {
      if (_episodes[i].number == number) {
        return i;
      }
    }
    return 0;
  }

  /// Gulir grid ke baris di mana episode saat ini berada dan coba ratakan di tengah; saat panel baru dibuka viewport belum diukur, gunakan clamp sebagai fallback.
  void _scrollToCurrent(BuildContext gridContext, int row) {
    if (!_gridController.hasClients || row < 0) {
      return;
    }
    final RenderBox? grid = gridContext.findRenderObject() as RenderBox?;
    final double? width = grid?.size.width;
    if (width == null || width <= 0) {
      return;
    }
    final int columns = width >= 560 ? 10 : (width >= 380 ? 7 : 5);
    final double cellWidth = (width - 32 - (columns - 1) * 7) / columns;
    final double cellHeight = cellWidth / 1.6;
    final double rowPitch = cellHeight + 7;
    final double viewport = _gridController.position.viewportDimension;
    final double target = row * rowPitch - (viewport - cellHeight) / 2;
    _gridController.jumpTo(
      target.clamp(0.0, _gridController.position.maxScrollExtent),
    );
  }

  @override
  Widget build(BuildContext context) {
    final double maxHeight = MediaQuery.sizeOf(context).height * 0.62;
    final bool sameSeason = _seriesId == widget.currentSeriesId;
    final String subtitle = _loading
        ? 'Memuat'
        : _episodes.isEmpty
        ? 'Belum ada episode'
        : 'Total ${_episodes.length} episode';
    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            PlayerSheetHeader(title: 'Pilih Episode', subtitle: subtitle),
            if (_seasons.length > 1)
              SizedBox(
                height: 40,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  itemCount: _seasons.length,
                  separatorBuilder: (BuildContext _, int _) =>
                      const SizedBox(width: 8),
                  itemBuilder: (BuildContext context, int index) {
                    final SeasonInfo season = _seasons[index];
                    final bool selected = season.seriesId == _seriesId;
                    return Material(
                      color: selected
                          ? AppTokens.immersiveAccent
                          : Colors.white.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(8),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        // Hanya tukar list, tidak tukar video pemutaran; tukar bersama setelah memilih episode.
                        onTap: () => _selectSeason(season),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          child: Center(
                            child: Text(
                              season.index > 0
                                  ? 'Musim ${season.index}'
                                  : season.title,
                              style: TextStyle(
                                fontSize: 12.5,
                                height: 1.1,
                                fontWeight: selected
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                                color: selected
                                    ? Colors.white
                                    : Colors.white.withValues(alpha: 0.78),
                              ),
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            Flexible(child: _buildBody(context, sameSeason)),
          ],
        ),
      ),
    );
  }

  Widget _buildBody(BuildContext context, bool sameSeason) {
    if (_loading) {
      return _hint('Memuat episode…');
    }
    if (_error != null) {
      return _hint(_error!);
    }
    if (_episodes.isEmpty) {
      return _hint('Episode masih dimuat, tunggu sebentar…');
    }
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints box) {
        // Ukuran grid menyesuaikan lebar popup: popup desktop 10 kolom,
        // medium 7 kolom, mobile 5 kolom, hindari panel 100 episode terlalu besar.
        final double width = box.maxWidth;
        final int columns = width >= 560 ? 10 : (width >= 380 ? 7 : 5);
        // Baris yang berisi episode saat ini: saat panel dibuka, gulir grid ke sana, menghemat waktu untuk drama dengan banyak episode.
        final int currentRow = sameSeason && widget.current > 0
            ? _indexOfNumber(widget.current) ~/ columns
            : -1;
        if (_scrollToCurrentPending) {
          _scrollToCurrentPending = false;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            _scrollToCurrent(context, currentRow);
          });
        }
        return GridView.builder(
          controller: _gridController,
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 18),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            mainAxisSpacing: 7,
            crossAxisSpacing: 7,
            childAspectRatio: 1.6,
          ),
          itemCount: _episodes.length,
          itemBuilder: (BuildContext context, int index) {
            final EpisodeInfo episode = _episodes[index];
            final bool selected =
                sameSeason && episode.number == widget.current;
            // Episode yang dilarang diputar oleh server tidak bisa dipilih, hindari kegagalan setelah diklik.
            final bool enabled = episode.playable;
            return Material(
              color: !enabled
                  ? Colors.white.withValues(alpha: 0.04)
                  : selected
                  ? AppTokens.immersiveAccent
                  : Colors.white.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(7),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: enabled
                    ? () => Navigator.of(context).pop(
                        _EpisodePick(
                          seriesId: _seriesId,
                          number: episode.number,
                        ),
                      )
                    : null,
                // Tekan lama sel episode = salin judul (drama + episode).
                onLongPress: widget.dramaTitle.isEmpty
                    ? null
                    : () => copyTitle(
                        '${widget.dramaTitle} - '
                        'Episode ${episode.number}',
                      ),
                child: Center(
                  child: Text(
                    '${episode.number}',
                    style: TextStyle(
                      fontSize: 12.5,
                      height: 1.1,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                      color: !enabled
                          ? Colors.white.withValues(alpha: 0.30)
                          : selected
                          ? Colors.white
                          : Colors.white.withValues(alpha: 0.78),
                    ),
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _hint(String message) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 28),
      child: Text(
        message,
        style: TextStyle(
          fontSize: 12.5,
          color: Colors.white.withValues(alpha: 0.52),
        ),
      ),
    );
  }
}

/// Panel kualitas: memuat semua kandidat stream episode saat ini, tingkat saat ini di-highlight.
/// Setelah memilih pop kembali membawa [StreamInfo], halaman putar mengeksekusi pergantian kualitas.
class _QualitySheet extends StatelessWidget {
  const _QualitySheet({required this.streams, required this.currentDefinition});

  final List<StreamInfo> streams;
  final String currentDefinition;

  @override
  Widget build(BuildContext context) {
    final double maxHeight = MediaQuery.sizeOf(context).height * 0.62;
    // Resolusi tinggi di depan, untuk memudahkan pemilihan dari tinggi ke rendah.
    final List<StreamInfo> ordered = <StreamInfo>[...streams]
      ..sort((StreamInfo a, StreamInfo b) => b.height.compareTo(a.height));
    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            PlayerSheetHeader(
              title: 'Kualitas',
              subtitle: ordered.isEmpty ? 'Meresolusi' : 'Total ${ordered.length} kualitas',
            ),
            Flexible(
              child: ordered.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.fromLTRB(18, 10, 18, 28),
                      child: Text(
                        'Alamat pemutar masih diresolusi, tunggu sebentar…',
                        style: TextStyle(
                          fontSize: 12.5,
                          color: Colors.white.withValues(alpha: 0.52),
                        ),
                      ),
                    )
                  : ListView.builder(
                      shrinkWrap: true,
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 18),
                      itemCount: ordered.length,
                      itemBuilder: (BuildContext context, int index) {
                        final StreamInfo stream = ordered[index];
                        final bool selected =
                            stream.definition == currentDefinition;
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: Material(
                            color: selected
                                ? AppTokens.immersiveAccent
                                : Colors.white.withValues(alpha: 0.08),
                            borderRadius: BorderRadius.circular(10),
                            clipBehavior: Clip.antiAlias,
                            child: InkWell(
                              onTap: () => Navigator.of(context).pop(stream),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 12,
                                ),
                                child: Row(
                                  children: <Widget>[
                                    Expanded(
                                      child: Text(
                                        stream.label,
                                        style: TextStyle(
                                          fontSize: 13.5,
                                          height: 1.2,
                                          fontWeight: selected
                                              ? FontWeight.w700
                                              : FontWeight.w500,
                                          color: selected
                                              ? Colors.white
                                              : Colors.white.withValues(
                                                  alpha: 0.78,
                                                ),
                                        ),
                                      ),
                                    ),
                                    if (selected) ...<Widget>[
                                      const SizedBox(width: 8),
                                      const Icon(
                                        Icons.check_rounded,
                                        size: 18,
                                        color: Colors.white,
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Panel kecepatan: setelah memilih pop kembali membawa nilai rate, halaman putar setRate langsung efektif.
class _SpeedSheet extends StatelessWidget {
  const _SpeedSheet({required this.current});

  final double current;

  static const List<double> _rates = kPlaybackRateOptions;

  @override
  Widget build(BuildContext context) {
    final double maxHeight = MediaQuery.sizeOf(context).height * 0.62;
    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const PlayerSheetHeader(title: 'Putar dengan kecepatan', subtitle: 'Berlaku seketika'),
            Flexible(
              child: GridView.builder(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 18),
                shrinkWrap: true,
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 3,
                  mainAxisSpacing: 10,
                  crossAxisSpacing: 10,
                  childAspectRatio: 2.4,
                ),
                itemCount: _rates.length,
                itemBuilder: (BuildContext context, int index) {
                  final double rate = _rates[index];
                  final bool selected = rate == current;
                  return Material(
                    color: selected
                        ? AppTokens.immersiveAccent
                        : Colors.white.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(8),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: () => Navigator.of(context).pop(rate),
                      child: Center(
                        child: Text(
                          '${rate}x',
                          style: TextStyle(
                            fontSize: 13.5,
                            height: 1.1,
                            fontWeight: selected
                                ? FontWeight.w700
                                : FontWeight.w500,
                            color: selected
                                ? Colors.white
                                : Colors.white.withValues(alpha: 0.78),
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Nilai balik overlay pilih episode: seriesId dan nomor episode. Ganti musim seriesId berubah, nomor episode kembali ke 1.
class _EpisodePick {
  const _EpisodePick({required this.seriesId, required this.number});

  final String seriesId;
  final int number;
}


/// membuat Slider horizontal tidak lagi "Tertahan" fokus remote.
///
/// Slider merespons ←/→ untuk mengubah nilai itu benar, tapi setelah fokus berada di atasnya ↑/↓ juga ditelan,
/// remote tidak akan bisa keluar lagi. Di sini Slider diberi [FocusNode.onKeyEvent] sendiri
/// node: event sampai ke tangan kita dulu, ↑/↓ diterjemahkan jadi pergerakan fokus arah; → di desktop
/// Bisa diserahkan lewat [onArrowRight] ke halaman untuk penilaian klik/tekan lama, sisanya tetap diserahkan ke Slider
/// (← mengubah nilai, OK tanpa aksi).
class _EscapableSlider extends StatefulWidget {
  const _EscapableSlider({
    required this.builder,
    this.onArrowRight,
  });

  final Widget Function(FocusNode focusNode) builder;

  /// Desktop: tombol → diproses sebelum perilaku bawaan Slider (return true berarti sudah dikonsumsi).
  ///
  /// Rantai fokus didistribusikan sebelum pengendali HardwareKeyboard level halaman (FocusManager saat terikat
  /// Handler global terdaftar saat inisialisasi (urutan pendaftaran di depan), Slider memiliki perilaku keyboard bawaan
  /// akan membuat tekanan → menjadi nilai penyesuaian berkelanjutan, sehingga halaman tidak pernah menerima event, jadi harus
  /// Tangkap di lapisan node ini dan serahkan (issue #88).
  final bool Function(KeyEvent event)? onArrowRight;

  @override
  State<_EscapableSlider> createState() => _EscapableSliderState();
}

class _EscapableSliderState extends State<_EscapableSlider> {
  late final FocusNode _node = FocusNode(
    debugLabel: 'player.slider',
    onKeyEvent: _onKey,
  );

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    // → harus dicegat di ketiga event KeyDown/KeyRepeat/KeyUp: serahkan ke halaman
    // Tekan/tekan lama untuk penentuan ambigu ([_PlayerScreenState._handleArrowRight]).
    if (widget.onArrowRight != null &&
        event.logicalKey == LogicalKeyboardKey.arrowRight) {
      return widget.onArrowRight!(event)
          ? KeyEventResult.handled
          : KeyEventResult.ignored;
    }
    if (event is! KeyDownEvent) {
      return KeyEventResult.ignored;
    }
    final LogicalKeyboardKey key = event.logicalKey;
    final TraversalDirection? direction = key == LogicalKeyboardKey.arrowUp
        ? TraversalDirection.up
        : key == LogicalKeyboardKey.arrowDown
        ? TraversalDirection.down
        : null;
    if (direction == null) {
      return KeyEventResult.ignored;
    }
    Actions.invoke(context, DirectionalFocusIntent(direction));
    return KeyEventResult.handled;
  }

  @override
  void dispose() {
    _node.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(_node);
}

/// Mahkota biru bergaya di atas banner watermark (senada gambar referensi):
/// badan mahkota tiga puncak + alas, isi gradien biru muda, garis tepi biru.
class _WatermarkCrownPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    // Kotak gambar 100 x 78 dipetakan ke ukuran widget.
    double x(double v) => v * size.width / 100;
    double y(double v) => v * size.height / 78;

    final Paint fill =
        Paint()
          ..shader = const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: <Color>[Color(0xFFD9F9FF), Color(0xFF2FD9FF)],
          ).createShader(Rect.fromLTWH(0, 0, size.width, size.height));
    final Paint edge =
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = size.height * 0.06
          ..strokeJoin = StrokeJoin.round
          ..color = const Color(0xFF0FB0E8);

    final Path body =
        Path()
          ..moveTo(x(12), y(62))
          ..lineTo(x(12), y(24))
          ..lineTo(x(31), y(40))
          ..lineTo(x(50), y(12))
          ..lineTo(x(69), y(40))
          ..lineTo(x(88), y(24))
          ..lineTo(x(88), y(62))
          ..close();
    canvas.drawPath(body, fill);
    canvas.drawPath(body, edge);

    final RRect base =
        RRect.fromRectAndRadius(
          Rect.fromLTWH(x(6), y(65), x(88), y(10)),
          Radius.circular(y(4)),
        );
    canvas.drawRRect(base, fill);
    canvas.drawRRect(base, edge);

    // Tiga bulatan di ujung puncak mahkota.
    void bulatan(double cx, double cy, double r) {
      final Offset c = Offset(x(cx), y(cy));
      canvas.drawCircle(c, x(r), fill);
      canvas.drawCircle(c, x(r), edge);
    }

    bulatan(12, 24, 6);
    bulatan(50, 12, 6.5);
    bulatan(88, 24, 6);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// Sayap biru di sisi kiri/kanan teks banner: dua garis menyempit ke arah
/// luar (seperti garis kecepatan), gradien memudar ke ujung luar.
class _WatermarkWingPainter extends CustomPainter {
  _WatermarkWingPainter({required this.flip});

  /// true = cermin (sayap kanan), false = sayap kiri.
  final bool flip;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    if (flip) {
      canvas.translate(size.width, 0);
      canvas.scale(-1, 1);
    }
    final Paint paint =
        Paint()
          ..shader = LinearGradient(
            colors: const <Color>[Color(0x004FE9FF), Color(0xFF4FE9FF)],
            begin: Alignment.centerLeft,
            end: Alignment.centerRight,
          ).createShader(Rect.fromLTWH(0, 0, size.width, size.height));
    final Path atas =
        Path()
          ..moveTo(size.width, size.height * 0.18)
          ..lineTo(size.width * 0.20, size.height * 0.42)
          ..lineTo(size.width, size.height * 0.48)
          ..close();
    final Path bawah =
        Path()
          ..moveTo(size.width, size.height * 0.56)
          ..lineTo(0, size.height * 0.82)
          ..lineTo(size.width, size.height * 0.92)
          ..close();
    canvas.drawPath(atas, paint);
    canvas.drawPath(bawah, paint);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _WatermarkWingPainter oldDelegate) =>
      oldDelegate.flip != flip;
}

/// Garis glow biru bercahaya di bawah banner watermark: gradien transparan
/// - biru - putih di tengah - biru - transparan, dengan bintang kecil di
/// tengah seperti gambar referensi.
class _WatermarkGlowPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final double w = size.width;
    final double cy = size.height / 2;
    final Rect area = Rect.fromLTWH(0, 0, w, size.height);
    Shader shader() => const LinearGradient(
      colors: <Color>[
        Color(0x003EE1FF),
        Color(0xFF3EE1FF),
        Color(0xFFDFFAFF),
        Color(0xFFFFFFFF),
        Color(0xFF3EE1FF),
        Color(0x003EE1FF),
      ],
      stops: <double>[0.0, 0.32, 0.46, 0.5, 0.68, 1.0],
    ).createShader(area);

    // Lapisan glow (kabur) di bawah garis inti.
    canvas.drawLine(
      Offset(w * 0.02, cy),
      Offset(w * 0.98, cy),
      Paint()
        ..shader = shader()
        ..style = PaintingStyle.stroke
        ..strokeWidth = size.height * 0.6
        ..strokeCap = StrokeCap.round
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3),
    );
    // Garis inti terang.
    canvas.drawLine(
      Offset(w * 0.02, cy),
      Offset(w * 0.98, cy),
      Paint()
        ..shader = shader()
        ..style = PaintingStyle.stroke
        ..strokeWidth = size.height * 0.34
        ..strokeCap = StrokeCap.round,
    );
    // Bintang kecil bercahaya tepat di tengah garis.
    canvas.drawCircle(
      Offset(w / 2, cy),
      size.height * 0.62,
      Paint()
        ..color = const Color(0xAA9FE4FF)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3),
    );
    canvas.drawCircle(
      Offset(w / 2, cy),
      size.height * 0.34,
      Paint()..color = Colors.white,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// Logo note TikTok tiga lapis (offset cyan ke kiri-atas, offset merah ke
/// kanan-bawah, inti putih di tengah) — senada bitmap burner di
/// WatermarkBurner.kt (drawTiktokNote, kotak kertas 100 x 90).
class _TiktokNotePainter extends CustomPainter {
  /// Konst supaya bisa dipakai di dalam `const SizedBox` pada
  /// `_tiktokWatermark` (tanpa ini build gagal: const_with_non_const).
  const _TiktokNotePainter();

  @override
  void paint(Canvas canvas, Size size) {
    // Kotak gambar 100 x 90 dipetakan ke ukuran widget.
    double x(double v) => v * size.width / 100;
    double y(double v) => v * size.height / 90;

    void layer(Color color, double dx, double dy) {
      canvas.save();
      canvas.translate(dx, dy);
      final Paint stroke =
          Paint()
            ..color = color
            ..style = PaintingStyle.stroke
            ..strokeWidth = size.width * 0.16
            ..strokeCap = StrokeCap.round
            ..strokeJoin = StrokeJoin.round;
      final Path stem =
          Path()
            ..moveTo(x(44), y(14))
            ..lineTo(x(44), y(66));
      final Path hook =
          Path()
            ..moveTo(x(44), y(14))
            ..quadraticBezierTo(x(76), y(4), x(80), y(34));
      canvas.drawPath(stem, stroke);
      canvas.drawPath(hook, stroke);
      canvas.drawCircle(
        Offset(x(30), y(78)),
        size.width * 0.15,
        Paint()..color = color,
      );
      canvas.restore();
    }

    // Cyan ke kiri-atas, merah ke kanan-bawah, inti putih di tengah.
    layer(const Color(0xFF25F4EE), -size.width * 0.055, -size.width * 0.055);
    layer(const Color(0xFFFE2C55), size.width * 0.055, size.width * 0.055);
    layer(Colors.white, 0, 0);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
