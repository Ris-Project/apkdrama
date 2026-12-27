import 'dart:async';

import 'package:flutter/foundation.dart';

import 'cast_media.dart';
import 'cast_proxy.dart';
import 'cast_queue.dart';
import 'dlna_control.dart';
import 'dlna_device.dart';

part 'cast_controller_poll.dart';

/// Status sesi screen casting.
enum CastPhase {
  /// Tidak dalam mode screen casting.
  idle,

  /// Sedang mengurai episode ini, memulai forwarding lokal, dan memulai tayangan di TV.
  connecting,

  /// TV sedang memutar / jeda.
  casting,

  /// Episode terakhir atau saat ini selesai diputar, dan tidak lanjut otomatis.
  ended,

  /// Gagal memulai atau mengontrol.
  error,
}

/// Satu sesi screen casting: forward lokal + kontrol DLNA + polling status perangkat + auto maraton.
///
/// UI hanya mendengarkan objek ini; saat halaman dimusnahkan wajib memanggil [dispose], ia menghentikan di perangkat
/// Memutar dan menutup port forward lokal.
class CastController extends ChangeNotifier {
  CastController({
    CastProxyServer? proxy,
    CastTransport Function(DlnaDevice device)? transportFactory,
    this.pollInterval = const Duration(seconds: 1),
  })  : _proxy = proxy ?? CastProxyServer(),
        _transportFactory = transportFactory ?? defaultCastTransport;

  final CastProxyServer _proxy;
  final CastTransport Function(DlnaDevice device) _transportFactory;
  final Duration pollInterval;

  DlnaDevice? _device;
  CastQueue? _queue;
  CastTransport? _transport;
  CastPhase _phase = CastPhase.idle;
  String _title = '';
  String _errorMessage = '';
  String _userAgent = '';
  bool _playing = false;
  bool _played = false;
  bool _busy = false;
  int _episode = 1;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  Timer? _pollTimer;
  int _ticks = 0;
  int _failures = 0;

  /// Proteksi re-entransi polling: saat perangkat macet, satu polling bisa berlangsung puluhan detik, tidak boleh menambah polling baru setiap detik.
  bool _polling = false;

  /// Jumlah putaran kesalahan pengambilan dari sumber asli yang berurutan: putus singkat yang hanya terjadi sekali tidak akan mengganggu pengguna.
  int _upstreamErrorTicks = 0;

  /// Pemutaran berjalan yang dihentikan: selama beberapa detik menunggu respon perangkat, tidak menerima sesi pemutaran baru,
  /// Pemanggilan berulang [stop] akan menggunakan Future yang sama.
  Future<({int episode, Duration position})>? _stopping;

  /// Episode ini telah selesai dip di perangkat (berbeda dengan 'dihentikan di tengah jalan').
  bool _completedEpisode = false;

  /// Urutan pemulaiian: setelah ganti episode / berhenti, hasil asinkron episode lama dibuang semua.
  int _generation = 0;
  bool _disposed = false;

  DlnaDevice? get device => _device;
  CastPhase get phase => _phase;
  String get title => _title;
  String get errorMessage => _errorMessage;
  bool get playing => _playing;
  bool get busy => _busy;
  int get episode => _episode;
  Duration get position => _position;
  Duration get duration => _duration;
  bool get disposed => _disposed;
  bool get isCasting =>
      _phase == CastPhase.connecting || _phase == CastPhase.casting;

  bool get canSeek =>
      _phase == CastPhase.casting && !_busy && _duration > Duration.zero;

  /// Pintu pergantian episode hanya valid saat perangkat sedang memutar (atau sudah berhenti di episode ini): Sesi berakhir setelah dihentikan.
  bool get _episodeControlsLive =>
      _queue != null && !_busy && (_phase == CastPhase.casting || _phase == CastPhase.ended);

  bool get canPrevious => _episodeControlsLive && _episode > 1;

  bool get canNext => _episodeControlsLive && _episode < _queue!.episodeCount;

  /// Sambungkan ke [device] dan mulai memutar dari [startAt] pada episode [episode].
  ///
  /// Gagal tidak melempar exception, status jatuh ke [CastPhase.error], lihat alasan di [errorMessage].
  Future<void> start({
    required DlnaDevice device,
    required CastQueue queue,
    required int episode,
    required String userAgent,
    Duration startAt = Duration.zero,
    Duration duration = Duration.zero,
  }) async {
    await _reset();
    _device = device;
    _queue = queue;
    _userAgent = userAgent;
    await playEpisode(episode, position: startAt, duration: duration);
  }

