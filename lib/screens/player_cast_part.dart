part of 'player_screen.dart';

/// Integrasi sesi screen casting halaman putar: pilih perangkat, resolve per episode, maraton, progres ke riwayat, keluar menyambung kembali ke lokal.
extension _PlayerScreenCast on _PlayerScreenState {
  /// Klik tombol screen casting: jika sedang casting, tampilkan panel kontrol; jika tidak, pilih perangkat dulu.
  Future<void> _openCast() async {
    final CastController? active = _cast;
    if (active != null && active.phase != CastPhase.idle) {
      await _showCastControls(active);
      return;
    }
    await _pickAndStartCast();
  }

  Future<void> _pickAndStartCast() async {
    final DlnaDevice? device = await showCastDevicePicker(context);
    if (device == null || !mounted) {
      return;
    }
    await _startCast(device);
  }

  Future<void> _startCast(DlnaDevice device) async {
    final CastController? previous = _cast;
    // "Ganti Perangkat": seluruh sesi dipindah apa adanya (nomor episode, progress, durasi). Pemutar lokal
    // Saat sebelum screen casting, jika menggunakan nomor episode untuk mencocokkan progress di perangkat, pemutaran akan dimulai dari episode yang salah.
    final Player? player = _player;
    // Saat pertama kali screen casting, dilanjutkan dari posisi sedang ditonton secara lokal; jika mengganti perangkat, seluruh sesi di perangkat tersebut ikut terbawa.
    final int episode = previous?.episode ?? _episode;
    final Duration startAt =
        previous?.position ?? player?.state.position ?? Duration.zero;
    final Duration duration =
        previous?.duration ?? player?.state.duration ?? Duration.zero;
    if (previous != null) {
      previous.dispose();
      _cast = null;
    } else {
      // Hanya catat status lokal saat pertama kali screen casting: perangkat baru tidak boleh menimangi 'sedang diputar sebelum screen casting' menjadi jeda.
      _castLocalWasPlaying = _player?.state.playing ?? false;
      // Preload episode berikutnya tidak dipakai saat casting, menyebabkan episode cepat jadi main.
      _disposePreload();
      _clearPrefetch();
    }
    // Pause pemutaran lokal dulu, hindari ponsi/komputer dan TV bersuara bersamaan.
    try {
      await player?.pause();
    } catch (_) {}
    final CastController controller = CastController();
    if (!mounted) {
      controller.dispose();
      return;
    }
    _cast = controller;
    _rebuildForCast();
    final CastQueue queue = CastQueue(
      episodeCount: _episodeCount > 0 ? _episodeCount : _episode,
      autoAdvance: _autoPlay,
      load: _loadCastEpisode,
      title: (int number) => '${_activeDrama.title} ${_titleForEpisode(number)}',
      onProgress: _recordCastProgress,
    );
    unawaited(
      controller.start(
        device: device,
        queue: queue,
        episode: episode,
        userAgent: kCdnUserAgent,
        startAt: startAt,
        duration: duration,
      ),
    );
    await _showCastControls(controller);
  }

  Future<void> _showCastControls(CastController controller) async {
    await showCastControlSheet(
      context,
      controller,
      onStop: () => _stopCast(resumeLocal: true),
      onSwitchDevice: _pickAndStartCast,
    );
    if (mounted) {
      _rebuildForCast();
    }
  }

  /// Untuk memutar media episode [number] ke perangkat: saat episode ini dan sudah ada cache, langsung gunakan kembali, menghemat satu
  /// Parsing quota. When [fresh] is true (retry after address expires), invalidate cache and fetch new address.
  Future<CastMedia?> _loadCastEpisode(int number, {bool fresh = false}) async {
    final PlaybackRepository repo = ref.read(playbackRepositoryProvider);
    try {
      List<EpisodeInfo> episodes = _episodes;
      if (episodes.isEmpty) {
        episodes = await repo.episodes(_seriesId);
        _episodes = episodes;
        if (episodes.isNotEmpty) {
          _episodeCount = episodes.length;
        }
      }
      final EpisodeInfo? episode =
          episodes.where((EpisodeInfo item) => item.number == number).firstOrNull;
      if (episode == null) {
        return null;
      }
      final PlaybackBundle? current = _bundle;
      final bool reusable = !fresh && number == _episode && current != null;
      if (fresh) {
        repo.invalidate(episode.id);
      }
      final PlaybackBundle bundle =
          reusable ? current : await repo.resolveForPlayback(episode.id);
      return castMediaFor(bundle, preferred: _preferredDefinition);
    } on ApiException catch (error) {
      // Alasan gagal mengambil episode / parsing (kuota, dihapus, perlu login) harus diberitahu kepada pengguna apa adanya.
      // Tidak bisa ditampilkan menjadi 'Periksa Wi-Fi'.
      throw StateError(error.userMessage);
    }
  }

  void _recordCastProgress(CastProgress progress) {
    // Baru diputar (kurang dari 1 detik) sudah keluar / ganti episode, jangan gunakan 0 detik untuk menimpa progress tonton yang sudah ada.
    if (progress.position < const Duration(seconds: 1) && !progress.completed) {
      return;
    }
    final Duration total = progress.duration;
    unawaited(
      _history
          .upsertWatchProgress(
            snapshotFromDrama(
              _activeDrama,
              episodeNumber: progress.episode,
              episodeTitle: _titleForEpisode(progress.episode),
              progressSeconds: progress.position.inSeconds,
              durationSeconds: total.inSeconds,
            ),
          )
          .catchError((Object error) {
            debugPrint('[cast] gagal menyimpan progres: $error');
          }),
    );
  }

  /// Berhenti screen casting; saat [resumeLocal] bernilai true, episode dan posisi terakhir di TV dikembalikan ke pemutaran lokal.
  Future<void> _stopCast({required bool resumeLocal}) async {
    final CastController? controller = _cast;
    if (controller == null) {
      return;
    }
    final ({int episode, Duration position}) last = await controller.stop();
    // Sebelum perangkat selesai, `_cast` tetap ada: selama ini progress lokal tidak boleh ditulis ke riwayat,
    // Juga terus arahkan pemutaran lokal ke sesi screen casting.
    _cast = null;
    // Selama beberapa detik menunggu respons perangkat, pengguna mungkin telah keluar dari halaman pemutaran (telah dihancurkan sekali di dispose).
    if (!controller.disposed) {
      controller.dispose();
    }
    _recordCastProgress(CastProgress(
      episode: last.episode,
      position: last.position,
      duration: controller.duration,
      completed: false,
    ));
    if (!mounted) {
      return;
    }
    _rebuildForCast();
    if (!resumeLocal) {
      return;
    }
    if (last.episode != _episode) {
      _episode = last.episode;
      await _boot(
        resumeFrom: last.position,
        playWhenReady: _castLocalWasPlaying,
      );
      return;
    }
    final Player? player = _player;
    if (player == null) {
      return;
    }
    if (last.position > Duration.zero) {
      await player.seek(last.position);
    }
    if (_castLocalWasPlaying) {
      await player.play();
    }
  }
}
