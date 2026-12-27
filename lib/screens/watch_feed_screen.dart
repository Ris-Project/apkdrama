import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../app_state/feed_prefs.dart';
import '../app_state/route_observer.dart';
import '../data/mock_data.dart';
import '../data/recommend_rotation.dart';
import '../models/drama.dart';
import '../models/playback.dart';
import '../player/player_environment.dart';
import '../player/video_output.dart';
import '../providers/data_providers.dart';
import '../theme/app_colors.dart';
import '../widgets/watch_feed_page.dart';
import 'player_screen.dart';

/// Tab "Nonton Drama": feed vertikal layar penuh, drama saat ini autoplay, drama berikutnya pra-muat lebih awal.
///
/// Sampul hanya sebagai fallback saat gagal muat/resolve; kondisi normal langsung memutar episode pertama.
/// "Tonton semua" langsung masuk halaman putar, tanpa melewati halaman detail.
class WatchFeedScreen extends ConsumerStatefulWidget {
  const WatchFeedScreen({
    super.key,
    this.active = true,
    this.environment = PlayerEnvironment.live,
  });

  /// Apakah Tab saat ini di latar depan. IndexedStack membangun semua Tab secara bersamaan,
  /// Hanya parse/mainkan saat aktif, hindari konsumsi kuota parse saat start.
  final bool active;

  /// Ketergantungan pemutar: clock dan pemutar factory (dibagikan dengan halaman pemutaran), widget test disuntikkan implementasi palsu.
  final PlayerEnvironment environment;

  @override
  ConsumerState<WatchFeedScreen> createState() => _WatchFeedScreenState();
}

class _FeedMedia {
  _FeedMedia({
    required this.dramaId,
    required this.player,
    required this.controller,
    required this.bundle,
    required this.stream,
    required this.episodeCount,
    this.probe,
  });

  final String dramaId;
  final Player player;

  /// Null ketika tidak ada output video native (lihat [PlayerEnvironment.createPlayer]).
  final VideoController? controller;
  final PlaybackBundle bundle;
  final StreamInfo stream;
  final int episodeCount;

  /// Probe diagnostik pemutar di jalur ini (null jika diagnostik tidak diaktifkan), dilepaskan bersama pemutar.
  final PlayerProbe? probe;

  /// Sebelum frame pertama selesai dirender, halaman terus menutupi sampul, menghindari layar hitam.
  bool ready = false;

  /// apakah sudah dibatalkan karena halaman diubah. Setelah setiap langkah pemuatan asinkron (ambil stream / open / tunggu frame pertama) harus
  /// Periksa kembali: begitu menjadi true tidak bisa lagi di open atau diputar, jika tidak, aliran yang kedaluwarsa
  /// bisa bersuara sendiri di halaman drama lain.
  bool cancelled = false;

  /// Hanya menandai sebagai tidak valid dan memotong suara, tidak bertanggung jawab untuk dispose.
  ///
  /// Pembebasan harus dilakukan oleh pihak yang membuatnya ([_ensureCurrent] / [_preloadNext]) saat keluar,
  /// Jika tidak, satu jalur akan di dispose di dua tempat: dilepas sebelum operasi open selesai, instance mpv tidak akan di-recycle,
  /// Akan menjadi sangat lambat setelah menonton beberapa episode.
  void cancel() {
    cancelled = true;
    try {
      unawaited(player.pause());
    } catch (_) {}
  }

  Future<void>? _disposal;

  Future<void> dispose() => _disposal ??= _dispose();

  Future<void> _dispose() async {
    cancelled = true;
    probe?.release();
    try {
      await player.setVolume(0);
    } catch (_) {}
    try {
      await player.stop();
    } catch (_) {}
    try {
      await player.dispose();
    } catch (_) {}
  }
}