  /// Putar episode [episode] di TV (mengganti episode akan mengganti aliran terusan lokal dan menyetel ulang ke TV).
  ///
  /// Ada banyak await dalam satu proses pemutaran, setiap langkah kembali mungkin sudah di [stop] / [dispose]
  /// dibatalkan (nomor urut startup berubah). Setelah dibatalkan langsung kembali, tidak menyentuh resource bersama: proxy sudah
  /// Penyedia layanan dimatikan, baik masih di dalam `start()` dan tanggung jawab penutupan diambil oleh sesi validasinya sendiri.
  Future<void> playEpisode(
    int episode, {
    Duration position = Duration.zero,
    Duration? duration,
    bool fresh = false,
  }) async {
    final CastQueue? queue = _queue;
    final DlnaDevice? device = _device;
    if (queue == null || device == null || _busy) {
      return;
    }
    final int generation = ++_generation;
    _beginEpisode(episode, position, duration ?? Duration.zero, queue.title(episode));
    try {
      final CastMedia? media = await queue.load(episode, fresh: fresh);
      if (_stale(generation)) {
        return;
      }
      if (media == null) {
        throw StateError('Episode ini tidak punya stream video yang bisa di-cast');
      }
      if (_duration == Duration.zero) {
        _duration = media.duration;
      }
      final String url = await _proxy.start(
        media: media,
        userAgent: _userAgent,
        towardHost: device.avTransportUrl.host,
      );
      if (_stale(generation)) {
        return;
      }
      // Pergantian episode / retry menggunakan satu kontrol baru: yang lama harus ditutup, jika tidak setiap kontrol akan mengambil satu koneksi
      // Pool koneksi perangkat, setiap episode yang diputar akan mengurangi satu.
      _transport?.close();
      final CastTransport transport = _transportFactory(device);
      _transport = transport;
      await _launchOnDevice(transport, url, media.mime, position, generation);
      if (_stale(generation)) {
        return;
      }
      _busy = false;
      _phase = CastPhase.casting;
      _startPolling();
      _notify();
    } catch (error) {
      if (_stale(generation)) {
        return;
      }
      _fail(error);
    }
  }

  Future<void> next() => canNext ? playEpisode(_episode + 1) : Future<void>.value();

  Future<void> previous() =>
      canPrevious ? playEpisode(_episode - 1) : Future<void>.value();

  /// Setelah gagal, coba ulang di tempat: parsing ulang paksa, kalau tidak akan tetap dapat alamat yang kedaluwarsa.
  Future<void> retry() => _phase == CastPhase.error
      ? playEpisode(_episode, position: _position, fresh: true)
      : Future<void>.value();

  /// Gagal terus kembali sumber saat memutar (biasanya karena alamat kedaluwarsa): simpan kemajuan, dapatkan alamat baru, dan lanjutkan pemutaran.
  bool get canReload =>
      _phase == CastPhase.casting && _errorMessage.isNotEmpty && !_busy;

  Future<void> reload() => canReload
      ? playEpisode(_episode, position: _position, fresh: true)
      : Future<void>.value();

  Future<void> pause() => _send((CastTransport t) => t.pause());

  /// Setelah selesai diputar diklik lagi: jika episode sudah selesai, mulai dari awal; jika dihentikan di tengah (misalnya melalui remote TV
  /// Jika dihentikan, atau sumber terputus, lanjutkan pemutaran dari posisi berhenti dengan mengambil alamat baru.
  Future<void> resume() async {
    if (_phase == CastPhase.ended && !_busy) {
      await playEpisode(
        _episode,
        position: _completedEpisode ? Duration.zero : _position,
        fresh: true,
      );
      return;
    }
    await _send((CastTransport t) => t.play());
  }

  Future<void> seek(Duration target) async {
    if (!canSeek) {
      return;
    }
    _position = target;
    _notify();
    await _send((CastTransport t) => t.seek(target));
  }

  /// Berhenti screen casting, kembali ke episode dan posisi terakhir yang ditonton di perangkat (host dapat melanjutkan pemutaran lokal berdasarkan ini).
  ///
  /// Saat masuk, batalkan perintah pemutaran, polling, dan kontrol yang sedang berjalan, dan beku sesi (ganti episode / coba lagi /
  /// Setelah tidak merespons reload: dalam beberapa detik menunggu respons perangkat, jika episode baru dimulai,
  /// dari pembersihan akan menutup proxy dan kontrol sesi baru baru. Selama alamat telah dikirim ke perangkat, harus dikirim
  /// Stop——termasuk beberapa detik saat masih terkoneksi, jika tidak setelah proxy dimatikan perangkat masih tetap dalam status main, menatap
  /// Alamat yang sudah terputus. Pemanggilan berulang menggunakan penghentian yang sama.
  Future<({int episode, Duration position})> stop() {
    return _stopping ??= _stop().whenComplete(() => _stopping = null);
  }

  Future<({int episode, Duration position})> _stop() async {
    ++_generation;
    _pollTimer?.cancel();
    final CastTransport? transport = _transport;
    final bool wasPlaying =
        _phase == CastPhase.casting || _phase == CastPhase.ended;
    _busy = true;
    _phase = CastPhase.idle;
    _notify();
    if (transport != null) {
      if (wasPlaying) {
        try {
          _position = await transport.position() ?? _position;
        } catch (_) {
          // Perangkat sudah offline: gunakan posisi terakhir dari polling.
        }
      }
      try {
        await transport.stop();
      } catch (_) {
        // gagal stop tidak mempengaruhi cleanup lokal.
      }
    }
    await _reset();
    _notify();
    return (episode: _episode, position: _position);
  }

  void _notify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    ++_generation;
    _pollTimer?.cancel();
    final CastTransport? transport = _transport;
    _transport = null;
    if (transport != null) {
      // Menutup halaman = menghentikan pemutaran di perangkat (saat error, perangkat sering masih memutar, juga harus dihentikan). Harus menunggu semua permintaan berhenti dikirim sebelum menutup klien, atau perintah akan terputus.
      unawaited(
        transport.stop().catchError((Object _) {}).whenComplete(transport.close),
      );
    } else {
      transport?.close();
    }
    unawaited(_proxy.stop());
    super.dispose();
  }
}
