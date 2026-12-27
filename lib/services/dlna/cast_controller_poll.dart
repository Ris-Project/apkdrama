part of 'cast_controller.dart';

/// Bagian dalam sesi yang berurusan dengan status perangkat: polling, timing Seek setelah start, penilaian selesai,
/// Penanganan kegagalan perintah kontrol.
///
/// Setiap metode di sini memvalidasi "sesi masih milikku" setelah await: satu polling / start
/// Bisa menggantung beberapa detik pada respons perangkat, selama itu pengguna mungkin sudah mengakhiri casting, ganti episode atau keluar halaman,
/// Hasil yang datang terlambat tidak bo lagi menggerakkan perangkat atau mengubah status.
extension on CastController {
  /// Kontrol pemutaran di panel: jika gagal (perangkat menolak / timeout), semua berakhir ke status error.
/// Util kecil di dalam sesi: masuk keadaan tersambung, membereskan resource lokal.
  /// Masuk ke 'Menghubungkan': reset status episode ini dan biarkan panel diperbarui secara otomatis.
  void _beginEpisode(int episode, Duration position, Duration duration, String title) {
    _pollTimer?.cancel();
    _busy = true;
    _played = false;
    _playing = false;
    _episode = episode;
    _position = position;
    _duration = duration;
    _title = title;
    _phase = CastPhase.connecting;
    _errorMessage = '';
    _upstreamErrorTicks = 0;
    _notify();
  }

  Future<void> _reset() async {
    ++_generation;
    _pollTimer?.cancel();
    _pollTimer = null;
    final CastTransport? transport = _transport;
    _transport = null;
    transport?.close();
    _busy = false;
    _playing = false;
    await _proxy.stop();
  }

  /// Berikan alamat ke perangkat dan mulai pemutaran; setiap langkah kembali pastikan tidak dibatalkan - setelah dihentikan perangkat
  /// proxy yang bersangkutan sudah dimatikan, tidak bisa memulai pemutaran atau melompat lagi.
  Future<void> _launchOnDevice(
    CastTransport transport,
    String url,
    String mime,
    Duration position,
    int generation,
  ) async {
    await transport.setAvTransportUri(uri: url, title: _title, mime: mime);
    if (_stale(generation)) {
      return;
    }
    await transport.play();
    if (_stale(generation) || position <= Duration.zero) {
      return;
    }
    await _seekWhenPlaying(transport, position, generation);
  }

  /// Kirim instruksi kontrol. Gagal hanya dihitung jika 'instruksi ini masih dalam sesi saat ini': setelah berpindah episode.
  /// Gagal hanya pada jeda / geser episode sebelumnya, itu diperkirakan, jadi episode baru tidak boleh dianggap error.
  Future<void> _send(Future<void> Function(CastTransport transport) command) async {
    if (_phase != CastPhase.casting || _busy) {
      return;
    }
    final CastTransport? transport = _transport;
    if (transport == null) {
      return;
    }
    final int generation = _generation;
    try {
      await command(transport);
    } catch (error) {
      if (_current(generation, transport)) {
        _fail(error);
      }
    }
  }

  /// Sesi ini masih valid, dan [transport] masih merupakan kontrol yang sedang digunakan.
  bool _current(int generation, CastTransport transport) =>
      !_stale(generation) && identical(_transport, transport);

  bool _stale(int generation) => _disposed || generation != _generation;

  void _startPolling() {
    if (_disposed) {
      return;
    }
    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(pollInterval, (_) => unawaited(_poll()));
  }

  void _fail(Object error) {
    _pollTimer?.cancel();
    _busy = false;
    _phase = CastPhase.error;
    _errorMessage = describeCastError(error);
    unawaited(_proxy.stop());
    _notify();
  }