class _WatchFeedScreenState extends ConsumerState<WatchFeedScreen>
    with RouteAware, WidgetsBindingObserver {
  static const HomeFeedKey _feedKey = HomeFeedKey('Rekomendasi');

  final PageController _controller = PageController();
  List<Drama> _feed = mockDramas;
  String _cursor = '';
  bool _hasMore = false;
  bool _initialized = false;
  bool _loadingMore = false;
  _FeedMedia? _current;
  _FeedMedia? _next;
  int _index = 0;
  int _loadToken = 0;
  bool _loading = false;
  bool _muted = false;
  bool _scheduledCurrent = false;
  bool _autoplayAllowed = false;
  int? _preloadingToken;
  Future<void> _audioCommands = Future<void>.value();

  /// Halaman pemutaran layar penuh ditekan di atas halaman ini. `active` hanya mencerminkan Tab bawah: halaman pemutaran ditumpuk di atas Tab yang sama
  /// Rute pada Tab, saat ini `didUpdateWidget` tidak akan terpicu, dan alur informasi tidak akan berhenti sendiri.
  bool _playerOpen = false;

  /// Node fokus untuk tombol 'Lihat Semua Episode' di setiap halaman. Setelah beralih halaman, fokus dikembalikan ke halaman ini,
  /// Tombol 'OK' di remote akan bekerja pada drama yang sedang diputar, bukan drama pertama di daftar.
  final Map<int, FocusNode> _actionNodes = <int, FocusNode>{};

  /// Media yang sedang dibuka secara asinkron (open + tunggu frame pertama). Lepaskan segera saat beralih halaman:
  /// Membuka bersifat asinkron, jika tidak dibatalkan secara aktif, saat kembali sudah tidak ada di halaman ini,
  /// tapi suaranya masih keluar — inilah akar masalah 'Drama sebelumnya sudah pindah tapi masih bersuara'.
  _FeedMedia? _pending;

  /// Apakah aplikasi di foreground. Setelah ke background semua 'mulai putar' dicegah:
  /// [didChangeAppLifecycleState] hanya bisa menjeda yang sedang diputar, membuka stream bersifat async—
  /// Memanggil `play()` saat kembali tetap akan menghasilkan suara di latar belakang.
  bool _appResumed = true;

  /// Saat meninggalkan aplikasi, apakah feed ini 'sengaja diputar dengan suara'.
  ///
  /// Hanya pulihkan yang di-pause oleh sistem: jeda manual, penutupan timer, dan yang tidak sedang diputar.
  /// dari status, saat kembali ke depan tidak bisa berbunak sendiri. Streaming dalam perjalanan (belum siap) dianggap 'seharusnya diputar'
  /// Perhitungan -- itu akan melalui pemeriksaan visibilitas [_playCurrent] setelah siap.
  bool _resumeOnForeground = false;

  bool get _feedWantsAudio {
    if (_sleepTimerStopped || !_autoplayAllowed) {
      return false;
    }
    final _FeedMedia? media = _current;
    if (media == null) {
      return _loading;
    }
    return !media.ready || media.player.state.playing;
  }

  /// Setelah pemutaran ditutup otomatis, feed tetap diam hingga pengguna secara eksplisit memutar.
  ///
  /// Saat keluar halaman, `_playerOpen` masih true, [didPopNext] tidak akan memulihkan sendiri; tetapi halaman pemutaran
  /// Setelah kembali, AppShell hanya perlu dibangun ulang (misal: beralih mode fokus input), kode di dalam [build] harus
  /// [_scheduleEnsureCurrent] akan melihat `_current == null` dan membuka ulang stream.
  /// Dibatalkan saat pengguna menyentuh layar / mengganti halaman / ganti batch / masuk kembali ke Tab ini.
  bool _sleepTimerStopped = false;

  /// Apakah informasi suara diizinkan ditampilkan saat ini: Tab ada di latar depan, aplikasi di latar depan, dan tidak ada halaman pemutaran layar penuh menutupinya.
  bool get _canPlay =>
      _appResumed && widget.active && !_playerOpen && !_covered;

  /// apakah ada rute lain (halaman pemutaran / halaman detail...) yang menutupi aliran informasi di atasnya.
  ///
  /// Harus dicatat: hanya melihat `widget.active` (apakah Tab bawah dipilih) tidak cukup—halaman pemutaran
  /// ini adalah rute yang ditumpuk di Tab yang sama, `active` masih true, sehingga `_scheduleEnsureCurrent`
  /// akan langsung membuat jalur lagi setelah kita melepas pemutar, akibatnya **dua instance mpv hidup bersamaan**:
  /// Di tabel thread, mpv/worker, mpv/demux, av:hevc:df*, dan AudioTrack muncul berpasangan,
  /// CPU langsung digandakan.
  bool _covered = false;

  // Saat berpindah halaman, hentukan suara pemutar lama dulu, baru aktifkan suara halaman saat ini.
  Future<void> _queueAudio(Future<void> Function() command) {
    return _audioCommands = _audioCommands.then((_) => command()).catchError(
      (Object error, StackTrace stack) {
        _logFeedFailure(PlayerOpenFailure.exception);
      },
    );
  }

  Future<void> _retire(_FeedMedia? media) =>
      media == null ? Future<void>.value() : _queueAudio(media.dispose);

  bool _ownsAudio(_FeedMedia media) =>
      mounted &&
      _canPlay &&
      _autoplayAllowed &&
      identical(_current, media) &&
      media.ready &&
      _currentDrama()?.id == media.dramaId;

  Future<void> _playCurrent(_FeedMedia media) => _queueAudio(() async {
    if (!_ownsAudio(media)) return;
    await media.player.setVolume(_muted ? 0 : 100);
    if (_ownsAudio(media)) {
      await media.player.play();
    }
  });

  Future<void> _pause(_FeedMedia? media) async {
    await _queueAudio(() async {
      if (media == null) return;
      await media.player.setVolume(0);
      await media.player.pause();
    });
  }

  /// Jika halaman pertama hanya satu halaman, tambahkan satu halaman diam-diam; setelah ditempatkan, tidak akan ditambahkan secara otomatis lagi, biarkan scroll ke bawah memicunya.
  bool _prefetchedExtraPage = false;

  /// Drama yang gagal diurai tidak akan diulang setiap frame untuk menghindari data downgrade membanjiri API; pengguna dapat mencoba ulang secara manual dengan mengetuk layar.
  final Set<String> _failed = <String>{};

  /// Jumlah akumulasi scroll wheel dan penanda halaman di desktop: satu scroll mengganti halaman penuh,
  /// Selama animasi, abaikan input berikutnya untuk menghindari scroll cepat memotong beberapa drama sekaligus.
  double _wheelAccum = 0;
  bool _stepping = false;

  /// Gunakan [defaultTargetPlatform] bukan [Platform.isWindows]: juga dapat ditutupi dalam widget test.
  bool get _isDesktop =>
      defaultTargetPlatform == TargetPlatform.windows ||
      defaultTargetPlatform == TargetPlatform.macOS ||
      defaultTargetPlatform == TargetPlatform.linux;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Desktop: tombol arah untuk beralih halaman penuh. HardwareKeyboard handler sebelum focus chain.
    // PageView tidak akan lagi menganggap ↓ sebagai sepotong kecil scroll.
    HardwareKeyboard.instance.addHandler(_handleKeyEvent);
  }

  @override
  void dispose() {
    routeObserver.unsubscribe(this);
    WidgetsBinding.instance.removeObserver(this);
    for (final FocusNode node in _actionNodes.values) {
      node.dispose();
    }
    _actionNodes.clear();
    HardwareKeyboard.instance.removeHandler(_handleKeyEvent);
    _loadToken++;
    final _FeedMedia? pending = _pending;
    _pending = null;
    pending?.cancel();
    unawaited(_retire(pending));
    unawaited(_retire(_current));
    unawaited(_retire(_next));
    _controller.dispose();
    super.dispose();
  }

  /// Satu putaran roda (sekitar 100 piksel) = satu item; inkremental kecil di touchpad akan terakumulasi baru diaktifkan.
  void _handlePointerSignal(PointerSignalEvent event) {
    if (!_isDesktop || event is! PointerScrollEvent) {
      return;
    }
    _wheelAccum += event.scrollDelta.dy;
    if (_wheelAccum.abs() < 40) {
      return;
    }
    final int direction = _wheelAccum > 0 ? 1 : -1;
    _wheelAccum = 0;
    _stepPage(direction);
  }

  /// Tombol arah untuk pergantian halaman penuh. Di sini tidak dibedakan berdasarkan platform: adanya tombol adalah **kemampuan perangkat**—tanpa keyboard,
  /// Perangkat tanpa remote tidak akan menghasilkan [KeyEvent] sebaliknya remote Android TV, keyboard eksternal
  /// Semua sumber input yang ada, menggunakan whitelist platform hanya akan melewatkan mereka.
  bool _handleKeyEvent(KeyEvent event) {
    if (!widget.active || event is! KeyDownEvent) {
      return false;
    }
    // Saat halaman pemutar dan dialog terbuka, jangan rebut tombol.
    if (ModalRoute.of(context)?.isCurrent == false) {
      return false;
    }
    // Saat kotak input fokus, tombol arah dikembalikan ke kotak input: processor HardwareKeyboard berjalan sebelum rantai fokus,
    // Tanpa halangan, kursor tidak bisa digerakkan kiri-kanan di dalam kotak input.
    if (FocusManager.instance.primaryFocus?.context?.widget is EditableText) {
      return false;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowDown ||
        event.logicalKey == LogicalKeyboardKey.pageDown) {
      _stepPage(1);
      return true;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowUp ||
        event.logicalKey == LogicalKeyboardKey.pageUp) {
      _stepPage(-1);
      return true;
    }
    return false;
  }

  void _stepPage(int direction) {
    if (_stepping || !_controller.hasClients) {
      return;
    }
    final int from = _controller.page?.round() ?? _index;
    final int target = (from + direction).clamp(0, _feed.length - 1);
    if (target == from) {
      return;
    }
    _stepping = true;
    unawaited(
      _controller
          .animateToPage(
            target,
            duration: const Duration(milliseconds: 260),
            curve: Curves.easeOutCubic,
          )
          .whenComplete(() => _stepping = false),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final ModalRoute<dynamic>? route = ModalRoute.of(context);
    if (route is PageRoute) {
      routeObserver.subscribe(this, route);
    }
  }

  /// Berhenti memutari saat ditutupi oleh halaman lain (detail / pencarian / pengaturan...): Flutter tidak akan berhenti hanya karena rute
  /// Jika ditimpa, pemutaran berhenti; jika tidak dijeda secara aktif, suara dan data akan terus berjalan di latar belakang.
  /// Berhenti memutari dan **lepaskan** pemutar saat ditutupi oleh halaman lain (detail / pencarian / pengaturan...).
  ///
  /// Jika hanya di-pause tanpa dilepaskan, aliran ini akan terus menempati satu instance mpv + video.
  /// Jalur tekstur; ditambahkan dengan dua jalur utama/pramuat dari halaman pemutaran, menjadi tiga AudioTrack, tiga ratus megabyte
  /// GL memory, pasti lag setelah beberapa episode.
  @override
  void didPushNext() {
    _covered = true;
    _releaseFeedPlayers();
  }

  /// Saat diminimalkan / kembali ke desktop, hentikan pemutaran segera.
  ///
  /// Sebelumnya hanya menangani "Tertutup halaman lain", saat pengguna menekan remote untuk kembali ke desktop, App hanya masuk ke
  /// paused, player is unaffected, sound will keep playing until process is killed.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Desktop macOS memungkinkan pemutaran/pendengaran drama berlanjut saat dipindahkan ke background atau kehilangan fokus, tidak karena kehilangan fokus atau penyembunyian jendela
    // Pause secara aktif.
    if (defaultTargetPlatform == TargetPlatform.macOS) {
      return;
    }
    // Hanya benar-benar kembali ke foreground baru diperbolehkan mengeluarkan suara: inactive (panggilan masuk / popup sistem / notifikasi) dan
    // paused / hidden dianggap meninggalkan layar depan, saat stream kembali tidak boleh play sendiri. 
    if (state != AppLifecycleState.resumed) {
      // inactive → paused terjadi berurutan: hanya catat saat pertama kali keluar dari foreground, 
      // Kedua kalau sudah dalam keadaan dijeda, jika dicatat lagi akan menjadi 'pengguna sebenarnya tidak sedang memutar'.
      if (_appResumed) {
        _resumeOnForeground = _feedWantsAudio;
      }
      _appResumed = false;
      unawaited(_current?.player.pause());
      return;
    }
    final bool wasResumed = _appResumed;
    final bool shouldResume = _resumeOnForeground;
    _appResumed = true;
    _resumeOnForeground = false;
    if (!wasResumed && shouldResume) {
      _resumeAfterForeground();
    }
  }

  /// Pulihkan pratinjau saat kembali ke aplikasi (hanya dipanggil jika sedang berbunyi sebelum meninggalkan aplikasi).
  ///
  /// Jalur yang sudah siap hanya dijeda ([didChangeAppLifecycleState] tidak mengubah `_current`) , 
  /// tetapi [_scheduleEnsureCurrent] akan langsung kembali jika masih drama yang sama, tanpa memulai pemutaran ulang,
  /// Jadi layar berhenti dalam keadaan jeda. Pemrosesan / streaming yang sedang berlangsung dibiarkan hingga streaming selesai.
  /// [_playCurrent] (memeriksa visibilitas dengan [_ownsAudio]) , di sini hanya bisa mengikuti penjadwalan tunggal,
  /// langsung memanggil [_ensureCurrent] akan melewati pemeriksaan `_loading` duplikat dan membuka jalur kedua.
  void _resumeAfterForeground() {
    if (!_canPlay || _sleepTimerStopped) {
      return;
    }
    final Drama? drama = _currentDrama();
    if (drama == null) {
      return;
    }
    final _FeedMedia? current = _current;
    if (current != null && current.ready && current.dramaId == drama.id) {
      unawaited(_ensureCurrent(drama));
      return;
    }
    _scheduleEnsureCurrent();
  }

  @override
  void didPopNext() {
    _covered = false;
    if (_canPlay && !_sleepTimerStopped && _feed.isNotEmpty) {
      unawaited(_ensureCurrent(_feed[_index.clamp(0, _feed.length - 1)]));
    }
  }

  /// Lepaskan semua pemutar yang dipegang oleh info stream (saat ini / pra-muat / dalam perjalanan).
  ///
  /// Saat halaman tidak terlihat, mereka hanya berisik: mengambil instance mpv dan tekstur output video, CPU tidak bisa turun.
  void _releaseFeedPlayers() {
    final _FeedMedia? current = _current;
    final _FeedMedia? preload = _next;
    final _FeedMedia? pending = _pending;
    _current = null;
    _next = null;
    _pending = null;
    _loadToken++;
    // Putaran dalam transit dari _ensureCurrent akan langsung return di token validation, tidak akan
    // _loading direset; jika tidak direset, setelah kembali ke halaman ini _togglePlay akan terus terblokir olehnya.
    _loading = false;
    pending?.cancel();
    unawaited(current?.dispose());
    unawaited(preload?.dispose());
    unawaited(pending?.dispose());
    if (mounted) {
      setState(() {});
    }
  }

  @override
  void didUpdateWidget(covariant WatchFeedScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active && !oldWidget.active) {
      // Kembali ke Tab ini adalah niat yang jelas dari pengguna, penutupan otomatis yang tersisa berhenti diam-diam di sini.
      _sleepTimerStopped = false;
      final Drama? drama = _currentDrama();
      if (drama != null) {
        _failed.remove(drama.id);
        unawaited(_ensureCurrent(drama));
      }
    } else if (!widget.active && oldWidget.active) {
      // Saat pindah tab: Yang sudah siap hanya dijeda (saat kembali langsung lanjutkan pemutaran), yang lain dilepaskan;
      // Parsing yang sedang berjuga dibatalkan agar tidak memulai pemutaran di background.
      _loadToken++;
      _loading = false;
      final _FeedMedia? pending = _pending;
      _pending = null;
      pending?.cancel();
      unawaited(_retire(pending));
      final _FeedMedia? preload = _next;
      _next = null;
      final _FeedMedia? current = _current;
      if (current?.ready == true) {
        unawaited(_pause(current));
      } else {
        _current = null;
        unawaited(_retire(current));
      }
      unawaited(_retire(preload));
    }
  }

  Drama? _currentDrama() {
    if (_feed.isEmpty) {
      return null;
    }
    return _feed[_index.clamp(0, _feed.length - 1)];
  }

  /// Urutkan drama yang ditonton sebelumnya ke paling depan, jadi masuk langsung ke 'lanjutkan menonton';
  /// Jika titik ingatan tidak ada di halaman ini (konten sudah berubah), putar berdasarkan tanggal hari ini, setidaknya tidak akan dimulai dari awal setiap kali.
  /// Hanya ubah urutan tanpa mengubah konten, kursor pagination masih menunjuk ke halaman berikutnya yang sebenarnya.
  List<Drama> _rotateFeed(List<Drama> items) {
    final int at = items.indexWhere((Drama d) => d.id == feedLastSeriesId);
    final DateTime now = DateTime.now();
    final List<Drama> ordered = resumeFrom(
      items,
      lastIndex: at,
      fallbackSeed: 'feed-${now.year}-${now.month}-${now.day}',
    );
    debugPrint(
      '[watchFeed] n=${ordered.length} resumeAt=$at '
      '${ordered.take(3).map((Drama d) => d.title).join(' / ')}',
    );
    return ordered;
  }

  void _scheduleEnsureCurrent() {
    if (!_canPlay ||
        !_autoplayAllowed ||
        _sleepTimerStopped ||
        _feed.isEmpty ||
        _loading ||
        _scheduledCurrent) {
      return;
    }
    final Drama drama = _currentDrama()!;
    if (_current?.dramaId == drama.id || _failed.contains(drama.id)) {
      return;
    }
    _scheduledCurrent = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduledCurrent = false;
      if (!mounted || !_canPlay || _sleepTimerStopped) {
        return;
      }
      unawaited(_ensureCurrent(drama));
    });
  }

  Future<void> _ensureCurrent(Drama drama) async {
    if (!_canPlay ||
        !_autoplayAllowed ||
        _currentDrama()?.id != drama.id ||
        _failed.contains(drama.id)) {
      return;
    }
    if (_current?.dramaId == drama.id && _current!.ready) {
      unawaited(_playCurrent(_current!));
      if (_next == null) {
        unawaited(_preloadNext());
      }
      return;
    }
    if (_loading && _current?.dramaId == drama.id) return;
    final int token = ++_loadToken;
    _loading = true;
    final _FeedMedia? oldCurrent = _current;
    final _FeedMedia? oldNext = _next;
    _current = null;
    _next = null;
    if (mounted) {
      setState(() {});
    }
    final Future<void> stoppedCurrent = _retire(oldCurrent);
    final Future<void> stoppedNext = _retire(oldNext);
    await stoppedCurrent;
    await stoppedNext;
    if (!mounted || token != _loadToken) return;

    final _FeedMedia? media = await _prepareMedia(drama, token: token);
    if (!mounted || token != _loadToken || !widget.active) {
      if (media != null) await media.dispose();
      return;
    }
    if (media == null) {
      _loading = false;
      _failed.add(drama.id);
      if (mounted) {
        setState(() {});
      }
      return;
    }
    // Pasang controller ke halaman terlebih dahulu, biar Video masuk ke tree dan buat Surface;
    // Sebelum frame pertama selesai, halaman masih ditutupi oleh sampul.
    _current = media;
    _failed.remove(drama.id);
    if (mounted) {
      setState(() {});
    }
    // Pendaftaran parsing dalam transit ke _pending: _openMedia harus menunggu satu frame + 250ms, selama ini
    // Pengguna mungkin sudah beralih ke drama lain / tab, pembatalan dan pelepasan ditangani secara terintegrasi di sini.
    _pending = media;
    final bool ok = await _openMedia(media);
    _pending = null;
    if (!mounted || token != _loadToken || !widget.active) {
      // Hanya bersihkan **putaran ini**: putaran baru mungkin sudah mengganti _current dengan medianya sendiri,
      // Mengosongkan tanpa pikiran akan melepas controller dari putaran tersebut, memicu ulang loading di antarmuka.
      // Akibatnya satu drama dibuka dua pemutar, suaranya tumpang tindih.
      if (identical(_current, media)) {
        _current = null;
      }
      await _retire(media);
      return;
    }
    _loading = false;
    if (!ok) {
      // Seperti di atas: Jangan ubah status putaran baru jika putaran sebelumnya dibatalkan.
      if (identical(_current, media)) {
        _current = null;
        _failed.add(drama.id);
      }
      await _retire(media);
      if (mounted) {
        setState(() {});
      }
      return;
    }
    media.ready = true;
    // Pemutaran dimulai ke _playCurrent: internalnya menggunakan _ownsAudio untuk memeriksa 'masih di halaman ini, masih bisa berbunyi',
    // Putaran yang kedaluwarsa tidak akan memicu sendiri.
    unawaited(_playCurrent(media));
    if (mounted) {
      setState(() {});
    }
    unawaited(_preloadNext());
    // Layar pertama biasanya hanya satu halaman (sekitar delapan drama di halaman pertama saluran rekomendasi), geser dua kali ke bawah akan dianggap tidak ada konten,
    // Di sini diam-diam tambahkan satu halaman setelah yang pertama siap; hanya sekali, setelahnya biarkan di-trigger oleh scroll ke bawah.
    if (!_prefetchedExtraPage && _hasMore) {
      _prefetchedExtraPage = true;
      unawaited(_loadMore());
    }
  }

  Future<void> _preloadNext() async {
    if (!_canPlay ||
        !_autoplayAllowed ||
        _loading ||
        _preloadingToken == _loadToken) {
      return;
    }
    final int nextIndex = _index + 1;
    if (nextIndex < 0 || nextIndex >= _feed.length) {
      if (nextIndex >= _feed.length) {
        unawaited(_loadMore());
      }
      return;
    }
    final Drama next = _feed[nextIndex];
    if (_next?.dramaId == next.id ||
        _current?.dramaId == next.id ||
        _failed.contains(next.id)) {
      return;
    }
    final int token = _loadToken;
    _preloadingToken = token;
    try {
      await _loadPreload(next, token);
    } finally {
      if (_preloadingToken == token) _preloadingToken = null;
    }
  }

  Future<void> _loadPreload(Drama next, int token) async {
    final _FeedMedia? media = await _prepareMedia(
      next,
      role: PlayerRole.preload,
      token: token,
    );
    if (!mounted || token != _loadToken || !widget.active) {
      await media?.dispose();
      return;
    }
    if (media == null) {
      _failed.add(next.id);
      return;
    }
    _next = media;
    if (mounted) {
      setState(() {});
    }
    final bool ok = await _openMedia(media);
    if (!mounted || token != _loadToken || !widget.active) {
      await _retire(media);
      return;
    }
    if (!ok) {
      _next = null;
      _failed.add(next.id);
      await _retire(media);
      if (mounted) {
        setState(() {});
      }
      return;
    }
    media.ready = true;
    if (mounted) {
      setState(() {});
    }
  }

  /// Halaman otomatis: kursor berasal dari halaman sebelumnya, tambahkan rekomendasi baru yang telah dideduplikasi.
  Future<void> _loadMore() async {
    if (_loadingMore || !_hasMore || _cursor.isEmpty) {
      return;
    }
    _loadingMore = true;
    try {
      final HomeFeed next = await ref.read(
        homeFeedProvider(HomeFeedKey('Rekomendasi', _cursor)).future,
      );
      if (!mounted) {
        return;
      }
      final Set<String> known = _feed.map((Drama d) => d.id).toSet();
      final List<Drama> more = next.items
          .where((Drama d) => !known.contains(d.id))
          .toList(growable: false);
      if (more.isEmpty && next.cursor == _cursor) {
        _hasMore = false;
        return;
      }
      setState(() {
        _feed = <Drama>[..._feed, ...more];
        _cursor = next.cursor;
        _hasMore = next.hasMore;
      });
    } catch (_) {
      // Gagal halaman berikutnya tidak mempengaruhi konten yang sudah dimuat, geser lagi untuk memicu kembali.
    } finally {
      _loadingMore = false;
    }
  }

  Future<_FeedMedia?> _prepareMedia(
    Drama drama, {
    PlayerRole role = PlayerRole.main,
    int? token,
  }) async {
    Player? player;
    PlayerProbe? probe;
    try {
      final repo = ref.read(playbackRepositoryProvider);
      final List<EpisodeInfo> episodes = await repo.episodes(drama.id);
      // Mengambil aliran adalah permintaan jaringan, beberapa detik adalah hal biasa; saat kembali, pengguna mungkin sudah beralih ke drama lain.
      // Jika tidak dihentikan di sini, nanti masih akan membuat pemutar, buka stream, mulai putar, suaranya akan tumpang tindih.
      if (token != null && token != _loadToken) {
        return null;
      }
      if (episodes.isEmpty) {
        _logFeedFailure(PlayerOpenFailure.noStream);
        return null;
      }
      final EpisodeInfo first = episodes.firstWhere(
        (EpisodeInfo item) => item.playable,
        orElse: () => episodes.first,
      );
      // Tonton santai berjalan di latar depan: pemulihan playback tetap berjalan, stream buruk masih punya kesempatan pindah ke codec yang bisa didekode.
      final PlaybackBundle bundle = await repo.resolveForPlayback(first.id);
      if (token != null && token != _loadToken) {
        return null;
      }
      final StreamInfo? stream = bundle.decodablePreferred ??
          bundle.preferred ??
          (bundle.streams.isEmpty ? null : bundle.streams.first);
      if (stream == null || stream.url.isEmpty) {
        _logFeedFailure(PlayerOpenFailure.noStream);
        return null;
      }
      final PlayerBundle created = widget.environment.createPlayer(
        videoOutputConfiguration(defaultVideoOutputMode()),
        entry: PlayerEntry.watchFeed,
        role: role,
      );
      player = created.player;
      probe = created.probe;
      return _FeedMedia(
        dramaId: drama.id,
        player: created.player,
        controller: created.controller,
        bundle: bundle,
        stream: stream,
        episodeCount: episodes.length,
        probe: created.probe,
      );
    } catch (_) {
      _logFeedFailure(PlayerOpenFailure.exception);
      probe?.release();
      try {
        await player?.dispose();
      } catch (_) {}
      return null;
    }
  }

  /// kategori tetap untuk kegagalan pembukaan stream nonton drama; teks error asli tidak masuk ke log.
  void _logFeedFailure(PlayerOpenFailure failure) {
    widget.environment.diagnosticSink?.record(
      'feed_open_failure',
      <String, Object>{'failure': failure},
    );
  }

  bool _isAttached(_FeedMedia media) =>
      mounted && (identical(_current, media) || identical(_next, media));

  Future<bool> _openMedia(_FeedMedia media) async {
    try {
      // Halaman sudah ada Video/Surface sebelum open; macOS tidak menunggu di background tanpa VSync.
      if (defaultTargetPlatform == TargetPlatform.macOS) {
        await WidgetsBinding.instance.endOfFrame.timeout(
          const Duration(milliseconds: 100),
          onTimeout: () {},
        );
      } else {
        await WidgetsBinding.instance.endOfFrame;
      }
      await Future<void>.delayed(const Duration(milliseconds: 250));
      // Dalam 250ms ini, pengguna mungkin sudah beralih halaman, jadi jika sudah tidak berlaku jangan buka stream lagi.
      if (media.cancelled || !_isAttached(media)) return false;
      if (media.bundle.hasKey) {
        await (media.player.platform as dynamic).setProperty(
          'demuxer-lavf-o',
          'decryption_key=${media.bundle.contentKeyHex}',
        );
      }
      await (media.player.platform as dynamic).setProperty(
        'user-agent',
        kCdnUserAgent,
      );
      await media.player.setVolume(0);
      if (!_isAttached(media)) return false;
      await media.player.open(Media(media.stream.url), play: false);
      // saat dibuka lalu diganti: hentikan sekarang, jangan biarkan terus streaming di background.
      if (media.cancelled) {
        try {
          await media.player.stop();
        } catch (_) {}
        return false;
      }
      bool rendered = true;
      await media.controller?.waitUntilFirstFrameRendered.timeout(
        const Duration(seconds: 6),
        onTimeout: () {
          rendered = false;
        },
      );
      if (!rendered) {
        media.probe?.note('player_open_failure', <String, Object>{
          'failure': PlayerOpenFailure.firstFrame,
        });
        return false;
      }
      // Tunggu frame pertama maks 6 detik, saat dipindahkan juga tidak bisa mulai putar.
      if (media.cancelled) {
        return false;
      }
      media.probe?.note('player_opened', <String, Object>{
        'autoplay': identical(_current, media) && _canPlay,
        'encrypted': media.bundle.hasKey,
      });
      return true;
    } catch (_) {
      media.probe?.note('player_open_failure', <String, Object>{
        'failure': PlayerOpenFailure.exception,
      });
      return false;
    }
  }

  void _onPageChanged(int index) {
    // Pengguna beralih ke drama berikutnya: timer tutup yang tersisa dihentikan di sini.
    _sleepTimerStopped = false;
    setState(() => _index = index);
    // Batalkan dulu yang sedang dibuka secara async: saat kembali, sudah tidak lagi di halaman saat ini.
    // Hanya tandai + matikan suara, pelepasan diberikan kepada owner-nya sendiri, hindari dispose berulang.
    final _FeedMedia? pending = _pending;
    _pending = null;
    pending?.cancel();
    // Sinkronkan hentikan sebelumnya: hanya mengandalkan dispose terkadang terlambat, suara akan tersambung ke berikutnya
    // Setelah dimulainya masih terdengar (terutama di bagian pertama).
    final _FeedMedia? outgoing = _current;
    if (outgoing != null &&
        index >= 0 &&
        index < _feed.length &&
        outgoing.dramaId != _feed[index].id) {
      unawaited(outgoing.player.pause());
    }
    // Setelah beralih halaman, fokus diberikan ke 'tonton semua' di halaman ini, tombol 'OK' remote TV akan jatuh ke
    // pada drama yang sedang diputar (jika tidak, akan selalu menunjuk ke halaman awal).
    _actionNodes[index]?.requestFocus();
    if (index >= 0 && index < _feed.length) {
      // Ingat di mana berhenti di drama tertentu, saat masuk ke stream ini lanjutkan dari drama berikutnya.
      unawaited(saveFeedLastSeriesId(_feed[index].id));
    }
    if (!widget.active) {
      return;
    }
    // Mendekati akhir daftar, ambil halaman rekomendasi berikutnya secara otomatis untuk membuat infinite scroll.
    if (index >= _feed.length - 2) {
      unawaited(_loadMore());
    }
    final Drama drama = _feed[index];
    final _FeedMedia? promoted = _next;
    if (promoted != null &&
        promoted.dramaId == drama.id &&
        promoted.ready) {
      final _FeedMedia? old = _current;
      // Jika video yang sama sudah diputar, jangan mulai ulang agar tidak ada suara ganda.
      if (identical(old, promoted)) {
        return;
      }
      // Jalur lama matikan suara dulu, lalu daur ulang secara asinkron; jika tidak di-pause dulu, dispose belum selesai,
      // Drama baru telah tayang, dalam dua detik menjadi stereo overlay.
      if (old != null) {
        unawaited(old.player.pause());
      }
      _current = promoted;
      _next = null;
      _loadToken++;
      _loading = false;
      promoted.probe?.setRole(PlayerRole.main);
      if (mounted) {
        setState(() {});
      }
      unawaited(_retire(old));
      unawaited(_playCurrent(promoted));
      unawaited(_preloadNext());
      return;
    }
    // Muat ulang drama yang sebelumnya gagal dimuat, coba lagi saat pengguna membuka halaman ini.
    _failed.remove(drama.id);
    unawaited(_ensureCurrent(drama));
  }

  void _togglePlay(Drama drama) {
    if (!_canPlay || _currentDrama()?.id != drama.id) return;
    // Pengguna mengetuk layar: timer tutup yang tersisa dihentikan di sini.
    _sleepTimerStopped = false;
    final _FeedMedia? media = _current;
    if (media?.ready != true) {
      if (!_loading && _autoplayAllowed) {
        // Izinkan mencoba lagi drama yang gagal saat diklik manual.
        _failed.remove(drama.id);
        unawaited(_ensureCurrent(drama));
      }
      return;
    }
    final _FeedMedia ready = media!;
    unawaited(_queueAudio(() async {
      if (!_ownsAudio(ready)) return;
      if (ready.player.state.playing) {
        await ready.player.pause();
      } else {
        await ready.player.setVolume(_muted ? 0 : 100);
        if (_ownsAudio(ready)) await ready.player.play();
      }
    }));
  }

  Future<void> _openFull(Drama drama) async {
    if (!_canPlay || _currentDrama()?.id != drama.id) {
      return;
    }
    // Drama.episodes dari feed asli sering 0; gunakan jumlah episode yang sudah di-parse untuk melengkapi,
    // Kalau tidak, openPlayer akan memblokirnya secara langsung karena belum dimulai.
    final int count = _current?.episodeCount ?? drama.episodes;
    final Drama target = count > 0 && count != drama.episodes
        ? _withEpisodeCount(drama, count)
        : drama;
    // Saat halaman pemutar menutupi halaman ini, alur informasi tidak mengeluarkan suara: pratinjau mungkin masih mem-parsing / membuka stream,
    // Hanya saat di pause pada saat klik tidak dapat mencegah pemutaran otomatis yang segera terjadi.
    _playerOpen = true;
    // Pengguna masuk ke halaman pemutaran: timer tutup yang tersisa dihentikan di sini.
    _sleepTimerStopped = false;
    await _pause(_current);
    if (!mounted || !widget.active) {
      _playerOpen = false;
      return;
    }
    final bool closedBySleepTimer = await openPlayer(
      context,
      target,
      assumePlayable: true,
      environment: widget.environment,
    );
    _playerOpen = false;
    if (closedBySleepTimer) {
      // Keluar secara terjadwal dengan informasi tidak dipulihkan: jika tidak, pesan 'Pemutaran dihentikan' masih terdengar.
      // Setelah kembali, pembangunan ulang AppShell apa pun (seperti pergantian mode fokus) tidak bisa mengangkatnya kembali,
      // Sampai pengguna memutar secara aktif.
      _sleepTimerStopped = true;
      return;
    }
    if (!mounted || !widget.active) {
      return;
    }
    // Gunakan path pemulihan normal: jika sudah siap langsung mainkan dan tambahkan preload; preview di halaman pemutaran
    // Jika dibuka dalam proses (atau di-recycle), akan diambil kembali oleh ini.
    final Drama? current = _currentDrama();
    if (current == null) {
      return;
    }
    _failed.remove(current.id);
    unawaited(_ensureCurrent(current));
  }

  Drama _withEpisodeCount(Drama drama, int count) {
    return Drama(
      id: drama.id,
      title: drama.title,
      kind: drama.kind,
      category: drama.category,
      tags: drama.tags,
      episodes: count,
      rating: drama.rating,
      viewers: drama.viewers,
      description: drama.description,
      coverColors: drama.coverColors,
      coverUrl: drama.coverUrl,
      episodeTitles: drama.episodeTitles,
      badge: drama.badge,
    );
  }

  void _toggleMute() {
    setState(() => _muted = !_muted);
    final _FeedMedia? media = _current;
    if (media == null) return;
    unawaited(_queueAudio(() async {
      if (_ownsAudio(media)) await media.player.setVolume(_muted ? 0 : 100);
    }));
  }

  void _shuffle() {
    // Pengguna secara aktif mengganti batch: timer tutup yang tersisa dihentikan di sini.
    _sleepTimerStopped = false;
    _loadToken++;
    _loading = false;
    final _FeedMedia? oldCurrent = _current;
    final _FeedMedia? oldNext = _next;
    _current = null;
    _next = null;
    _failed.clear();
    _initialized = false;
    _feed = mockDramas;
    _cursor = '';
    _hasMore = false;
    _loadingMore = false;
    _prefetchedExtraPage = false;
    unawaited(_retire(oldCurrent));
    unawaited(_retire(oldNext));
    _index = 0;
    ref.invalidate(homeFeedProvider(_feedKey));
    if (_controller.hasClients) {
      _controller.jumpToPage(0);
    }
    if (mounted) {
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<AsyncValue<HomeFeed>>(homeFeedProvider(_feedKey), (
      AsyncValue<HomeFeed>? previous,
      AsyncValue<HomeFeed> next,
    ) {
      final List<Drama>? before = previous?.value?.items;
      final List<Drama>? after = next.value?.items;
      if (before != after) {
        _loadToken++;
        _loading = false;
        final _FeedMedia? oldCurrent = _current;
        final _FeedMedia? oldNext = _next;
        _current = null;
        _next = null;
        _failed.clear();
        _initialized = false;
        _feed = mockDramas;
        _cursor = '';
        _hasMore = false;
        _loadingMore = false;
        _prefetchedExtraPage = false;
        unawaited(_retire(oldCurrent));
        unawaited(_retire(oldNext));
      }
    });

    final AsyncValue<HomeFeed> feedAsync = ref.watch(
      homeFeedProvider(_feedKey),
    );
    final HomeFeed? first = feedAsync.value;
    if (!_initialized && first != null) {
      _initialized = true;
      _feed = first.items.isEmpty ? mockDramas : _rotateFeed(first.items);
      _cursor = first.items.isEmpty ? '' : first.cursor;
      _hasMore = first.items.isEmpty ? false : first.hasMore;
    }
    // ID data mock downgrade tidak valid untuk SDK asli, hanya menampilkan cover, tidak di-parse otomatis.
    _autoplayAllowed = first != null && !first.isFallback;
    final int total = _feed.length;
    if (total == 0) {
      return const ColoredBox(
        color: AppTokens.playerBackground,
        child: Center(
          child: Text('Belum ada rekomendasi', style: TextStyle(color: Colors.white70)),
        ),
      );
    }
    _scheduleEnsureCurrent();

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.light,
        statusBarBrightness: Brightness.dark,
        systemNavigationBarColor: AppTokens.playerBackground,
        systemNavigationBarIconBrightness: Brightness.light,
      ),
      child: ColoredBox(
        color: AppTokens.playerBackground,
        child: Stack(
          fit: StackFit.expand,
          children: <Widget>[
            // Di desktop, [_handlePointerSignal] mengambil alih roda mouse: beralih halaman penuh,
            // Jadi nonaktifkan gulir kontinu untuk menghindari scroll roda menggulir sekaligus mengganti halaman.
            Listener(
              onPointerSignal: _handlePointerSignal,
              child: PageView.builder(
                controller: _controller,
                scrollDirection: Axis.vertical,
                physics:
                    _isDesktop ? const NeverScrollableScrollPhysics() : null,
                itemCount: total,
                onPageChanged: _onPageChanged,
                itemBuilder: (BuildContext context, int page) {
                  final Drama drama = _feed[page];
                  // Hanya drama saat ini yang memiliki Video di halaman ini; drama berikutnya dipanaskan di luar layar,
                  // Hindari waktu tunggu frame pertama saat PageView belum membangun halaman tetangga.
                  final _FeedMedia? media = _current?.dramaId == drama.id
                      ? _current
                      : (_next?.dramaId == drama.id ? _next : null);
                  return WatchFeedPage(
                    drama: drama,
                    episodeCount: media?.episodeCount ?? drama.episodes,
                    player: media?.player,
                    controller: media?.controller,
                    ready: media?.ready ?? false,
                    isLast: page == total - 1,
                    onTogglePlay: () => _togglePlay(drama),
                    onOpenFull: () => _openFull(drama),
                    actionFocusNode:
                        _actionNodes.putIfAbsent(page, () => FocusNode()),
                  );
                },
              ),
            ),
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: SafeArea(
                bottom: false,
                child: SizedBox(
                  height: 44,
                  child: Stack(
                    children: <Widget>[
                      const Center(
                        child: Text(
                          'Rekomendasi',
                          style: TextStyle(
                            fontSize: 18,
                            height: 1.2,
                            fontWeight: FontWeight.w800,
                            color: Colors.white,
                          ),
                        ),
                      ),
                      Positioned(
                        right: 4,
                        top: 0,
                        bottom: 0,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            IconButton(
                              tooltip: _muted ? 'Suarakan' : 'Bisukan',
                              onPressed: _toggleMute,
                              icon: Icon(
                                _muted
                                    ? Icons.volume_off_rounded
                                    : Icons.volume_up_rounded,
                                size: 21,
                                color: Colors.white,
                              ),
                            ),
                            IconButton(
                              tooltip: 'Ganti Batch',
                              onPressed: _shuffle,
                              icon: const Icon(
                                Icons.refresh_rounded,
                                size: 22,
                                color: Colors.white,
                              ),
                            ),
                          ],
                        ),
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