  /// Saat TV baru mulai diputar, dalam kondisi transisi: permintaan Seek pada beberapa perangkat akan diabaikan:
  /// Tunggu hingga melaporkan PLAYING, maksimal tunggu 10 detik.
  Future<void> _seekWhenPlaying(
    CastTransport transport,
    Duration target,
    int generation,
  ) async {
    for (int i = 0; i < 20; i++) {
      try {
        if (await transport.transportState() == 'PLAYING') {
          if (_current(generation, transport)) {
            await transport.seek(target);
          }
          return;
        }
      } catch (_) {
        // Tidak ketemu status lanjutkan tunggu putaran berikutnya.
      }
      if (_stale(generation)) {
        return;
      }
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
  }

  Future<void> _poll() async {
    final CastTransport? transport = _transport;
    if (transport == null || _busy || _polling || _phase != CastPhase.casting) {
      return;
    }
    final int generation = _generation;
    // Dihentikan / pergantian episode selama kueri: hasil ini dibatalkan seluruhnya (pembatalan timer tidak bisa mencegah yang sudah
    // (pada putaran yang menunggu respons perangkat).
    bool live() =>
        _current(generation, transport) && !_busy && _phase == CastPhase.casting;
    _polling = true;
    final String state;
    try {
      state = await transport.transportState();
      if (!live()) {
        return;
      }
      final Duration? reported = await transport.position();
      if (!live()) {
        return;
      }
      if (reported != null) {
        _position = reported;
      }
    } catch (_) {
      // Kegagalan sporadis (device sibuk, jaringan fluktuatif) tidak dianggap disconnect; baru notifikasi setelah gagalan beruntun.
      if (live() && ++_failures == 3) {
        _errorMessage = 'Koneksi ke TV terputus, pastikan TV menyala dan berada di Wi-Fi yang sama';
        _notify();
      }
      return;
    } finally {
      _polling = false;
    }
    _failures = 0;
    // Saat perangkat menggeser progress, akan memutus koneksi sekali, sumber melihatnya sebagai disconnect singkat:
    // Hanya setelah dua putaran berturut-turut error baru ditampilkan 'Alamat sudah kedaluwarsa'.
    _upstreamErrorTicks = _proxy.lastError == null ? 0 : _upstreamErrorTicks + 1;
    _errorMessage = _proxy.lastError != null && _upstreamErrorTicks >= 2
        ? _proxy.lastError!
        : '';
    _applyState(state);
    _notify();
  }

  /// Jika progres melewati durasi episode ini juga dianggap selesai: beberapa perangkat tidak melaporkan 'berhenti' (akan memutar ulang
  /// TV, uji penerima), hanya mengandalkan status akan membuat episode berikutnya tidak terhubung. Beri sisa 1 detik,
  /// Mencegah durasi yang diberikan server sedikit lebih pendek dari yang sebenarnya sehingga bagian akhir terpotong.
  void _applyState(String state) {
    final bool pastEnd = _duration > Duration.zero &&
        _position >= _duration + const Duration(seconds: 1);
    switch (state) {
      case 'PLAYING' when pastEnd:
        _played = true;
        _onEpisodeStopped();
      case 'PLAYING':
      case 'PAUSED_PLAYBACK':
        _played = true;
        _playing = state == 'PLAYING';
        if (++_ticks % 5 == 0) {
          _report(completed: false);
        }
      case 'STOPPED' when _played:
        _onEpisodeStopped();
      default:
        break;
    }
  }

  void _onEpisodeStopped() {
    final CastQueue queue = _queue!;
    _played = false;
    _playing = false;
    final bool ended = _duration > Duration.zero &&
        _position >= _duration - const Duration(seconds: 8);
    _report(completed: ended);
    _completedEpisode = ended;
    if (ended) {
      _position = _duration;
    }
    if (ended && queue.autoAdvance && _episode < queue.episodeCount) {
      unawaited(playEpisode(_episode + 1));
      return;
    }
    // Berhenti sebelum selesai diputar, dan sumber di sisi mesin terus melaporkan error: alamat tidak valid memutus aliran perangkat,
    // Bukan pengguna yang menekan tombol stop di perangkat. Ubah ke status error—pertahankan posisi saat ini, panel beri 'coba lagi'
    // (ambil alamat ulang untuk melanjutkan pemutaran).
    if (!ended && _upstreamErrorTicks >= 2 && _proxy.lastError != null) {
      _fail(StateError(_proxy.lastError!));
      return;
    }
    _phase = CastPhase.ended;
  }

  void _report({required bool completed}) {
    if (_position < const Duration(seconds: 1) && !completed) {
      return;
    }
    _queue?.onProgress(
      CastProgress(
        episode: _episode,
        position: _position,
        duration: _duration,
        completed: completed,
      ),
    );
  }
}
